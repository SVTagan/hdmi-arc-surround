# SPDX-License-Identifier: GPL-3.0-only
# Manual test/maintenance entry point. The tray UX is integrated separately.
[CmdletBinding(DefaultParameterSetName='Online')]
param([Parameter(ParameterSetName='Online')][switch]$CheckOnly,
    [Parameter(Mandatory,ParameterSetName='Offline')][string]$PreviousManifest,
    [Parameter(Mandatory,ParameterSetName='Offline')][string]$PreviousSha256,
    [Parameter(Mandatory,ParameterSetName='Offline')][string]$TargetManifest,
    [Parameter(Mandatory,ParameterSetName='Offline')][string]$TargetSha256,
    [Parameter(Mandatory,ParameterSetName='Offline')][string]$ZipPath)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'src\UpdateGuard.ps1')
$entryLock=$null
try {
    $entryLock=Enter-UpdateLock
    if (-not $entryLock) { throw 'Close HDMI ARC Surround before using this command.' }
    Assert-NoPendingUpdate $root
    foreach ($name in @('LocalPackage','Encoder','VbCableSetup','ProjectConfig','UpdateManifest','UpdateDiscovery','UpdateTransaction')) {
        . (Join-Path $root ('src\'+$name+'.ps1'))
    }
    if (Test-VbCableAdministrator) { throw 'Run without administrator rights.' }
    if ($PSCmdlet.ParameterSetName -ceq 'Offline') {
        $old=Read-OfflineUpdateManifest $PreviousManifest $PreviousSha256
        $new=Read-OfflineUpdateManifest $TargetManifest $TargetSha256
        $plan=Get-UpdateFilePlan $root $old $new
        $plan | Add-Member -NotePropertyName PreviousManifest -NotePropertyValue $old
        $plan | Add-Member -NotePropertyName TargetManifest -NotePropertyValue $new
    } else { $plan=Get-UpdateCheck $root }
    if ($plan.State -ceq 'Ready') {
        Assert-UpdateTransactionManifests $plan.PreviousManifest $plan.TargetManifest
    }
    Write-Host "Update: $($plan.State)"
    if ($plan.State -ceq 'NoUpdate') { exit 0 }
    $plan.Files | Where-Object Action -ne 'Keep' | Format-Table Path,Action,Reason,Size -AutoSize | Out-Host
    Write-Host "$($plan.CurrentVersion) -> $($plan.TargetVersion); payload: $($plan.DownloadBytes) bytes"
    if ($CheckOnly) { exit 0 }
    if ($plan.State -cne 'Ready') { throw 'Update has conflicts.' }
    if ($PSCmdlet.ParameterSetName -ceq 'Offline') {
        Write-Host 'Offline mode trusts the manifests and SHA-256 values you obtained from official releases.'
    }
    if ((Read-Host 'Apply this update? [y/N]') -cne 'y') { exit 3 }
    $prepared=if ($PSCmdlet.ParameterSetName -ceq 'Offline') { Get-OfflinePreparedUpdate $plan $ZipPath } else { Get-PreparedUpdate $plan }
    Invoke-PreparedUpdate $root $prepared | Format-List | Out-Host
    exit 0
} catch { Write-Error $_; exit 1 }
finally { Exit-UpdateLock $entryLock }

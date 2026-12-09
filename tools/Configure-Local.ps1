# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
[CmdletBinding()]
param([ValidateSet('auto','ru','en')][string]$Language='auto')
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'src\UpdateGuard.ps1')
$entryLock=$null
try {
    $entryLock=Enter-UpdateLock
    if (-not $entryLock) { throw 'Close HDMI ARC Surround before this operation.' }
    Assert-NoPendingUpdate $root
. (Join-Path $root 'src\VbCableSetup.ps1')
. (Join-Path $root 'src\Encoder.ps1')
. (Join-Path $root 'src\LocalPackage.ps1')
. (Join-Path $root 'src\TraySupport.ps1')
. (Join-Path $root 'src\ProjectConfig.ps1')
. (Join-Path $root 'src\VbCable.ps1')
. (Join-Path $root 'src\AudioEndpoints.ps1')
. (Join-Path $root 'src\EndpointSelection.ps1')
. (Join-Path $root 'src\AudioFormatAssessment.ps1')
. (Join-Path $root 'src\AudioConfiguration.ps1')
$Language=Get-LocalLanguage $root $Language
$msg=Get-Content -LiteralPath (Join-Path $root "locales\$Language.json") -Raw -Encoding UTF8 | ConvertFrom-Json
$lock=$null
try {
    $lock=Enter-LocalAppLock
    if (-not $lock) { throw $msg.TrayCloseFirst }
    if (-not [Environment]::Is64BitProcess -or $env:PROCESSOR_ARCHITECTURE -ne 'AMD64' -or
        $PSVersionTable.PSEdition -ne 'Desktop' -or $PSVersionTable.PSVersion.Major -ne 5) { throw $msg.Platform }
    if (Test-VbCableAdministrator) { throw $msg.LocalNotAdmin }
    [void](Assert-SupportedInstallationPath $root $msg.LocalAsciiPath)
    $marker=Join-Path $root '.hdmi-arc-install'
    if (-not (Test-Path -LiteralPath $marker -PathType Leaf) -or
        [IO.File]::ReadAllText($marker) -cne 'HDMI-ARC-SURROUND-LOCAL-1') { throw $msg.LocalNotInstalled }
    Assert-LocalPackageArchives $root
    $boot=Get-LocalBootId
    $pending=Join-Path $root '.restart-pending'
    if (Test-Path -LiteralPath $pending) {
        $state=Get-LocalResumeState ([IO.File]::ReadAllText($pending)) $boot
        if ($state -ne 'Continue') { Write-VbCableStatus WARN $msg.LocalRestart; exit 4 }
        Remove-Item -LiteralPath $pending -ErrorAction Stop
    }
    $ps=Join-Path $PSHOME 'powershell.exe'
    & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'Install-VbCable.ps1') -Language $Language
    $code=$LASTEXITCODE
    $state=Get-LocalPhaseState -ExitCode $code -DriverPhase
    if ($state -eq 'RestartRequired') {
        [IO.File]::WriteAllText($pending,$boot,[Text.Encoding]::ASCII)
        Write-VbCableStatus WARN $msg.LocalRestart
        exit 4
    }
    if ($state -ne 'Continue') { exit $code }
    if (@(Get-Process -Name engine -ErrorAction SilentlyContinue).Count) { throw $msg.EncoderAlreadyRunning }
    $previous=$null
    if (Test-Path -LiteralPath (Join-Path $root 'config.json')) {
        $previous=Read-ProjectConfig $root
    }
    Write-VbCableStatus INFO $msg.LocalTv
    if ((Read-Host $msg.LocalTvReady) -ne 'y') { exit 3 }
    $inventory=@(Get-AudioEndpointInventory)
    $c=Get-AudioEndpointCandidates $inventory
    if ($c.State -ne 'Ready') { Write-VbCableStatus WARN $msg.($c.State); exit 2 }
    $choice=Get-VbCableRenderChoice $c.Render
    if ($choice.Candidates.Count -eq 0) { throw $msg.EndpointRegularRenderMissing }
    if ($choice.Automatic) { $render=$choice.Selected }
    else {
        Write-VbCableStatus INFO $msg.EndpointRenderExplanation
        # Even a sole renamed render must be explicitly confirmed.
        if ($choice.Candidates.Count -eq 1) {
            $render=$choice.Candidates[0]
            Write-Host $render.Name
            if ((Read-Host $msg.EndpointConfirmRender) -ne 'y') { exit 3 }
        } else { $render=Read-LocalEndpointChoice $choice.Candidates $msg.EndpointRenderPrompt $msg }
    }
    if (-not $render) { exit 3 }
    $output=Read-LocalEndpointChoice $c.Output $msg.EndpointOutputPrompt $msg
    if (-not $output) { exit 3 }
    $pair=Get-VbConfigurationSnapshot -Inventory $inventory -RenderId $render.Id -CaptureId $c.Capture.Id
    Write-VbCableStatus INFO (Get-EncoderSignalPath $pair $output $msg.EncoderSignalPath)
    & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'Configure-VbCableAudio.ps1') -Apply -ManualFallback -CheckCaptureAccess -Language $Language -RenderId $pair.Render.Id -CaptureId $pair.Capture.Id
    $code=$LASTEXITCODE
    if ($code -ne 0) { exit $code }
    & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'Test-Encoder.ps1') -Language $Language -Installed -RenderId $pair.Render.Id -CaptureId $pair.Capture.Id -OutputId $output.Id
    $code=$LASTEXITCODE
    if ($code -ne 0) { exit $code }
    if ((Read-Host $msg.LocalSpeakersOK) -ne 'y') { Write-VbCableStatus WARN $msg.LocalUnverified; exit 2 }
    $freshInventory=@(Get-AudioEndpointInventory)
    $fresh=Get-VbConfigurationSnapshot -Inventory $freshInventory -RenderId $pair.Render.Id -CaptureId $pair.Capture.Id
    Add-Type -Path (Join-Path $root 'src\CaptureFormatPolicy.cs')
    if (-not (Test-VbSameConfigurationIdentity $pair $fresh) -or
        (Get-VbFormatPlan $fresh).State -ne 'Ready' -or
        -not (Test-EncoderOutputStillValid $output $freshInventory)) { throw $msg.EncoderChanged }
    Build-LocalTrayLauncher $root
    Write-ProjectConfig $root (New-ProjectConfig $Language $fresh $output $previous)
    Write-VbCableStatus OK $msg.LocalComplete
    exit 0
}
catch { Write-VbCableStatus ERROR ($msg.Error -f $_.Exception.Message); exit 1 }
finally { Exit-LocalAppLock $lock }
} catch {
    Write-Error $_
    exit 1
} finally { Exit-UpdateLock $entryLock }

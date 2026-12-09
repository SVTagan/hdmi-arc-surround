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
$Language=Get-LocalLanguage $root $Language
$msg=Get-Content -LiteralPath (Join-Path $root "locales\$Language.json") -Raw -Encoding UTF8 | ConvertFrom-Json

$lock=$null
try {
    $lock=Enter-LocalAppLock
    if (-not $lock) { throw $msg.TrayCloseFirst }
    if (Test-VbCableAdministrator) { throw $msg.LocalNotAdmin }
    if (@(Get-Process -Name engine -ErrorAction SilentlyContinue).Count) { throw $msg.EncoderAlreadyRunning }
    Assert-LocalRemovalScope $root
    Write-VbCableStatus WARN ($msg.RemoveNotice -f $root)
    if ((Read-Host $msg.RemoveConsent) -ne 'y') { exit 3 }
    if (@(Get-Process -Name engine -ErrorAction SilentlyContinue).Count) { throw $msg.EncoderAlreadyRunning }
    Assert-LocalRemovalScope $root
    $driverRestart=$false
    if ((Read-Host $msg.RemoveCableChoice) -eq 'y') {
        & (Join-Path $PSHOME 'powershell.exe') -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'Remove-VbCable.ps1') -Language $Language
        $code=$LASTEXITCODE
        if ($code -notin @(0,4)) { Write-VbCableStatus WARN $msg.RemoveCableUncertain; exit 2 }
        $driverRestart=$code -eq 4
    }
    Assert-LocalRemovalScope $root
    Set-LocalStartup $root $false
    Set-Location -LiteralPath $env:TEMP
    Add-Type -AssemblyName Microsoft.VisualBasic
    [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($root,
        [Microsoft.VisualBasic.FileIO.UIOption]::AllDialogs,
        [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin,
        [Microsoft.VisualBasic.FileIO.UICancelOption]::ThrowException)
    if (Test-Path -LiteralPath $root) { throw 'Project directory still exists.' }
    Write-VbCableStatus OK $msg.RemoveDone
    if ($driverRestart) { Write-VbCableStatus WARN $msg.RemoveCableRestart }
    [void](Read-Host $msg.RemoveClose)
    exit 0
}
catch { Write-VbCableStatus ERROR ($msg.Error -f $_.Exception.Message); exit 1 }
finally { Exit-LocalAppLock $lock }
} catch {
    Write-Error $_
    exit 1
} finally { Exit-UpdateLock $entryLock }

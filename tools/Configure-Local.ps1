# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
[CmdletBinding()]
param([ValidateSet('auto','ru','en')][string]$Language='auto')
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'src\VbCableSetup.ps1')
. (Join-Path $root 'src\Encoder.ps1')
. (Join-Path $root 'src\LocalPackage.ps1')
$geo=$null
if ($Language -eq 'auto') { try { $geo=(Get-WinHomeLocation -ErrorAction Stop).GeoId } catch {} }
$Language=Get-VbCableSetupLanguage -Language $Language -GeoId $geo
$msg=Get-Content -LiteralPath (Join-Path $root "locales\$Language.json") -Raw -Encoding UTF8 | ConvertFrom-Json
try {
    if (-not [Environment]::Is64BitProcess -or $env:PROCESSOR_ARCHITECTURE -ne 'AMD64' -or
        $PSVersionTable.PSEdition -ne 'Desktop' -or $PSVersionTable.PSVersion.Major -ne 5) { throw $msg.Platform }
    if (Test-VbCableAdministrator) { throw $msg.LocalNotAdmin }
    [void](Assert-PlainLocalDirectory $root)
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
    & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'Configure-VbCableAudio.ps1') -Apply -ManualFallback -CheckCaptureAccess -Language $Language
    $code=$LASTEXITCODE
    if ((Get-LocalPhaseState $code) -ne 'Continue') { exit $code }
    Write-VbCableStatus INFO $msg.LocalTv
    if ((Read-Host $msg.LocalTvReady) -ne 'y') { exit 3 }
    & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'Test-Encoder.ps1') -Language $Language -Installed
    $code=$LASTEXITCODE
    if ($code -ne 0) { exit $code }
    if ((Read-Host $msg.LocalSpeakersOK) -ne 'y') { Write-VbCableStatus WARN $msg.LocalUnverified; exit 2 }
    Write-VbCableStatus OK $msg.LocalComplete
    exit 0
}
catch { Write-VbCableStatus ERROR ($msg.Error -f $_.Exception.Message); exit 1 }

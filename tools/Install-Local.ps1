# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
[CmdletBinding()]
param([ValidateSet('auto','ru','en')][string]$Language='auto')
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'src\VbCableSetup.ps1')
. (Join-Path $root 'src\Encoder.ps1')
. (Join-Path $root 'src\LocalPackage.ps1')
$Language=Get-LocalLanguage $root $Language -Choose
$msg=Get-Content -LiteralPath (Join-Path $root "locales\$Language.json") -Raw -Encoding UTF8 | ConvertFrom-Json
try {
    if (-not [Environment]::Is64BitProcess -or $env:PROCESSOR_ARCHITECTURE -ne 'AMD64' -or
        $PSVersionTable.PSEdition -ne 'Desktop' -or $PSVersionTable.PSVersion.Major -ne 5) { throw $msg.Platform }
    if (Test-VbCableAdministrator) { throw $msg.LocalNotAdmin }
    $encoderName=(Get-EncoderPackageSpec).Name
    if (-not (Test-Path -LiteralPath (Join-Path $root ('vendor\'+$encoderName)) -PathType Leaf)) {
        throw $msg.LocalEncoderMissing
    }
    Write-VbCableStatus INFO ($msg.LocalDestination -f $root)
    if ((Read-Host $msg.LocalConsent) -ne 'y') { exit 3 }
    if (Test-Path -LiteralPath (Join-Path $root '.hdmi-arc-install')) {
        Assert-LocalInstallation $root
        [IO.File]::WriteAllText((Join-Path $root '.language'),$Language,[Text.Encoding]::ASCII)
    }
    else { Initialize-LocalInstallation $root $Language }
    & (Join-Path $PSHOME 'powershell.exe') -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'Configure-Local.ps1') -Language $Language
    exit $LASTEXITCODE
}
catch { Write-VbCableStatus ERROR ($msg.Error -f $_.Exception.Message); exit 1 }

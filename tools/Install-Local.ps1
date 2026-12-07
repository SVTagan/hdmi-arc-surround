# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
[CmdletBinding()]
param([string]$Parent,[ValidateSet('auto','ru','en')][string]$Language='auto')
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
    Assert-LocalPackageArchives $root
    if (-not $Parent) { $Parent=Read-Host $msg.LocalParent }
    if ([string]::IsNullOrWhiteSpace($Parent)) { exit 3 }
    $Parent=Assert-PlainLocalDirectory $Parent.Trim().Trim('"')
    Write-VbCableStatus INFO ($msg.LocalDestination -f (Join-Path $Parent 'HDMI ARC Surround'))
    if ((Read-Host $msg.LocalConsent) -ne 'y') { exit 3 }
    $installed=New-LocalInstallation $root $Parent
    Write-VbCableStatus OK ($msg.LocalDestination -f $installed)
    & (Join-Path $PSHOME 'powershell.exe') -NoProfile -ExecutionPolicy Bypass -File (Join-Path $installed 'tools\Configure-Local.ps1') -Language $Language
    exit $LASTEXITCODE
}
catch { Write-VbCableStatus ERROR ($msg.Error -f $_.Exception.Message); exit 1 }

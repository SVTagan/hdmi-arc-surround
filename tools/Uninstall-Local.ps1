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
    if (Test-VbCableAdministrator) { throw $msg.LocalNotAdmin }
    if (@(Get-Process -Name engine -ErrorAction SilentlyContinue).Count) { throw $msg.EncoderAlreadyRunning }
    Assert-LocalRemovalScope $root
    Write-VbCableStatus WARN ($msg.RemoveNotice -f $root)
    if ((Read-Host $msg.RemoveConsent) -ne 'y') { exit 3 }
    if (@(Get-Process -Name engine -ErrorAction SilentlyContinue).Count) { throw $msg.EncoderAlreadyRunning }
    Assert-LocalRemovalScope $root
    Set-Location -LiteralPath $env:TEMP
    Add-Type -AssemblyName Microsoft.VisualBasic
    [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($root,
        [Microsoft.VisualBasic.FileIO.UIOption]::AllDialogs,
        [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin,
        [Microsoft.VisualBasic.FileIO.UICancelOption]::ThrowException)
    if (Test-Path -LiteralPath $root) { throw 'Project directory still exists.' }
    Write-VbCableStatus OK $msg.RemoveDone
    [void](Read-Host $msg.RemoveClose)
    exit 0
}
catch { Write-VbCableStatus ERROR ($msg.Error -f $_.Exception.Message); exit 1 }

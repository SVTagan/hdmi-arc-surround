# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
[CmdletBinding()]
param([switch]$ElevatedWorker,[ValidateSet('ru','en')][string]$Language='en')
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'src\VbCable.ps1')
. (Join-Path $root 'src\VbCablePackage.ps1')
. (Join-Path $root 'src\VbCableSetup.ps1')
$msg=Get-Content -LiteralPath (Join-Path $root "locales\$Language.json") -Raw -Encoding UTF8 | ConvertFrom-Json
$archive=Join-Path $root 'vendor\VBCABLE_Driver_Pack46.zip'
try {
    if ($ElevatedWorker) { exit (Invoke-VbCableRemovalWork $archive) }
    Write-VbCableStatus WARN $msg.RemoveCableGui
    if (Test-VbCableAdministrator) { throw $msg.LocalNotAdmin }
    $arg='-NoProfile -ExecutionPolicy Bypass -File "{0}" -Language {1} -ElevatedWorker' -f $PSCommandPath,$Language
    $p=Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList $arg -Verb RunAs -WindowStyle Hidden -Wait -PassThru
    if ($p.ExitCode -eq 0) { Write-VbCableStatus OK $msg.RemoveCableAbsent }
    elseif ($p.ExitCode -eq 4) { Write-VbCableStatus WARN $msg.RemoveCableRestart }
    else { Write-VbCableStatus WARN $msg.RemoveCableUncertain }
    exit $p.ExitCode
}
catch { Write-VbCableStatus ERROR ($msg.Error -f $_.Exception.Message); exit 1 }

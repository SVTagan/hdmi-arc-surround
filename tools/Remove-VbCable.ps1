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
    elseif ($p.ExitCode -eq 4 -or (Get-VbCableRemovalPublishedName $p.ExitCode)) {
        Write-VbCableStatus WARN $msg.RemoveCableRestart
        $name=Get-VbCableRemovalPublishedName $p.ExitCode
        if (-not $name) { $name=$msg.RemoveInfUnknown }
        # Ordinary user writes a unique plain-text report outside the project.
        # Nothing is scheduled or run automatically after reboot.
        $desktop=[Environment]::GetFolderPath('DesktopDirectory')
        if (-not $desktop -or -not (Test-Path -LiteralPath $desktop -PathType Container)) {
            throw 'Desktop directory unavailable; project retained.'
        }
        $report=Join-Path $desktop ('HDMI-ARC-VB-CABLE-cleanup-'+[guid]::NewGuid().ToString('N').Substring(0,8)+'.txt')
        $body=($msg.RemoveCleanupReport -f $name)
        $file=[IO.File]::Open($report,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
        try {
            $writer=New-Object IO.StreamWriter($file,[Text.Encoding]::UTF8)
            try { $writer.WriteLine($body) } finally { $writer.Dispose() }
        }
        finally { $file.Dispose() }
        Write-VbCableStatus INFO ($msg.RemoveCleanupSaved -f $report)
        exit 4
    }
    else { Write-VbCableStatus WARN $msg.RemoveCableUncertain }
    exit $p.ExitCode
}
catch { Write-VbCableStatus ERROR ($msg.Error -f $_.Exception.Message); exit 1 }

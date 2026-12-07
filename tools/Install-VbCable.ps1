# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
# Development-stage driver installer. Not the complete HDMI ARC Surround installer.
[CmdletBinding()]
param(
    [ValidateSet('auto','ru','en')][string]$Language = 'auto',
    [ValidateSet('Silent','Gui')][string]$Mode = 'Silent',
    [switch]$VerifyPackageOnly,
    [switch]$ElevatedWorker
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\src\VbCable.ps1')
. (Join-Path $PSScriptRoot '..\src\VbCablePackage.ps1')
. (Join-Path $PSScriptRoot '..\src\VbCableSetup.ps1')

$geo = $null
if ($Language -eq 'auto') {
    try { $geo = (Get-WinHomeLocation -ErrorAction Stop).GeoId } catch {}
}
$Language = Get-VbCableSetupLanguage -Language $Language -GeoId $geo
$messages = Get-Content -LiteralPath (Join-Path $PSScriptRoot "..\locales\$Language.json") -Raw -Encoding UTF8 | ConvertFrom-Json
$archive = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\vendor\VBCABLE_Driver_Pack46.zip'))

try {
    if (-not [Environment]::Is64BitProcess -or
        $env:PROCESSOR_ARCHITECTURE -ne 'AMD64' -or
        $PSVersionTable.PSEdition -ne 'Desktop' -or
        $PSVersionTable.PSVersion.Major -ne 5) { throw $messages.Platform }

    if ($ElevatedWorker) {
        if ($VerifyPackageOnly -or -not (Test-VbCableAdministrator)) { exit 26 }
        exit (Invoke-VbCableSetupWork -Archive $archive -Mode $Mode)
    }

    if ($VerifyPackageOnly) {
        $code = Invoke-VbCableSetupWork -Archive $archive -VerifyPackageOnly
    }
    else {
        $decision = Get-VbCableSetupDecision -WarningMessages $messages
        if ($decision -eq 'SkipToEndpointCheck') {
            Write-VbCableStatus OK $messages.Skip
            exit 0
        }
        if ($decision -ne 'NeedInventory') {
            Write-VbCableStatus WARN ($messages.Attention -f $decision)
            exit 2
        }
        Write-VbCableStatus INFO $messages.Donationware
        Write-VbCableStatus WARN $messages.AudioSwitch
        $consent = if ($Mode -eq 'Gui') { $messages.ConsentGui } else { $messages.ConsentSilent }
        if ((Read-Host $consent) -ne 'y') {
            Write-VbCableStatus INFO $messages.Declined
            exit 3
        }
        Write-VbCableStatus INFO $messages.Working
        if (Test-VbCableAdministrator) {
            $code = Invoke-VbCableSetupWork -Archive $archive -Mode $Mode
        }
        else {
            $exe = Join-Path $PSHOME 'powershell.exe'
            $argsLine = Get-VbCableElevationArguments -ScriptPath $PSCommandPath -Language $Language -Mode $Mode
            try {
                $child = Start-Process -FilePath $exe -ArgumentList $argsLine -Verb RunAs -WindowStyle Hidden -Wait -PassThru -ErrorAction Stop
                $code = $child.ExitCode
            }
            catch {
                $ex = $_.Exception
                while ($ex -and -not ($ex -is [ComponentModel.Win32Exception])) { $ex = $ex.InnerException }
                if ($ex -and $ex.NativeErrorCode -eq 1223) {
                    Write-VbCableStatus WARN $messages.ElevationCancelled
                    exit 3
                }
                throw
            }
        }
    }

    $result = Get-VbCableWorkerResult -Code $code
    if ($result.Hash) { Write-VbCableStatus OK $messages.HashOK }
    if ($result.Signatures) { Write-VbCableStatus OK $messages.SignaturesOK }
    $level = if ($result.ExitCode -in @(0,4)) { 'OK' } elseif ($result.ExitCode -eq 2) { 'WARN' } else { 'ERROR' }
    Write-VbCableStatus $level $messages.($result.Key)
    if ($result.ExitCode -eq 4) {
        Write-VbCableStatus WARN $messages.Restart
    }
    elseif ($result.ExitCode -eq 2 -or $result.ExitCode -eq 1) {
        Write-VbCableStatus INFO $messages.InspectBeforeRetry
    }
    if ($result.Cleanup) { Write-VbCableStatus WARN $messages.CleanupWorker }
    exit $result.ExitCode
}
catch {
    if ($ElevatedWorker) { exit 26 }
    Write-VbCableStatus ERROR ($messages.Error -f $_.Exception.Message)
    exit 1
}

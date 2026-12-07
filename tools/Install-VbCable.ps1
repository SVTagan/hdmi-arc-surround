# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
# Development-stage driver installer. Not the complete HDMI ARC Surround installer.
[CmdletBinding()]
param(
    [ValidateSet('auto','ru','en')][string]$Language = 'auto',
    [switch]$VerifyPackageOnly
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
$stage = $null
$exitCode = 1

try {
    if (-not [Environment]::Is64BitProcess -or
        $env:PROCESSOR_ARCHITECTURE -ne 'AMD64' -or
        $PSVersionTable.PSEdition -ne 'Desktop' -or
        $PSVersionTable.PSVersion.Major -ne 5) { throw $messages.Platform }

    if (-not $VerifyPackageOnly) {
        $decision = Get-VbCableSetupDecision -WarningMessages $messages
        if ($decision -eq 'SkipToEndpointCheck') {
            Write-Host $messages.Skip
            exit 0
        }
        if ($decision -ne 'NeedInventory') {
            Write-Host ($messages.Attention -f $decision)
            exit 2
        }
        if (-not (Test-VbCableAdministrator)) {
            if ((Read-Host $messages.Elevate) -ne 'y') { exit 3 }
            # Absolute script path; do not rely on elevated working directory.
            $exe = Join-Path $PSHOME 'powershell.exe'
            $argsLine = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -Language {1}' -f $PSCommandPath, $Language
            $child = Start-Process -FilePath $exe -ArgumentList $argsLine -Verb RunAs -Wait -PassThru -ErrorAction Stop
            exit $child.ExitCode
        }
        $decision = Get-VbCableSetupDecision -IncludeDriverStore -WarningMessages $messages
        if ($decision -eq 'SkipToEndpointCheck') {
            Write-Host $messages.Skip
            exit 0
        }
        if ($decision -ne 'OfferSetup') {
            Write-Host ($messages.Attention -f $decision)
            exit 2
        }
    }

    # Unique staging directory. Copy first, verify the exact bytes used for extraction.
    $stage = Join-Path ([IO.Path]::GetTempPath()) ('hdmi-arc-vbcable-' + [guid]::NewGuid().ToString('N'))
    [void](New-Item -Path $stage -ItemType Directory -ErrorAction Stop)
    $copy = Join-Path $stage 'VBCABLE_Driver_Pack46.zip'
    Copy-Item -LiteralPath $archive -Destination $copy -ErrorAction Stop
    Assert-VbCableArchive -Path $copy
    $extracted = Join-Path $stage 'package'
    Expand-Archive -LiteralPath $copy -DestinationPath $extracted -ErrorAction Stop
    Assert-VbCableExtractedPackage -Directory $extracted
    Write-Host $messages.Verified
    if ($VerifyPackageOnly) {
        $exitCode = 0
    }
    else {
        Write-Host $messages.Donationware
        if ((Read-Host $messages.Consent) -ne 'y') {
            $exitCode = 3
        }
        else {
            # Refresh inventory after confirmation. Never launch on stale approval.
            $decision = Get-VbCableSetupDecision -IncludeDriverStore -WarningMessages $messages
            if ($decision -eq 'SkipToEndpointCheck') {
                Write-Host $messages.Skip
                $exitCode = 0
            }
            elseif ($decision -ne 'OfferSetup') {
                Write-Host ($messages.Attention -f $decision)
                $exitCode = 2
            }
            else {
                $code = Invoke-VbCableVendorSetup -Directory $extracted
                Write-Host ($messages.VendorExit -f $code)
                # The vendor's exit-code contract is unknown. Never infer installation success.
                Write-Host $messages.Restart
                $exitCode = 4
            }
        }
    }
}
catch {
    Write-Host ($messages.Error -f $_.Exception.Message)
    $exitCode = 1
}
finally {
    if ($stage -and (Test-Path -LiteralPath $stage -PathType Container)) {
        try { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction Stop }
        catch { Write-Warning ($messages.Cleanup -f $stage) }
    }
}
exit $exitCode

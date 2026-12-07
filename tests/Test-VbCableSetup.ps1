# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\src\VbCableSetup.ps1')

function Assert-Equal {
    param([string]$Name, $Actual, $Expected)
    if ($Actual -ne $Expected) { throw "$Name failed: $Actual != $Expected" }
    Write-Host "PASS $Name"
}
$vendor = 'BUREL VINCENT Entrepreneur individuel'
$ms = 'Microsoft Windows Hardware Compatibility Publisher'
Assert-Equal 'valid setup signer' (Test-VbCableSigner 'VBCABLE_Setup_x64.exe' 'Valid' $vendor) $true
Assert-Equal 'wrong setup signer' (Test-VbCableSigner 'VBCABLE_Setup_x64.exe' 'Valid' $ms) $false
Assert-Equal 'invalid setup signature' (Test-VbCableSigner 'VBCABLE_Setup_x64.exe' 'HashMismatch' $vendor) $false
Assert-Equal 'SYS vendor embedded' (Test-VbCableSigner 'vbaudio_cable64_win10.sys' 'Valid' $vendor) $true
Assert-Equal 'SYS Microsoft catalog' (Test-VbCableSigner 'vbaudio_cable64_win10.sys' 'Valid' $ms) $true
Assert-Equal 'CAT Microsoft' (Test-VbCableSigner 'vbaudio_cable64_win10.cat' 'Valid' $ms) $true
Assert-Equal 'CAT wrong signer' (Test-VbCableSigner 'vbaudio_cable64_win10.cat' 'Valid' $vendor) $false
Assert-Equal 'unknown file' (Test-VbCableSigner 'other.exe' 'Valid' $vendor) $false
Assert-Equal 'Russia' (Get-VbCableSetupLanguage auto 203) 'ru'
Assert-Equal 'Belarus' (Get-VbCableSetupLanguage auto 29) 'ru'
Assert-Equal 'Kazakhstan' (Get-VbCableSetupLanguage auto 137) 'ru'
Assert-Equal 'other region' (Get-VbCableSetupLanguage auto 244) 'en'
Assert-Equal 'missing region' (Get-VbCableSetupLanguage auto) 'en'
Assert-Equal 'manual override' (Get-VbCableSetupLanguage en 203) 'en'

$temp = Join-Path ([IO.Path]::GetTempPath()) ('vbcable-test-' + [guid]::NewGuid().ToString('N'))
try {
    $rejected = $false
    try { Assert-VbCableArchive -Path $temp } catch { $rejected = $true }
    Assert-Equal 'missing archive rejected' $rejected $true
    Set-Content -LiteralPath $temp -Value 'not Pack46'
    $rejected = $false
    try { Assert-VbCableArchive -Path $temp } catch { $rejected = $true }
    Assert-Equal 'wrong hash rejected' $rejected $true
}
finally { if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Force } }

$en = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\locales\en.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$ru = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\locales\ru.json') -Raw -Encoding UTF8 | ConvertFrom-Json
Assert-Equal 'locale key parity' (($en.PSObject.Properties.Name | Sort-Object) -join ',') (($ru.PSObject.Properties.Name | Sort-Object) -join ',')

# Stub Windows inventory: no actual driver setup or UAC in CI.
$script:storeCalls = 0
$script:mediaState = 'ReadyForEndpointCheck'
function Get-VbCableMediaInventory { param([switch]$IncludeNonPresent) }
function Get-VbCableMediaAssessment { param($Inventory) @{ State=$script:mediaState } }
function Get-VbCablePackageInventory { $script:storeCalls++; 'fixture' }
function Get-VbCablePackageAssessment { param($Inventory) @{ State='NotPresent' } }
. (Join-Path $PSScriptRoot '..\src\VbCablePackage.ps1')
# Dot-sourcing defines the real functions; override only inventory and assessment for this fixture.
function Get-VbCablePackageInventory { $script:storeCalls++; 'fixture' }
function Get-VbCablePackageAssessment { param($Inventory) @{ State='NotPresent' } }
Assert-Equal 'existing driver skips DISM' (Get-VbCableSetupDecision -IncludeDriverStore) 'SkipToEndpointCheck'
Assert-Equal 'DISM not invoked' $script:storeCalls 0
$script:mediaState = 'NotPresent'
Assert-Equal 'missing requires inventory' (Get-VbCableSetupDecision) 'NeedInventory'
Assert-Equal 'no elevation path does not query DISM' $script:storeCalls 0
Assert-Equal 'confirmed absence offers setup' (Get-VbCableSetupDecision -IncludeDriverStore) 'OfferSetup'
Assert-Equal 'DISM queried once' $script:storeCalls 1

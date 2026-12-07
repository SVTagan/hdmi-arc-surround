# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\src\VbCablePackage.ps1')
function New-Package {
    param([string]$Driver = 'oem7.inf', [string]$HardwareId = 'VBAudioVACWDM',
        [string]$Provider = 'VB-Audio Software', [string]$Leaf = 'vbmmecable64_win10.inf',
        [string]$ReadError = '')
    [pscustomobject]@{
        Driver = $Driver
        OriginalFileName = $Leaf
        Provider = $Provider
        ClassName = 'MEDIA'
        ReadError = $ReadError
        Details = @(9,12 | ForEach-Object {
            [pscustomobject]@{ HardwareId = $HardwareId; Provider = $Provider
                ClassName = 'MEDIA'; Architecture = $_; ServiceName = 'VBAudioVACMME' }
        })
    }
}
function Assert-Package {
    param([string]$Name,[object[]]$Inventory,[string]$State,[int]$Count)
    $r = Get-VbCablePackageAssessment -Inventory $Inventory
    if ($r.State -ne $State -or $r.PackageCount -ne $Count) {
        throw "$Name failed: $($r | ConvertTo-Json -Depth 6 -Compress)"
    }
    Write-Host "PASS $Name"
}
$one = New-Package
$two = New-Package -Driver 'oem42.inf'
$other = New-Package -Leaf 'other.inf' -HardwareId 'VBAudioVACWDM_A'
$wrong = New-Package -Provider 'Unexpected'
$unread = New-Package -ReadError 'DISM error'
$unread.Details = @()
$emptyId = New-Package -HardwareId ''
Assert-Package 'empty store' @() 'NotPresent' 0
Assert-Package 'two architecture rows one package' @($one) 'Present' 1
Assert-Package 'repeated published INF' @($one,$one) 'Present' 1
Assert-Package 'multiple versions' @($one,$two) 'Present' 2
Assert-Package 'other VB product' @($other) 'NotPresent' 0
Assert-Package 'unexpected provider' @($wrong) 'Unknown' 0
Assert-Package 'details failure' @($unread) 'Unknown' 0
Assert-Package 'missing hardware ID' @($emptyId) 'Unknown' 0
Assert-Package 'confirmed plus uncertain' @($one,$unread) 'Present' 1

function Assert-Decision {
    param([string]$Name,[string]$Present,[string]$Registered,[int]$Matches,
        [string]$Store,[string]$Expected)
    $r = Get-VbCableInstallAssessment -PresentMedia @{State=$Present} -RegisteredMedia @{
        State=$Registered; MatchingCount=$Matches
    } -DriverStore @{State=$Store}
    if ($r -ne $Expected) { throw "$Name expected $Expected got $r" }
    Write-Host "PASS $Name"
}
Assert-Decision 'healthy no reinstall' 'ReadyForEndpointCheck' 'ReadyForEndpointCheck' 1 'Present' 'SkipToEndpointCheck'
Assert-Decision 'failed present' 'NeedsAttention' 'NeedsAttention' 1 'Present' 'NeedsAttention'
Assert-Decision 'staged only' 'NotPresent' 'NotPresent' 0 'Present' 'ExistingInstallationNeedsAttention'
Assert-Decision 'registered only' 'NotPresent' 'NeedsAttention' 1 'NotPresent' 'ExistingInstallationNeedsAttention'
Assert-Decision 'unknown store' 'NotPresent' 'NotPresent' 0 'Unknown' 'NeedsAttention'
Assert-Decision 'unknown registration' 'NotPresent' 'Unknown' 0 'NotPresent' 'NeedsAttention'
Assert-Decision 'all absent' 'NotPresent' 'NotPresent' 0 'NotPresent' 'OfferSetup'
if ((Get-VbCableInstallAssessment -PresentMedia @{State='NotPresent'}) -ne 'NeedInventory') {
    throw 'Missing inventory must block setup'
}
Write-Host 'PASS missing inventory'

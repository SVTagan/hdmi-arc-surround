# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\src\VbCable.ps1')

function New-MediaFixture {
    param(
        [string]$Id = 'example',
        [string[]]$HardwareIds = @('VBAudioVACWDM'),
        [bool]$Known = $true,
        [string]$Provider = 'VB-Audio Software',
        $ProblemCode = 0,
        [string]$Status = 'OK',
        [string]$ReadError = ''
    )
    [pscustomobject]@{
        InstanceId = $Id
        Name = 'Renamed fixture'
        HardwareIds = $HardwareIds
        HardwareIdsKnown = $Known
        Provider = $Provider
        Version = '3.5.2.0'
        ProblemCode = $ProblemCode
        Status = $Status
        ReadError = $ReadError
    }
}
function Assert-Assessment {
    param([string]$Name, [object[]]$Inventory, [string]$State,
        [int]$Matching, [int]$Healthy, [string]$Warning = '')
    $result = Get-VbCableMediaAssessment -Inventory $Inventory
    if ($result.State -ne $State -or $result.MatchingCount -ne $Matching -or
        $result.HealthyCount -ne $Healthy -or
        ($Warning -and $result.Warnings -notcontains $Warning)) {
        throw "$Name failed: $($result | ConvertTo-Json -Compress -Depth 5)"
    }
    Write-Host "PASS $Name"
}

$ok = New-MediaFixture -Id 'one'
$bad = New-MediaFixture -Id 'two' -ProblemCode 10 -Status 'Error'
$ok2 = New-MediaFixture -Id 'three' -HardwareIds @('vbaudiovacwdm')
$unrelated = New-MediaFixture -HardwareIds @('VBAudioVACWDM_A')
$unknown = New-MediaFixture -Known $false -HardwareIds @() -ReadError 'unavailable'
$unread = New-MediaFixture -ProblemCode $null -ReadError 'unavailable'
$wrongProvider = New-MediaFixture -Provider 'Other provider'
Assert-Assessment 'empty inventory' @() 'NotPresent' 0 0
Assert-Assessment 'unrelated hardware ID' @($unrelated) 'NotPresent' 0 0
Assert-Assessment 'healthy renamed device' @($ok) 'ReadyForEndpointCheck' 1 1
Assert-Assessment 'healthy plus Code 10' @($ok, $bad) 'ReadyForEndpointCheck' 2 1 'NonHealthyMatchingMedia'
Assert-Assessment 'only Code 10' @($bad) 'NeedsAttention' 1 0 'NonHealthyMatchingMedia'
Assert-Assessment 'two healthy devices' @($ok, $ok2) 'Ambiguous' 2 2
Assert-Assessment 'incomplete hardware inventory' @($unknown) 'Unknown' 0 0 'IncompleteMediaInventory'
Assert-Assessment 'missing problem code' @($unread) 'NeedsAttention' 1 0
Assert-Assessment 'unexpected provider' @($wrongProvider) 'NeedsAttention' 1 0
Assert-Assessment 'healthy with unidentified device' @($ok, $unknown) 'ReadyForEndpointCheck' 1 1 'IncompleteMediaInventory'

# Parse each development script with the same Windows PowerShell parser.
Get-ChildItem (Join-Path $PSScriptRoot '..') -Recurse -Filter '*.ps1' | ForEach-Object {
    $tokens = $null
    $errors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($_.FullName, [ref]$tokens, [ref]$errors)
    if ($errors.Count -gt 0) { throw "Parse failed: $($_.FullName): $errors" }
}
Write-Host 'PASS script syntax'

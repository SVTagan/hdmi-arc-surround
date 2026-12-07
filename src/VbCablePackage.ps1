# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan

# Get-WindowsDriver -Online requires elevation. Read-only, no setup.
function Get-VbCablePackageInventory {
    [CmdletBinding()]
    param()
    $packages = @(Get-WindowsDriver -Online -ErrorAction Stop)
    foreach ($package in $packages) {
        $leaf = [System.IO.Path]::GetFileName([string]$package.OriginalFileName)
        if ($package.ProviderName -notmatch 'VB[- ]?Audio' -and
            $leaf -notmatch '^vbMmeCable.*\.inf$') { continue }
        $record = [ordered]@{
            Driver = [string]$package.Driver
            OriginalFileName = $leaf
            Provider = [string]$package.ProviderName
            ClassName = [string]$package.ClassName
            Version = [string]$package.Version
            Details = @()
            ReadError = $null
        }
        try {
            if ($record.Driver -notmatch '^oem\d+\.inf$') {
                throw 'Missing or unexpected published INF name'
            }
            $rows = @(Get-WindowsDriver -Online -Driver $record.Driver -ErrorAction Stop)
            if ($rows.Count -eq 0) { throw 'No driver details returned' }
            $record.Details = @($rows | ForEach-Object {
                [pscustomobject]@{
                    HardwareId = [string]$_.HardwareId
                    Provider = [string]$_.ProviderName
                    ClassName = [string]$_.ClassName
                    Architecture = $_.Architecture
                    ServiceName = [string]$_.ServiceName
                }
            })
        }
        catch { $record.ReadError = $_.Exception.Message }
        [pscustomobject]$record
    }
}

# One record per published INF, not one per supported architecture.
function Get-VbCablePackageAssessment {
    [CmdletBinding()]
    param([AllowEmptyCollection()][object[]]$Inventory = @())

    $confirmed = @()
    $uncertain = @()
    foreach ($package in $Inventory) {
        $rows = @($package.Details | Where-Object { $null -ne $_ })
        $matching = @($rows | Where-Object { $_.HardwareId -eq 'VBAudioVACWDM' })
        $valid = @($matching | Where-Object {
            $_.Provider -eq 'VB-Audio Software' -and $_.ClassName -eq 'MEDIA'
        })
        if ($valid.Count -gt 0 -and $package.Provider -eq 'VB-Audio Software' -and
            $package.ClassName -eq 'MEDIA' -and $package.Driver -match '^oem\d+\.inf$') {
            $confirmed += $package
        }
        elseif ($package.ReadError -or $rows.Count -eq 0 -or $matching.Count -gt 0 -or
                $package.OriginalFileName -match '^vbMmeCable.*\.inf$' -or
                @($rows | Where-Object { -not $_.HardwareId }).Count -gt 0) {
            $uncertain += $package
        }
    }
    $names = @($confirmed | ForEach-Object { $_.Driver.ToLowerInvariant() } | Sort-Object -Unique)
    $state = if ($names.Count -gt 0) { 'Present' }
        elseif ($uncertain.Count -gt 0) { 'Unknown' }
        else { 'NotPresent' }
    [pscustomobject]@{
        State = $state
        PackageCount = $names.Count
        UncertainCount = $uncertain.Count
        Packages = @($confirmed)
        UncertainPackages = @($uncertain)
    }
}

# Decision only: never launch setup. RegisteredMedia includes non-present devices.
function Get-VbCableInstallAssessment {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$PresentMedia,
        $RegisteredMedia,
        $DriverStore
    )
    if ($PresentMedia.State -eq 'ReadyForEndpointCheck') { return 'SkipToEndpointCheck' }
    if ($PresentMedia.State -ne 'NotPresent') { return 'NeedsAttention' }
    if ($null -eq $RegisteredMedia -or $null -eq $DriverStore) { return 'NeedInventory' }
    if ($RegisteredMedia.MatchingCount -gt 0 -or $DriverStore.State -eq 'Present') {
        return 'ExistingInstallationNeedsAttention'
    }
    if ($RegisteredMedia.State -ne 'NotPresent' -or $DriverStore.State -ne 'NotPresent') {
        return 'NeedsAttention'
    }
    return 'OfferSetup'
}

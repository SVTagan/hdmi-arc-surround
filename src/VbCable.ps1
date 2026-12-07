# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan

# Stage 1: detect present VB-CABLE MEDIA devices. No system changes.
function Get-VbCableMediaInventory {
    [CmdletBinding()]
    param([switch]$IncludeNonPresent)

    if ($IncludeNonPresent) {
        $devices = @(Get-PnpDevice -Class Media -ErrorAction Stop)
    }
    else {
        $devices = @(Get-PnpDevice -PresentOnly -Class Media -ErrorAction Stop)
    }
    foreach ($device in $devices) {
        $record = [ordered]@{
            InstanceId = $device.InstanceId
            Name = $device.FriendlyName
            Status = $device.Status
            HardwareIds = @()
            HardwareIdsKnown = $false
            Provider = $null
            Version = $null
            ProblemCode = $null
            ReadError = $null
        }
        try {
            $hw = Get-PnpDeviceProperty -InstanceId $device.InstanceId -KeyName 'DEVPKEY_Device_HardwareIds' -ErrorAction Stop
            $record.HardwareIds = @($hw.Data | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
            $record.HardwareIdsKnown = ($record.HardwareIds.Count -gt 0)
            if (-not $record.HardwareIdsKnown) {
                $record.ReadError = 'Hardware IDs unavailable'
            }
            if ($record.HardwareIds -contains 'VBAudioVACWDM') {
                $properties = @(Get-PnpDeviceProperty -InstanceId $device.InstanceId -KeyName @(
                    'DEVPKEY_Device_DriverProvider',
                    'DEVPKEY_Device_DriverVersion',
                    'DEVPKEY_Device_ProblemCode'
                ) -ErrorAction Stop)
                foreach ($property in $properties) {
                    switch ($property.KeyName) {
                        'DEVPKEY_Device_DriverProvider' { $record.Provider = $property.Data }
                        'DEVPKEY_Device_DriverVersion' { $record.Version = $property.Data }
                        'DEVPKEY_Device_ProblemCode' { $record.ProblemCode = $property.Data }
                    }
                }
            }
        }
        catch {
            $record.ReadError = $_.Exception.Message
        }
        [pscustomobject]$record
    }
}

# Pure classification, deliberately separate from Windows enumeration.
function Get-VbCableMediaAssessment {
    [CmdletBinding()]
    param(
        [AllowEmptyCollection()]
        [object[]]$Inventory = @()
    )

    $matches = @($Inventory | Where-Object {
        $_.HardwareIdsKnown -and $_.HardwareIds -contains 'VBAudioVACWDM'
    })
    $unidentified = @($Inventory | Where-Object { -not $_.HardwareIdsKnown })
    $healthy = @($matches | Where-Object {
        -not $_.ReadError -and
        $_.Provider -eq 'VB-Audio Software' -and
        $null -ne $_.ProblemCode -and $_.ProblemCode -eq 0 -and
        $_.Status -eq 'OK'
    })
    $other = @($matches | Where-Object { $_ -notin $healthy })

    $warnings = @()
    if ($other.Count -gt 0) { $warnings += 'NonHealthyMatchingMedia' }
    if ($unidentified.Count -gt 0) { $warnings += 'IncompleteMediaInventory' }

    if ($healthy.Count -gt 1) {
        $state = 'Ambiguous'
    }
    elseif ($healthy.Count -eq 1) {
        $state = 'ReadyForEndpointCheck'
    }
    elseif ($matches.Count -gt 0) {
        $state = 'NeedsAttention'
    }
    elseif ($unidentified.Count -gt 0) {
        $state = 'Unknown'
    }
    else {
        $state = 'NotPresent'
    }

    [pscustomobject]@{
        State = $state
        MatchingCount = $matches.Count
        HealthyCount = $healthy.Count
        UnidentifiedCount = $unidentified.Count
        Warnings = @($warnings)
        Devices = @($matches)
    }
}

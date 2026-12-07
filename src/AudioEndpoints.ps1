# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
# Read-only endpoint mapping. Never infer VB-CABLE membership from friendly name.

function Get-AudioEndpointPnpInventory {
    foreach ($device in @(Get-PnpDevice -Class AudioEndpoint -PresentOnly -ErrorAction Stop)) {
        $parent = $null; $readError = $null
        try {
            $parent = [string](Get-PnpDeviceProperty -InstanceId $device.InstanceId -KeyName 'DEVPKEY_Device_Parent' -ErrorAction Stop).Data
            if ([string]::IsNullOrWhiteSpace($parent)) { throw 'Endpoint parent unavailable.' }
        }
        catch { $readError = $_.Exception.Message }
        [pscustomobject]@{
            InstanceId = $device.InstanceId
            Name = $device.FriendlyName
            Status = $device.Status
            Parent = $parent
            ReadError = $readError
        }
    }
}

function Join-AudioEndpointInventory {
    param([AllowEmptyCollection()][object[]]$Core = @(),
          [AllowEmptyCollection()][object[]]$Pnp = @(),
          [AllowEmptyCollection()][object[]]$CableMedia = @())

    foreach ($endpoint in $Core) {
        # Observed SWD/MMDEVAPI mapping; exact match only, no fuzzy GUID/name join.
        $instance = 'SWD\MMDEVAPI\' + $endpoint.Id
        $matches = @($Pnp | Where-Object { $_.InstanceId -eq $instance })
        $p = if ($matches.Count -eq 1) { $matches[0] } else { $null }
        $membership = 'Unknown'
        if ($p -and -not $p.ReadError -and $p.Parent -and $p.Status -eq 'OK') {
            $parents = @($CableMedia | Where-Object { $_.InstanceId -eq $p.Parent })
            if ($parents.Count -eq 1 -and $parents[0].HardwareIdsKnown -and
                $parents[0].HardwareIds -contains 'VBAudioVACWDM' -and
                $parents[0].Provider -eq 'VB-Audio Software' -and
                $parents[0].Status -eq 'OK' -and
                $null -ne $parents[0].ProblemCode -and $parents[0].ProblemCode -eq 0 -and
                -not $parents[0].ReadError) { $membership = 'Confirmed' }
            elseif ($parents.Count -eq 1 -and $parents[0].HardwareIdsKnown -and
                    -not $parents[0].ReadError -and
                    $parents[0].HardwareIds -notcontains 'VBAudioVACWDM') { $membership = 'Other' }
        }
        [pscustomobject]@{
            Id = $endpoint.Id
            Flow = $endpoint.Flow
            State = $endpoint.State
            Name = if ($p) { $p.Name } else { $null }
            PnpInstanceId = if ($p) { $p.InstanceId } else { $null }
            Parent = if ($p) { $p.Parent } else { $null }
            PnpReadError = if ($p) { $p.ReadError } else { 'No unique PnP endpoint match.' }
            VbCable = $membership
            MixChannels = $endpoint.MixChannels
            MixRate = $endpoint.MixRate
            MixBits = $endpoint.MixBits
            MixHResult = $endpoint.MixHResult
            ActivationHResult = $endpoint.ActivationHResult
            Ac3At48k = $endpoint.Ac3At48k
            Ac3At44k = $endpoint.Ac3At44k
        }
    }
}

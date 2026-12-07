# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
# Candidate classification only. No configuration writes or audio streams.

function Get-AudioEndpointCandidates {
    param([AllowEmptyCollection()][object[]]$Inventory = @())

    $active = @($Inventory | Where-Object { $_.State -eq 1 })
    $capture = @($active | Where-Object { $_.Flow -eq 'Capture' -and $_.VbCable -eq 'Confirmed' })
    $render = @($active | Where-Object { $_.Flow -eq 'Render' -and $_.VbCable -eq 'Confirmed' })
    $output = @($active | Where-Object {
        $_.Flow -eq 'Render' -and $_.VbCable -eq 'Other' -and
        $_.Ac3At48k.State -eq 'Supported' -and $_.ActivationHResult -eq '0x00000000'
    })
    $uncertainOutput = @($active | Where-Object {
        $_.Flow -eq 'Render' -and $_.VbCable -ne 'Confirmed' -and
        ($null -eq $_.Ac3At48k -or $_.Ac3At48k.State -ne 'Unsupported') -and
        $_ -notin $output
    })
    $state = 'Ready'
    if ($capture.Count -ne 1) { $state = 'CableCaptureUnresolved' }
    elseif (-not $capture[0].Parent -or -not $capture[0].Id -or
            $capture[0].ActivationHResult -ne '0x00000000') { $state = 'CableCaptureUnresolved' }
    elseif (@($active | Where-Object {
        $_.Flow -eq 'Capture' -and $_.Parent -eq $capture[0].Parent -and $_.VbCable -ne 'Confirmed'
    }).Count -gt 0) { $state = 'CableCaptureUnresolved' }
    elseif ($render.Count -eq 0 -or @($render | Where-Object {
        $_.Parent -ne $capture[0].Parent
    }).Count -gt 0) { $state = 'CableRenderUnresolved' }
    else {
        $render = @($render | Where-Object {
            $_.Id -and $_.ActivationHResult -eq '0x00000000'
        })
        if ($render.Count -eq 0) { $state = 'CableRenderUnresolved' }
        elseif ($output.Count -eq 0) {
            $state = if ($uncertainOutput.Count -gt 0) { 'Ac3OutputUnknown' } else { 'Ac3OutputMissing' }
        }
    }
    # Duplicate Core Audio IDs invalidate selection, even if a fixture or race
    # supplies two otherwise eligible records.
    $ids = @($active | Group-Object Id | Where-Object { -not $_.Name -or $_.Count -ne 1 })
    if ($ids.Count -gt 0) { $state = 'EndpointInventoryAmbiguous' }
    [pscustomobject]@{
        State = $state
        Capture = if ($capture.Count -eq 1) { $capture[0] } else { $null }
        Render = @($render)
        Output = @($output)
        UncertainOutputCount = $uncertainOutput.Count
    }
}

# Parse only a bounded numbered selection. Empty/0 cancels, no GUID input.
function Get-EndpointChoiceIndex {
    param([string]$Answer, [int]$Count)
    if ([string]::IsNullOrWhiteSpace($Answer) -or $Answer.Trim() -eq '0') { return -1 }
    $n = 0
    if ([int]::TryParse($Answer, [ref]$n) -and $n -ge 1 -and $n -le $Count) { return ($n - 1) }
    return -2
}


# Stock names are role hints only AFTER driver membership and common parent
# have been confirmed. Never select by substring, order or mix channel count.
function Get-VbCableRenderChoice {
    param([AllowEmptyCollection()][object[]]$Candidates = @())
    $ordinary = @($Candidates | Where-Object {
        $_.Name -eq 'CABLE Input (VB-Audio Virtual Cable)'
    })
    $manual = @($Candidates | Where-Object {
        $_.Name -ne 'CABLE In 16ch (VB-Audio Virtual Cable)'
    })
    # Automatic only for the complete recognizable set of remaining roles.
    # An unrecognized additional render may be a renamed ordinary endpoint.
    $automatic = ($ordinary.Count -eq 1 -and $manual.Count -eq 1)
    [pscustomobject]@{
        Automatic = $automatic
        Selected = if ($automatic) { $ordinary[0] } else { $null }
        Candidates = @($manual)
    }
}


function Read-LocalEndpointChoice {
    param([object[]]$Items,[string]$Prompt,$Messages)
    if ($Items.Count -eq 1) { return $Items[0] }
    for ($i=0;$i -lt $Items.Count;$i++) {
        Write-Host ('  {0}. {1} [{2} ch / {3} Hz] {4}' -f ($i+1),$Items[$i].Name,$Items[$i].MixChannels,$Items[$i].MixRate,$Items[$i].Id)
    }
    while ($true) {
        $index=Get-EndpointChoiceIndex -Answer (Read-Host $Prompt) -Count $Items.Count
        if ($index -eq -1) { return $null }
        if ($index -ge 0) { return $Items[$index] }
        Write-VbCableStatus WARN $Messages.EndpointInvalidChoice
    }
}

# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan

function Get-VbFormatState {
    param($Endpoint, [ValidateSet('Render','Capture')][string]$Flow)
    if (-not $Endpoint -or $Endpoint.State -ne 1 -or $Endpoint.VbCable -ne 'Confirmed' -or
        $Endpoint.Flow -ne $Flow -or $Endpoint.ActivationHResult -ne '0x00000000' -or
        $Endpoint.MixHResult -ne '0x00000000' -or $Endpoint.DeviceFormatStatus -ne 'Read' -or
        -not $Endpoint.DeviceFormat) { return 'Unknown' }
    $f=$Endpoint.DeviceFormat
    if ($f.Tag -ne 65534 -or $f.SubFormat -ne '00000001-0000-0010-8000-00aa00389b71' -or
        $f.Rate -ne 48000 -or $f.ValidBits -ne 24 -or $f.ContainerBits -ne 24) { return 'NeedsManual' }
    if ($Endpoint.MixRate -ne 48000 -or $Endpoint.MixChannels -ne $f.Channels -or
        $Endpoint.MixBits -ne 32) { return 'NeedsManual' }
    if ($Flow -eq 'Render') {
        if ($Endpoint.PhysicalSpeakersStatus -eq 'Read' -and
            $Endpoint.PhysicalSpeakers -eq 63 -and $f.Channels -eq 6 -and $f.ChannelMask -eq 63) { return 'Ready' }
        return 'NeedsManual'
    }
    if ($Endpoint.PhysicalSpeakersStatus -ne 'Missing') { return 'NeedsManual' }
    if ($f.Channels -eq 6 -and $null -ne $f.ChannelMask -and $f.ChannelMask -eq 0) { return 'Ready' }
    if ($f.Channels -eq 2 -and $f.ChannelMask -eq 3) { return 'StereoReference' }
    return 'NeedsManual'
}

function Get-StockVbFormatPair {
    param([AllowEmptyCollection()][object[]]$Inventory=@())
    $active=@($Inventory | Where-Object State -eq 1)
    if (@($active | Group-Object Id | Where-Object { -not $_.Name -or $_.Count -ne 1 }).Count) { return }
    $c=@($active | Where-Object { $_.Flow -eq 'Capture' -and $_.VbCable -eq 'Confirmed' })
    $r=@($active | Where-Object { $_.Flow -eq 'Render' -and $_.VbCable -eq 'Confirmed' })
    if ($c.Count -ne 1 -or -not $c[0].Parent -or
        @($r | Where-Object Parent -ne $c[0].Parent).Count -or
        @($active | Where-Object { $_.Parent -eq $c[0].Parent -and $_.VbCable -ne 'Confirmed' }).Count) { return }
    $ordinary=@($r | Where-Object Name -eq 'CABLE Input (VB-Audio Virtual Cable)')
    $other=@($r | Where-Object Name -ne 'CABLE In 16ch (VB-Audio Virtual Cable)')
    if ($ordinary.Count -ne 1 -or $other.Count -ne 1 -or
        $c[0].Name -ne 'CABLE Output (VB-Audio Virtual Cable)') { return }
    [pscustomobject]@{Render=$ordinary[0];Capture=$c[0]}
}

function Get-CaptureWriteBaseline {
    param($Endpoint)
    if ((Get-VbFormatState $Endpoint Capture) -ne 'StereoReference') { return }
    $m=$Endpoint.MixFormat
    if (-not $m -or $m.Tag -ne 65534 -or $m.SubFormat -ne '00000003-0000-0010-8000-00aa00389b71' -or
        $m.Channels -ne 2 -or $m.Rate -ne 48000 -or $m.ContainerBits -ne 32 -or $m.ValidBits -ne 32 -or
        $null -eq $m.ChannelMask -or $m.ChannelMask -notin @(0,3)) { return }
    # The caller also checks exact bytes against our fixed reference builders.
    [pscustomobject]@{Device=$Endpoint.DeviceFormat.RawBase64;Mix=$m.RawBase64;MixMask=$m.ChannelMask}
}


# Limit the render experiment to a reproducible stereo configuration.
function Get-RenderWriteBaseline {
    param($Endpoint)
    if ((Get-VbFormatState $Endpoint Render) -ne 'NeedsManual') { return }
    $f=$Endpoint.DeviceFormat; $m=$Endpoint.MixFormat
    if ($f.Tag -ne 65534 -or $f.SubFormat -ne '00000001-0000-0010-8000-00aa00389b71' -or
        $f.Channels -ne 2 -or $f.Rate -ne 48000 -or $f.ContainerBits -ne 24 -or
        $f.ValidBits -ne 24 -or $f.ChannelMask -ne 3 -or
        $Endpoint.MixChannels -ne 2 -or $Endpoint.MixRate -ne 48000 -or $Endpoint.MixBits -ne 32) { return }
    if ($Endpoint.PhysicalSpeakersStatus -ne 'Missing' -and
        -not ($Endpoint.PhysicalSpeakersStatus -eq 'Read' -and $Endpoint.PhysicalSpeakers -eq 3)) { return }
    if (-not $m -or $m.Tag -ne 65534 -or $m.SubFormat -ne '00000003-0000-0010-8000-00aa00389b71' -or
        $m.Channels -ne 2 -or $m.Rate -ne 48000 -or $m.ContainerBits -ne 32 -or
        $m.ValidBits -ne 32 -or $m.ChannelMask -ne 3) { return }
    [pscustomobject]@{
        Device=$f.RawBase64; Mix=$m.RawBase64
        PhysicalStatus=$Endpoint.PhysicalSpeakersStatus; Physical=$Endpoint.PhysicalSpeakers
    }
}


# Exact intermediate configuration observed after SetDeviceFormat on Pack46.
function Test-RenderSpeakerBaseline {
    param($Endpoint)
    if ((Get-VbFormatState $Endpoint Render) -ne 'NeedsManual' -or
        $Endpoint.PhysicalSpeakersStatus -ne 'Read' -or $Endpoint.PhysicalSpeakers -ne 3) { return $false }
    $Endpoint.DeviceFormat.RawBase64 -ceq '/v8GAIC7AAAALw0AEgAYABYAGAA/AAAAAQAAAAAAEACAAACqADibcQ==' -and
    $Endpoint.MixFormat.RawBase64 -ceq '/v8GAIC7AAAAlBEAGAAgABYAIAA/AAAAAwAAAAAAEACAAACqADibcQ==' -and
    $Endpoint.MixChannels -eq 6 -and $Endpoint.MixRate -eq 48000 -and $Endpoint.MixBits -eq 32
}


# Explicit selection is accepted only within a single verified cable parent.
# The known 16-channel role is never offered for automatic 5.1 writes.
function Get-SelectedVbFormatPair {
    param([object[]]$Inventory,[string]$RenderId,[string]$CaptureId)
    $active=@($Inventory | Where-Object State -eq 1)
    if (@($active | Group-Object Id | Where-Object { -not $_.Name -or $_.Count -ne 1 }).Count) { return }
    $c=@($active | Where-Object { $_.Flow -eq 'Capture' -and $_.VbCable -eq 'Confirmed' })
    $r=@($active | Where-Object { $_.Flow -eq 'Render' -and $_.VbCable -eq 'Confirmed' })
    if ($c.Count -ne 1 -or $c[0].Id -cne $CaptureId -or -not $c[0].Parent -or
        $c[0].ActivationHResult -ne '0x00000000' -or
        @($r | Where-Object Parent -ne $c[0].Parent).Count -or
        @($active | Where-Object { $_.Parent -eq $c[0].Parent -and $_.VbCable -ne 'Confirmed' }).Count) { return }
    $selected=@($r | Where-Object { $_.Id -ceq $RenderId -and
        $_.Name -ne 'CABLE In 16ch (VB-Audio Virtual Cable)' -and
        $_.ActivationHResult -eq '0x00000000' })
    if ($selected.Count -ne 1) { return }
    [pscustomobject]@{Render=$selected[0];Capture=$c[0]}
}

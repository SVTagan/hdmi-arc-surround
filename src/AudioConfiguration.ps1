# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
# Conservative reference-format configuration. No default endpoint or privacy changes.

function Get-VbFormatPlan {
    param($Pair)
    $blocked=[pscustomobject]@{State='NeedsManual';Steps=@()}
    if (-not $Pair -or -not $Pair.Render -or -not $Pair.Capture -or
        -not $Pair.Render.Id -or -not $Pair.Capture.Id -or
        $Pair.Render.Id -eq $Pair.Capture.Id -or -not $Pair.Render.Parent -or
        $Pair.Render.Parent -ne $Pair.Capture.Parent) { return $blocked }
    $r=$Pair.Render; $c=$Pair.Capture
    $rs=Get-VbFormatState $r Render; $cs=Get-VbFormatState $c Capture
    $rd=[Convert]::ToBase64String([HdmiArcSurround.CaptureFormatPolicy]::BuildRenderFormat(6,$false))
    $rm=[Convert]::ToBase64String([HdmiArcSurround.CaptureFormatPolicy]::BuildRenderFormat(6,$true))
    $cd=[Convert]::ToBase64String([HdmiArcSurround.CaptureFormatPolicy]::BuildFormat(6,$false,0))
    $cm=[Convert]::ToBase64String([HdmiArcSurround.CaptureFormatPolicy]::BuildFormat(6,$true,0))
    $steps=@()
    if ($rs -eq 'Ready' -and $r.DeviceFormat.RawBase64 -ceq $rd -and $r.MixFormat.RawBase64 -ceq $rm) {}
    elseif ($rs -eq 'NeedsManual' -and $r.DeviceFormat.RawBase64 -ceq $rd -and
        $r.MixFormat.RawBase64 -ceq $rm -and
        ($r.PhysicalSpeakersStatus -eq 'Missing' -or
            ($r.PhysicalSpeakersStatus -eq 'Read' -and $r.PhysicalSpeakers -eq 3))) {
        $steps+= 'RenderSpeakers'
    }
    else {
        $baseline=Get-RenderWriteBaseline $r
        if (-not $baseline -or
            $baseline.Device -cne [Convert]::ToBase64String([HdmiArcSurround.CaptureFormatPolicy]::BuildRenderFormat(2,$false)) -or
            $baseline.Mix -cne [Convert]::ToBase64String([HdmiArcSurround.CaptureFormatPolicy]::BuildRenderFormat(2,$true))) { return $blocked }
        $steps+= 'RenderFormat','RenderSpeakers'
    }
    if ($cs -eq 'Ready' -and $c.DeviceFormat.RawBase64 -ceq $cd -and $c.MixFormat.RawBase64 -ceq $cm) {}
    else {
        $baseline=Get-CaptureWriteBaseline $c
        if (-not $baseline -or
            $baseline.Device -cne [Convert]::ToBase64String([HdmiArcSurround.CaptureFormatPolicy]::BuildFormat(2,$false,3)) -or
            $baseline.Mix -cne [Convert]::ToBase64String([HdmiArcSurround.CaptureFormatPolicy]::BuildFormat(2,$true,$baseline.MixMask))) { return $blocked }
        $steps+='CaptureFormat'
    }
    [pscustomobject]@{State=$(if ($steps.Count) {'Pending'} else {'Ready'});Steps=@($steps)}
}

function Get-VbConfigurationSnapshot {
    param([object[]]$Inventory,[string]$RenderId,[string]$CaptureId)
    $rows=if ($PSBoundParameters.ContainsKey('Inventory')) { @($Inventory) } else { @(Get-AudioEndpointInventory) }
    if ($RenderId -or $CaptureId) {
        $pair=Get-SelectedVbFormatPair $rows $RenderId $CaptureId
    } else { $pair=Get-StockVbFormatPair $rows }
    if (-not $pair) { throw 'VB-CABLE pair not uniquely identified.' }
    $media=@(Get-VbCableMediaInventory)
    $a=Get-VbCableMediaAssessment $media
    if ($a.State -ne 'ReadyForEndpointCheck' -or $a.Warnings.Count -ne 0 -or
        $a.Devices.Count -ne 1 -or $a.Devices[0].InstanceId -ne $pair.Render.Parent -or
        $a.Devices[0].Version -ne '3.5.2.0') { throw 'Expected one healthy Pack46 3.5.2.0 MEDIA device.' }
    $pair
}

function Get-VbEndpointSnapshotKey {
    param($Endpoint)
    # Exact format bytes plus identity and independent read status. JSON is
    # only a local comparison representation, never used to set properties.
    [pscustomobject][ordered]@{
        Id=$Endpoint.Id; Parent=$Endpoint.Parent; Name=$Endpoint.Name; Flow=$Endpoint.Flow
        State=$Endpoint.State; Member=$Endpoint.VbCable; Activation=$Endpoint.ActivationHResult
        DeviceStatus=$Endpoint.DeviceFormatStatus; MixStatus=$Endpoint.MixHResult
        Device=$Endpoint.DeviceFormat.RawBase64; Mix=$Endpoint.MixFormat.RawBase64
        MixChannels=$Endpoint.MixChannels; MixRate=$Endpoint.MixRate; MixBits=$Endpoint.MixBits
        PhysicalStatus=$Endpoint.PhysicalSpeakersStatus; Physical=$Endpoint.PhysicalSpeakers
    } | ConvertTo-Json -Compress
}

function Test-VbSameConfigurationIdentity {
    param($Before,$After)
    foreach ($role in @('Render','Capture')) {
        foreach ($field in @('Id','Parent','Name','Flow','State','VbCable')) {
            if ($Before.$role.$field -cne $After.$role.$field) { return $false }
        }
    }
    return $true
}

function Invoke-VbConfigurationStep {
    param([string]$Step,$Pair)
    switch ($Step) {
        'RenderFormat' {
            return ([HdmiArcSurround.CaptureFormatPolicy]::SetRender($Pair.Render.Id) -eq '0x00000000')
        }
        'RenderSpeakers' {
            $missing=$Pair.Render.PhysicalSpeakersStatus -eq 'Missing'
            $r=[HdmiArcSurround.CaptureFormatPolicy]::SetRenderSpeakers($Pair.Render.Id,$missing)
            return ($r.ReadHResult -eq '0x00000000' -and $r.WriteHResult -eq '0x00000000' -and
                (($missing -and $r.ValueType -eq 0) -or
                (-not $missing -and $r.ValueType -eq 19 -and $r.Before -eq 3)))
        }
        'CaptureFormat' {
            return ([HdmiArcSurround.CaptureFormatPolicy]::Set($Pair.Capture.Id,6,0,0) -eq '0x00000000')
        }
        default { throw 'Invalid configuration step.' }
    }
}

# Read/write callbacks allow CI to exercise the exact orchestration without
# installing a driver or invoking the undocumented Windows APIs.
function Invoke-VbFormatConfiguration {
    param($InitialPair,[scriptblock]$ReadPair,
        [scriptblock]$WriteStep={ param($Step,$Pair) Invoke-VbConfigurationStep $Step $Pair })
    if (-not $ReadPair) {
        $rid=$InitialPair.Render.Id; $cid=$InitialPair.Capture.Id
        $ReadPair={ Get-VbConfigurationSnapshot -RenderId $rid -CaptureId $cid }
    }
    $current=$InitialPair
    $completed=@()
    $attempted=@()
    $failure=$null
    try {
        for ($i=0; $i -le 3; $i++) {
            $plan=Get-VbFormatPlan $current
            if ($plan.State -eq 'Ready') {
                return [pscustomobject]@{State='Ready';Completed=@($completed);Attempted=@($attempted);Error=$null}
            }
            if ($plan.State -ne 'Pending') { throw 'Unsupported or uncertain endpoint configuration.' }
            $step=$plan.Steps[0]
            if ($i -eq 3 -or $step -in $attempted) { throw 'Configuration step did not converge; no retry.' }
            $fresh=& $ReadPair
            if (-not $fresh -or -not (Test-VbSameConfigurationIdentity $current $fresh) -or
                (Get-VbEndpointSnapshotKey $current.Render) -cne (Get-VbEndpointSnapshotKey $fresh.Render) -or
                (Get-VbEndpointSnapshotKey $current.Capture) -cne (Get-VbEndpointSnapshotKey $fresh.Capture)) {
                throw 'Endpoint or format changed since inspection.'
            }
            $attempted+=$step
            $ok=& $WriteStep $step $fresh
            # Re-read even on nonzero HRESULT. Never continue on uncertainty.
            $after=& $ReadPair
            if (-not $after -or -not (Test-VbSameConfigurationIdentity $fresh $after)) {
                throw 'Endpoint identity changed after the write.'
            }
            $other=if ($step -eq 'CaptureFormat') {'Render'} else {'Capture'}
            if ((Get-VbEndpointSnapshotKey $fresh.$other) -cne (Get-VbEndpointSnapshotKey $after.$other)) {
                throw 'The other selected endpoint changed unexpectedly.'
            }
            $next=Get-VbFormatPlan $after
            if ($ok -ne $true -or $next.State -eq 'NeedsManual' -or $step -in $next.Steps) {
                throw 'Configuration write was not verified.'
            }
            if ($step -eq 'RenderSpeakers' -and
                ($fresh.Render.DeviceFormat.RawBase64 -cne $after.Render.DeviceFormat.RawBase64 -or
                 $fresh.Render.MixFormat.RawBase64 -cne $after.Render.MixFormat.RawBase64)) {
                throw 'Render formats changed during speaker configuration.'
            }
            $completed+=$step
            $current=$after
        }
    }
    catch { $failure=$_.Exception.Message }
    [pscustomobject]@{State='NeedsManual';Completed=@($completed);Attempted=@($attempted);Error=$failure}
}


# Revalidate the chosen pair immediately before a consented, non-started
# capture-client initialization. The actual engine executable must be tested separately.
function Invoke-VbCaptureAccessProbe {
    param($ExpectedPair)
    $fresh=Get-VbConfigurationSnapshot -RenderId $ExpectedPair.Render.Id -CaptureId $ExpectedPair.Capture.Id
    if (-not (Test-VbSameConfigurationIdentity $ExpectedPair $fresh) -or
        (Get-VbFormatPlan $fresh).State -ne 'Ready') {
        throw 'Selected endpoints changed or are not configured.'
    }
    [HdmiArcSurround.CoreAudio]::TestCaptureAccess($fresh.Capture.Id)
}

# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
# Experimental speaker mask trial. Only known intermediate Pack46 state.
[CmdletBinding(SupportsShouldProcess=$true)]
param([switch]$Apply)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\src\VbCable.ps1')
. (Join-Path $PSScriptRoot '..\src\AudioEndpoints.ps1')
. (Join-Path $PSScriptRoot '..\src\AudioFormatAssessment.ps1')

function Get-CurrentPair {
    $rows=@(Get-AudioEndpointInventory)
    $pair=Get-StockVbFormatPair $rows
    if (-not $pair) { throw 'Stock VB-CABLE pair not uniquely identified.' }
    $pair
}
function Test-PinnedDriver($pair) {
    $media=@(Get-VbCableMediaInventory)
    $assessment=Get-VbCableMediaAssessment $media
    $assessment.State -eq 'ReadyForEndpointCheck' -and
    $assessment.Warnings.Count -eq 0 -and $assessment.Devices.Count -eq 1 -and
    $assessment.Devices[0].InstanceId -eq $pair.Render.Parent -and
    $assessment.Devices[0].Version -eq '3.5.2.0'
}
function Show-State($pair) {
    [pscustomobject]@{
        RenderState=Get-VbFormatState $pair.Render Render
        CaptureState=Get-VbFormatState $pair.Capture Capture
        RenderId=$pair.Render.Id; CaptureId=$pair.Capture.Id
        RenderDeviceFormat=$pair.Render.DeviceFormat
        RenderMixFormat=$pair.Render.MixFormat
        PhysicalSpeakers=$pair.Render.PhysicalSpeakers
        PhysicalSpeakersStatus=$pair.Render.PhysicalSpeakersStatus
    } | ConvertTo-Json -Depth 5
}
function Test-SamePair($a,$b) {
    $a.Render.Id -eq $b.Render.Id -and $a.Capture.Id -eq $b.Capture.Id -and
    $a.Render.Parent -eq $b.Render.Parent -and $a.Capture.Parent -eq $b.Capture.Parent
}
try {
    $before=Get-CurrentPair
    Show-State $before
    if (-not $Apply) { exit 0 }
    if ((Get-VbFormatState $before.Render Render) -eq 'Ready') {
        Write-Host '[OK] Render already configured. No changes.'; exit 0
    }
    if (-not (Test-RenderSpeakerBaseline $before.Render) -or
        (Get-VbFormatState $before.Capture Capture) -ne 'Ready' -or
        -not (Test-PinnedDriver $before)) { throw 'Expected Pack46 intermediate render state and configured capture. No changes.' }
    Add-Type -Path (Join-Path $PSScriptRoot '..\src\CaptureFormatPolicy.cs')
    Write-Host '[WARN] Experimental undocumented property API. Close apps using VB-CABLE. Only ordinary CABLE Input speaker mask will be targeted.'
    if ((Read-Host 'Apply 5.1 speaker mask? [y/N]') -ne 'y') { exit 3 }
    if (-not $PSCmdlet.ShouldProcess($before.Render.Name,'Set speaker mask 63')) { exit 3 }
    $fresh=Get-CurrentPair
    if (-not (Test-SamePair $before $fresh) -or -not (Test-RenderSpeakerBaseline $fresh.Render) -or
        (Get-VbFormatState $fresh.Capture Capture) -ne 'Ready' -or
        -not (Test-PinnedDriver $fresh)) { throw 'Endpoint or baseline changed. No changes.' }
    $result=$null
    try { $result=[HdmiArcSurround.CaptureFormatPolicy]::SetRenderSpeakers($fresh.Render.Id) }
    catch { Write-Host ('[WARN] API exception: '+$_.Exception.Message) }
    if ($result) { $result | ConvertTo-Json -Depth 3 }
    $after=Get-CurrentPair
    Show-State $after
    if ($result -and $result.ReadHResult -eq '0x00000000' -and $result.ValueType -eq 19 -and
        $result.Before -eq 3 -and $result.WriteHResult -eq '0x00000000' -and
        (Test-SamePair $fresh $after) -and
        (Get-VbFormatState $after.Render Render) -eq 'Ready' -and
        (Get-VbFormatState $after.Capture Capture) -eq 'Ready' -and
        $after.Render.DeviceFormat.RawBase64 -ceq $fresh.Render.DeviceFormat.RawBase64 -and
        $after.Render.MixFormat.RawBase64 -ceq $fresh.Render.MixFormat.RawBase64) {
        Write-Host '[OK] Speaker mask verified. Check Windows speaker configuration before playback.'; exit 0
    }
    Write-Host '[WARN] Speaker configuration not verified. Use mmsys.cpl. No automatic retry or rollback.'
    exit 2
}
catch { Write-Host ('[ERROR] '+$_.Exception.Message); exit 1 }

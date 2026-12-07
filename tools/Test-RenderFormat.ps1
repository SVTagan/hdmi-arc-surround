# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
# Experimental format-only render trial. Never writes speaker properties directly.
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
    if ((Get-VbFormatState $before.Capture Capture) -ne 'Ready' -or
        -not (Test-PinnedDriver $before)) { throw 'Expected Pack46 driver and configured capture. No changes.' }
    $baseline=Get-RenderWriteBaseline $before.Render
    if (-not $baseline) { throw 'Render stereo baseline not recognized. Use Windows speaker configuration.' }
    Add-Type -Path (Join-Path $PSScriptRoot '..\src\CaptureFormatPolicy.cs')
    $device=[Convert]::ToBase64String([HdmiArcSurround.CaptureFormatPolicy]::BuildRenderFormat(2,$false))
    $mix=[Convert]::ToBase64String([HdmiArcSurround.CaptureFormatPolicy]::BuildRenderFormat(2,$true))
    if ($baseline.Device -cne $device -or $baseline.Mix -cne $mix) {
        throw 'Stereo format bytes not recognized. No changes.'
    }
    Write-Host '[WARN] Experimental format-only API. Close apps using VB-CABLE. Only ordinary CABLE Input will be targeted.'
    Write-Host '[INFO] If speaker layout is not verified, complete configuration through mmsys.cpl. No automatic retry.'
    if ((Read-Host 'Apply render 6ch/24bit/48000? [y/N]') -ne 'y') { exit 3 }
    if (-not $PSCmdlet.ShouldProcess($before.Render.Name,'Set six-channel render format')) { exit 3 }
    $fresh=Get-CurrentPair
    $check=Get-RenderWriteBaseline $fresh.Render
    if (-not (Test-SamePair $before $fresh) -or -not $check -or
        $check.Device -cne $baseline.Device -or $check.Mix -cne $baseline.Mix -or
        $check.PhysicalStatus -ne $baseline.PhysicalStatus -or $check.Physical -ne $baseline.Physical -or
        (Get-VbFormatState $fresh.Capture Capture) -ne 'Ready' -or
        -not (Test-PinnedDriver $fresh)) { throw 'Endpoint or baseline changed. No changes.' }
    $hr=$null
    try { $hr=[HdmiArcSurround.CaptureFormatPolicy]::SetRender($fresh.Render.Id) }
    catch { Write-Host ('[WARN] API exception: '+$_.Exception.Message) }
    Write-Host ('[INFO] SetDeviceFormat HRESULT: '+$hr)
    $after=Get-CurrentPair
    Show-State $after
    if (-not (Test-SamePair $fresh $after)) { throw 'Endpoint identity changed. Inspect manually.' }
    $targetDevice=[Convert]::ToBase64String([HdmiArcSurround.CaptureFormatPolicy]::BuildRenderFormat(6,$false))
    $targetMix=[Convert]::ToBase64String([HdmiArcSurround.CaptureFormatPolicy]::BuildRenderFormat(6,$true))
    if ($hr -eq '0x00000000' -and
        (Get-VbFormatState $after.Render Render) -eq 'Ready' -and
        (Get-VbFormatState $after.Capture Capture) -eq 'Ready' -and
        $after.Render.DeviceFormat.RawBase64 -ceq $targetDevice -and
        $after.Render.MixFormat.RawBase64 -ceq $targetMix) {
        Write-Host '[OK] Render configuration verified.'; exit 0
    }
    Write-Host '[WARN] Full render configuration not verified. Configure CABLE Input 5.1 in mmsys.cpl. No automatic retry or rollback.'
    exit 2
}
catch { Write-Host ('[ERROR] '+$_.Exception.Message); exit 1 }

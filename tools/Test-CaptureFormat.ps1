# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
# Experimental capture-only development tool; default is strictly read-only.
[CmdletBinding(SupportsShouldProcess=$true)]
param([switch]$Apply)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\src\VbCable.ps1')
. (Join-Path $PSScriptRoot '..\src\AudioEndpoints.ps1')
. (Join-Path $PSScriptRoot '..\src\AudioFormatAssessment.ps1')

function Get-CurrentPair {
    $rows=@(Get-AudioEndpointInventory)
    $pair=Get-StockVbFormatPair $rows
    if (-not $pair) { throw 'Stock VB-CABLE pair not uniquely identified. No automatic changes.' }
    $pair
}
function Test-SamePair($a,$b) {
    $a.Render.Id -eq $b.Render.Id -and $a.Capture.Id -eq $b.Capture.Id -and
    $a.Render.Parent -eq $b.Render.Parent -and $a.Capture.Parent -eq $b.Capture.Parent
}
function Show-State($pair) {
    [pscustomobject]@{
        RenderState=Get-VbFormatState $pair.Render Render
        CaptureState=Get-VbFormatState $pair.Capture Capture
        RenderId=$pair.Render.Id; CaptureId=$pair.Capture.Id
        CaptureMixFormat=$pair.Capture.MixFormat
    } | ConvertTo-Json -Depth 5
}
try {
    $before=Get-CurrentPair
    Show-State $before
    if (-not $Apply) { exit 0 }
    if ((Get-VbFormatState $before.Capture Capture) -eq 'Ready') {
        Write-Host '[OK] Capture already configured. No changes.'; exit 0
    }
    if ((Get-VbFormatState $before.Render Render) -ne 'Ready') {
        throw 'Configure ordinary CABLE Input to 5.1 first.'
    }
    $baseline=Get-CaptureWriteBaseline $before.Capture
    if (-not $baseline) { throw 'Capture does not match the supported stereo reference. Use Windows settings.' }
    Add-Type -Path (Join-Path $PSScriptRoot '..\src\CaptureFormatPolicy.cs')
    $device=[Convert]::ToBase64String([HdmiArcSurround.CaptureFormatPolicy]::BuildFormat(2,$false,3))
    $mix=[Convert]::ToBase64String([HdmiArcSurround.CaptureFormatPolicy]::BuildFormat(2,$true,$baseline.MixMask))
    if ($device -cne $baseline.Device -or $mix -cne $baseline.Mix) {
        throw 'Original format cannot be reproduced exactly. No automatic change.'
    }
    Write-Host '[WARN] Experimental undocumented Windows API; close apps using VB-CABLE. Only CABLE Output format will be requested.'
    if ((Read-Host 'Apply capture 6ch/24bit/48000? [y/N]') -ne 'y') { exit 3 }
    if (-not $PSCmdlet.ShouldProcess($before.Capture.Name,'Set six-channel capture format')) { exit 3 }
    $fresh=Get-CurrentPair
    $check=Get-CaptureWriteBaseline $fresh.Capture
    if (-not (Test-SamePair $before $fresh) -or -not $check -or
        $check.Device -cne $baseline.Device -or $check.Mix -cne $baseline.Mix -or
        (Get-VbFormatState $fresh.Render Render) -ne 'Ready') {
        throw 'Endpoint or format changed since inspection. No automatic change.'
    }
    # Even a failed HRESULT may leave a partially changed configuration.
    $hr=$null
    try { $hr=[HdmiArcSurround.CaptureFormatPolicy]::Set($fresh.Capture.Id,6,0,0) }
    catch { Write-Host ('[WARN] API exception: '+$_.Exception.Message) }
    Write-Host ('[INFO] SetDeviceFormat HRESULT: '+$hr)
    $after=Get-CurrentPair
    Show-State $after
    if (-not (Test-SamePair $fresh $after)) { throw 'Endpoint identity changed. Stop; inspect manually.' }
    if ($hr -eq '0x00000000' -and (Get-VbFormatState $after.Capture Capture) -eq 'Ready' -and
        (Get-VbFormatState $after.Render Render) -eq 'Ready') {
        Write-Host '[OK] Capture configuration verified.'; exit 0
    }
    # Restore only if exact new device/mix format is known and identity is unchanged.
    $newDevice=[Convert]::ToBase64String([HdmiArcSurround.CaptureFormatPolicy]::BuildFormat(6,$false,0))
    $newMix=[Convert]::ToBase64String([HdmiArcSurround.CaptureFormatPolicy]::BuildFormat(6,$true,0))
    if ($after.Capture.DeviceFormat.RawBase64 -ceq $newDevice -and
        $after.Capture.MixFormat.RawBase64 -ceq $newMix -and
        (Get-VbFormatState $after.Capture Capture) -eq 'Ready' -and
        (Get-VbFormatState $after.Render Render) -eq 'Ready') {
        $rollback=[HdmiArcSurround.CaptureFormatPolicy]::Set($after.Capture.Id,2,3,$baseline.MixMask)
        $restored=Get-CurrentPair
        if ($rollback -eq '0x00000000' -and (Test-SamePair $after $restored) -and
            $restored.Capture.DeviceFormat.RawBase64 -ceq $baseline.Device -and
            $restored.Capture.MixFormat.RawBase64 -ceq $baseline.Mix) {
            Write-Host '[WARN] Previous capture format restored.'; exit 2
        }
    }
    Write-Host '[WARN] Capture change not verified. Inspect Windows recording settings; no automatic retry.'
    exit 2
}
catch { Write-Host ('[ERROR] '+$_.Exception.Message); exit 1 }

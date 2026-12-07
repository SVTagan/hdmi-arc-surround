# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\src\AudioFormatAssessment.ps1')
. (Join-Path $PSScriptRoot '..\src\AudioConfiguration.ps1')
Add-Type -Path (Join-Path $PSScriptRoot '..\src\CoreAudio.cs')
Add-Type -Path (Join-Path $PSScriptRoot '..\src\CaptureFormatPolicy.cs')
function Assert-Equal($Name,$Actual,$Expected) {
    if ($Actual -ne $Expected) { throw "$Name failed: $Actual != $Expected" }
    Write-Host "PASS $Name"
}
function New-Endpoint($Flow,$Channels,$PhysicalStatus,$Physical) {
    if ($Flow -eq 'Render') {
        $device=[HdmiArcSurround.CaptureFormatPolicy]::BuildRenderFormat($Channels,$false)
        $mix=[HdmiArcSurround.CaptureFormatPolicy]::BuildRenderFormat($Channels,$true)
    }
    else {
        $mask=if ($Channels -eq 6) {0} else {3}
        $device=[HdmiArcSurround.CaptureFormatPolicy]::BuildFormat($Channels,$false,$mask)
        $mix=[HdmiArcSurround.CaptureFormatPolicy]::BuildFormat($Channels,$true,$mask)
    }
    [pscustomobject]@{
        Id=$Flow;Name=$Flow;Flow=$Flow;State=1;VbCable='Confirmed';Parent='root'
        ActivationHResult='0x00000000';MixHResult='0x00000000';DeviceFormatStatus='Read'
        MixChannels=$Channels;MixRate=48000;MixBits=32
        PhysicalSpeakersStatus=$PhysicalStatus;PhysicalSpeakers=$Physical
        DeviceFormat=[HdmiArcSurround.CoreAudio]::ParseDeviceFormat($device)
        MixFormat=[HdmiArcSurround.CoreAudio]::ParseDeviceFormat($mix)
    }
}
function New-Pair($r,$c,$status,$mask) {
    [pscustomobject]@{Render=(New-Endpoint Render $r $status $mask);Capture=(New-Endpoint Capture $c Missing $null)}
}
$initial=New-Pair 2 2 Missing $null
$intermediate=New-Pair 6 2 Missing $null
$intermediate3=New-Pair 6 2 Read 3
$renderReady=New-Pair 6 2 Read 63
$ready=New-Pair 6 6 Read 63
Assert-Equal 'fresh install plan' ((Get-VbFormatPlan $initial).Steps -join ',') 'RenderFormat,RenderSpeakers,CaptureFormat'
Assert-Equal 'missing intermediate plan' ((Get-VbFormatPlan $intermediate).Steps -join ',') 'RenderSpeakers,CaptureFormat'
Assert-Equal 'stereo mask intermediate plan' ((Get-VbFormatPlan $intermediate3).Steps -join ',') 'RenderSpeakers,CaptureFormat'
Assert-Equal 'capture only plan' ((Get-VbFormatPlan $renderReady).Steps -join ',') 'CaptureFormat'
Assert-Equal 'ready plan no changes' (Get-VbFormatPlan $ready).State Ready
$bad=New-Pair 2 2 Missing $null
$bad.Capture.DeviceFormat.RawBase64='unexpected'
Assert-Equal 'unknown capture baseline blocks all writes' (Get-VbFormatPlan $bad).State NeedsManual
$bad=New-Pair 6 6 Read 63
$bad.Render.MixFormat.RawBase64='unexpected'
Assert-Equal 'wrong mix not ready' (Get-VbFormatPlan $bad).State NeedsManual
$script:current=$initial
$script:writes=@()
$read={ $script:current }
$write={
    param($Step,$Pair)
    $script:writes+=$Step
    switch ($Step) {
        RenderFormat { $script:current=$intermediate }
        RenderSpeakers { $script:current=$renderReady }
        CaptureFormat { $script:current=$ready }
    }
    $true
}
$res=Invoke-VbFormatConfiguration $initial $read $write
Assert-Equal 'combined mocked configuration ready' $res.State Ready
Assert-Equal 'three verified writes in order' ($res.Completed -join ',') 'RenderFormat,RenderSpeakers,CaptureFormat'
Assert-Equal 'writes exactly once' $script:writes.Count 3
$res=Invoke-VbFormatConfiguration $ready { throw 'unexpected read' } { throw 'unexpected write' }
Assert-Equal 'idempotent no write' $res.State Ready
Assert-Equal 'idempotent attempts zero' $res.Attempted.Count 0
$script:current=$initial
$res=Invoke-VbFormatConfiguration $initial $read { param($Step,$Pair) $false }
Assert-Equal 'failed write stops' $res.State NeedsManual
Assert-Equal 'failed write not retried' $res.Attempted.Count 1
$res=Invoke-VbFormatConfiguration $initial $read { param($Step,$Pair) $true }
Assert-Equal 'success HRESULT without readback stops' $res.State NeedsManual
Assert-Equal 'unverified write not retried' $res.Attempted.Count 1
$res=Invoke-VbFormatConfiguration $initial { $ready } { throw 'unexpected write' }
Assert-Equal 'preflight changed blocks' $res.Attempted.Count 0
$script:current=$initial
$res=Invoke-VbFormatConfiguration $initial $read { param($Step,$Pair) $script:current=$ready; $true }
Assert-Equal 'unexpected other endpoint change blocks' $res.State NeedsManual
Assert-Equal 'unexpected change no continuation' $res.Attempted.Count 1
$tokens=$null;$errors=$null
[void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot '..\tools\Configure-VbCableAudio.ps1'),[ref]$tokens,[ref]$errors)
Assert-Equal 'combined tool syntax' @($errors).Count 0

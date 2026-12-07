# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\src\AudioFormatAssessment.ps1')
Add-Type -Path (Join-Path $PSScriptRoot '..\src\CaptureFormatPolicy.cs')
function Assert-Equal($Name,$Actual,$Expected) {
    if ($Actual -ne $Expected) { throw "$Name failed: $Actual != $Expected" }
    Write-Host "PASS $Name"
}
$ref2='/v8CAIC7AAAAZQQABgAYABYAGAADAAAAAQAAAAAAEACAAACqADibcQ=='
$ref6='/v8GAIC7AAAALw0AEgAYABYAGAAAAAAAAQAAAAAAEACAAACqADibcQ=='
Assert-Equal 'capture stereo reference bytes' ([Convert]::ToBase64String([HdmiArcSurround.CaptureFormatPolicy]::BuildFormat(2,$false,3))) $ref2
Assert-Equal 'capture six-channel reference bytes' ([Convert]::ToBase64String([HdmiArcSurround.CaptureFormatPolicy]::BuildFormat(6,$false,0))) $ref6
$m=[HdmiArcSurround.CaptureFormatPolicy]::BuildFormat(6,$true,0)
Assert-Equal 'float mix align' ([BitConverter]::ToUInt16($m,12)) 24
Assert-Equal 'float mix subtype' $m[24] 3
Assert-Equal 'float mix bit depth' $m[14] 32
$bad=$false
try { [void][HdmiArcSurround.CaptureFormatPolicy]::BuildFormat(6,$false,63) } catch { $bad=$true }
Assert-Equal 'render mask rejected by capture builder' $bad $true
function New-Fixture($Flow,$Name,$Channels,$Mask,$Physical,$PhysicalStatus) {
    [pscustomobject]@{
        Id=$Flow;Name=$Name;Flow=$Flow;State=1;VbCable='Confirmed';Parent='root'
        ActivationHResult='0x00000000';MixHResult='0x00000000';DeviceFormatStatus='Read'
        MixChannels=$Channels;MixRate=48000;MixBits=32
        PhysicalSpeakers=$Physical;PhysicalSpeakersStatus=$PhysicalStatus
        DeviceFormat=[pscustomobject]@{Tag=65534;SubFormat='00000001-0000-0010-8000-00aa00389b71';Rate=48000;Channels=$Channels;ChannelMask=$Mask;ContainerBits=24;ValidBits=24;RawBase64=$ref2}
        MixFormat=[pscustomobject]@{Tag=65534;SubFormat='00000003-0000-0010-8000-00aa00389b71';Rate=48000;Channels=$Channels;ChannelMask=$Mask;ContainerBits=32;ValidBits=32;RawBase64='fixture'}
    }
}
$r=New-Fixture Render 'CABLE Input (VB-Audio Virtual Cable)' 6 63 63 Read
$c=New-Fixture Capture 'CABLE Output (VB-Audio Virtual Cable)' 2 3 $null Missing
Assert-Equal 'render reference ready' (Get-VbFormatState $r Render) Ready
Assert-Equal 'capture stereo known' (Get-VbFormatState $c Capture) StereoReference
Assert-Equal 'capture baseline available' (Get-CaptureWriteBaseline $c).Device $ref2
Assert-Equal 'stock pair found without TV' (Get-StockVbFormatPair @($r,$c)).Capture.Id Capture
Assert-Equal 'duplicate capture rejected' ($null -eq (Get-StockVbFormatPair @($r,$c,$c))) $true
$r.PhysicalSpeakersStatus='Missing'
Assert-Equal 'render speaker layout required' (Get-VbFormatState $r Render) NeedsManual
$r.PhysicalSpeakersStatus='Read'
$c.DeviceFormat.Channels=6;$c.DeviceFormat.ChannelMask=0;$c.MixChannels=6
Assert-Equal 'capture zero mask ready' (Get-VbFormatState $c Capture) Ready
Assert-Equal 'ready capture not writable baseline' ($null -eq (Get-CaptureWriteBaseline $c)) $true
$c.DeviceFormat.ChannelMask=$null
Assert-Equal 'missing capture mask not zero' (Get-VbFormatState $c Capture) NeedsManual
$c.DeviceFormatStatus='Missing'
Assert-Equal 'unreadable format unknown' (Get-VbFormatState $c Capture) Unknown
$c.Name='Renamed'
Assert-Equal 'experimental write tool rejects renamed pair' ($null -eq (Get-StockVbFormatPair @($r,$c))) $true
$tokens=$null;$errors=$null
[void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot '..\tools\Test-CaptureFormat.ps1'),[ref]$tokens,[ref]$errors)
Assert-Equal 'capture tool syntax' @($errors).Count 0

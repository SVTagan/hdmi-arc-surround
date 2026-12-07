# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\src\AudioFormatAssessment.ps1')
Add-Type -Path (Join-Path $PSScriptRoot '..\src\CaptureFormatPolicy.cs')
function Assert-Equal($Name,$Actual,$Expected) {
    if ($Actual -ne $Expected) { throw "$Name failed: $Actual != $Expected" }
    Write-Host "PASS $Name"
}
$key=[HdmiArcSurround.CaptureFormatPolicy]::BuildSpeakerKey()
$v=[HdmiArcSurround.CaptureFormatPolicy]::BuildSpeakerValue()
Assert-Equal 'speaker key length' $key.Length 20
Assert-Equal 'speaker key bytes' ([BitConverter]::ToString($key)) '03-D8-A5-1D-92-D4-DD-4E-8C-23-E0-C0-FF-EE-7F-0E-03-00-00-00'
Assert-Equal 'x64 variant length' $v.Length 24
Assert-Equal 'variant VT_UI4' ([BitConverter]::ToUInt16($v,0)) 19
Assert-Equal 'variant physical mask' ([BitConverter]::ToUInt32($v,8)) 63
$e=[pscustomobject]@{
    Flow='Render';State=1;VbCable='Confirmed';ActivationHResult='0x00000000';MixHResult='0x00000000'
    DeviceFormatStatus='Read';MixChannels=6;MixRate=48000;MixBits=32
    PhysicalSpeakersStatus='Read';PhysicalSpeakers=3
    DeviceFormat=[pscustomobject]@{Tag=65534;SubFormat='00000001-0000-0010-8000-00aa00389b71';Rate=48000;Channels=6;ChannelMask=63;ContainerBits=24;ValidBits=24;RawBase64='/v8GAIC7AAAALw0AEgAYABYAGAA/AAAAAQAAAAAAEACAAACqADibcQ=='}
    MixFormat=[pscustomobject]@{RawBase64='/v8GAIC7AAAAlBEAGAAgABYAIAA/AAAAAwAAAAAAEACAAACqADibcQ=='}
}
Assert-Equal 'intermediate baseline allowed' (Test-RenderSpeakerBaseline $e) $true
$e.PhysicalSpeakers=63
Assert-Equal 'already configured blocked from write' (Test-RenderSpeakerBaseline $e) $false
$e.PhysicalSpeakers=3;$e.PhysicalSpeakersStatus='Missing'
Assert-Equal 'absent mask blocked' (Test-RenderSpeakerBaseline $e) $false
$e.PhysicalSpeakersStatus='Read';$e.VbCable='Other'
Assert-Equal 'non cable blocked' (Test-RenderSpeakerBaseline $e) $false
$e.VbCable='Confirmed';$e.MixFormat.RawBase64='other'
Assert-Equal 'unexpected mix blocked' (Test-RenderSpeakerBaseline $e) $false
$tokens=$null;$errors=$null
[void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot '..\tools\Test-RenderSpeakers.ps1'),[ref]$tokens,[ref]$errors)
Assert-Equal 'speaker tool syntax' @($errors).Count 0

# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\src\AudioFormatAssessment.ps1')
Add-Type -Path (Join-Path $PSScriptRoot '..\src\CaptureFormatPolicy.cs')
function Assert-Equal($Name,$Actual,$Expected) {
    if ($Actual -ne $Expected) { throw "$Name failed: $Actual != $Expected" }
    Write-Host "PASS $Name"
}
$stereo='/v8CAIC7AAAAZQQABgAYABYAGAADAAAAAQAAAAAAEACAAACqADibcQ=='
$surround='/v8GAIC7AAAALw0AEgAYABYAGAA/AAAAAQAAAAAAEACAAACqADibcQ=='
Assert-Equal 'render stereo bytes' ([Convert]::ToBase64String([HdmiArcSurround.CaptureFormatPolicy]::BuildRenderFormat(2,$false))) $stereo
Assert-Equal 'render 5.1 device reference bytes' ([Convert]::ToBase64String([HdmiArcSurround.CaptureFormatPolicy]::BuildRenderFormat(6,$false))) $surround
$m=[HdmiArcSurround.CaptureFormatPolicy]::BuildRenderFormat(6,$true)
Assert-Equal 'render mix mask 63' ([BitConverter]::ToUInt32($m,20)) 63
Assert-Equal 'render mix six channels' ([BitConverter]::ToUInt16($m,2)) 6
Assert-Equal 'render mix float' $m[24] 3
$bad=$false
try { [void][HdmiArcSurround.CaptureFormatPolicy]::BuildRenderFormat(8,$true) } catch { $bad=$true }
Assert-Equal 'render 7.1 rejected' $bad $true
$e=[pscustomobject]@{
    Flow='Render';State=1;VbCable='Confirmed';ActivationHResult='0x00000000';MixHResult='0x00000000'
    DeviceFormatStatus='Read';MixChannels=2;MixRate=48000;MixBits=32
    PhysicalSpeakersStatus='Missing';PhysicalSpeakers=$null
    DeviceFormat=[pscustomobject]@{Tag=65534;SubFormat='00000001-0000-0010-8000-00aa00389b71';Rate=48000;Channels=2;ChannelMask=3;ContainerBits=24;ValidBits=24;RawBase64=$stereo}
    MixFormat=[pscustomobject]@{Tag=65534;SubFormat='00000003-0000-0010-8000-00aa00389b71';Rate=48000;Channels=2;ChannelMask=3;ContainerBits=32;ValidBits=32;RawBase64='fixture'}
}
Assert-Equal 'missing physical property stereo allowed' (Get-RenderWriteBaseline $e).Device $stereo
$e.PhysicalSpeakersStatus='Read';$e.PhysicalSpeakers=3
Assert-Equal 'explicit stereo physical mask allowed' (Get-RenderWriteBaseline $e).Physical 3
$e.PhysicalSpeakers=63
Assert-Equal 'inconsistent physical mask blocked' ($null -eq (Get-RenderWriteBaseline $e)) $true
$e.PhysicalSpeakers=3;$e.MixFormat.ChannelMask=0
Assert-Equal 'nonreference mix mask blocked' ($null -eq (Get-RenderWriteBaseline $e)) $true
$e.MixFormat.ChannelMask=3;$e.VbCable='Other'
Assert-Equal 'non cable blocked' ($null -eq (Get-RenderWriteBaseline $e)) $true
$e.VbCable='Confirmed';$e.DeviceFormatStatus='Missing'
Assert-Equal 'unknown format blocked' ($null -eq (Get-RenderWriteBaseline $e)) $true
$tokens=$null;$errors=$null
[void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot '..\tools\Test-RenderFormat.ps1'),[ref]$tokens,[ref]$errors)
Assert-Equal 'render tool syntax' @($errors).Count 0

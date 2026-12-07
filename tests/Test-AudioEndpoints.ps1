# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\src\AudioEndpoints.ps1')
Add-Type -Path (Join-Path $PSScriptRoot '..\src\CoreAudio.cs') -ErrorAction Stop
function Assert-Equal {
    param([string]$Name, $Actual, $Expected)
    if ($Actual -ne $Expected) { throw "$Name failed: $Actual != $Expected" }
    Write-Host "PASS $Name"
}
$unsupported = -2004287480 # 0x88890008, AUDCLNT_E_UNSUPPORTED_FORMAT
foreach ($rate in @(48000,44100)) {
    foreach ($extended in @($true,$false)) {
        $bytes = [HdmiArcSurround.CoreAudio]::BuildAc3Format($rate,$extended)
        Assert-Equal 'format length' $bytes.Length $(if ($extended) {52} else {40})
        Assert-Equal 'format tag' ([BitConverter]::ToUInt16($bytes,0)) 65534
        Assert-Equal 'carrier channels' ([BitConverter]::ToUInt16($bytes,2)) 2
        Assert-Equal 'carrier rate' ([BitConverter]::ToInt32($bytes,4)) $rate
        Assert-Equal 'carrier bytes/sec' ([BitConverter]::ToInt32($bytes,8)) ($rate*4)
        Assert-Equal 'carrier align' ([BitConverter]::ToUInt16($bytes,12)) 4
        Assert-Equal 'carrier bits' ([BitConverter]::ToUInt16($bytes,14)) 16
        Assert-Equal 'cbSize' ([BitConverter]::ToUInt16($bytes,16)) $(if ($extended) {34} else {22})
        Assert-Equal 'valid bits' ([BitConverter]::ToUInt16($bytes,18)) 16
        Assert-Equal '5.1 mask' ([BitConverter]::ToInt32($bytes,20)) 63
        Assert-Equal 'AC3 subtype bytes' ([BitConverter]::ToString($bytes,24,16)) '92-00-00-00-00-00-10-00-80-00-00-AA-00-38-9B-71'
        if ($extended) {
            Assert-Equal 'encoded rate' ([BitConverter]::ToInt32($bytes,40)) $rate
            Assert-Equal 'encoded channels' ([BitConverter]::ToInt32($bytes,44)) 6
            Assert-Equal 'encoded avg bytes' ([BitConverter]::ToInt32($bytes,48)) 0
        }
    }
}
Assert-Equal 'extended supported' ([HdmiArcSurround.CoreAudio]::ClassifyProbe(0,$null)) 'Supported'
Assert-Equal 'plain fallback supported' ([HdmiArcSurround.CoreAudio]::ClassifyProbe($unsupported,0)) 'Supported'
Assert-Equal 'both unsupported' ([HdmiArcSurround.CoreAudio]::ClassifyProbe($unsupported,$unsupported)) 'Unsupported'
Assert-Equal 'failure not unsupported' ([HdmiArcSurround.CoreAudio]::ClassifyProbe(-1,$unsupported)) 'Unknown'
Assert-Equal 'nonzero success status not supported' ([HdmiArcSurround.CoreAudio]::ClassifyProbe(1,1)) 'Unknown'

$core = @(
    @{Id='render-1';Flow='Render';State=1;MixChannels=2;Ac3At48k=@{State='Unsupported'}},
    @{Id='render-2';Flow='Render';State=1;MixChannels=2;Ac3At48k=@{State='Supported'}},
    @{Id='capture-1';Flow='Capture';State=1;MixChannels=2},
    @{Id='unknown';Flow='Render';State=1}
)
$pnp = @(
    @{InstanceId='SWD\MMDEVAPI\RENDER-1';Name='renamed cable';Parent='ROOT\MEDIA\A';Status='OK'},
    @{InstanceId='SWD\MMDEVAPI\render-2';Name='same name';Parent='HDAUDIO\B';Status='OK'},
    @{InstanceId='SWD\MMDEVAPI\capture-1';Name='same name';Parent='ROOT\MEDIA\A';Status='OK'}
)
$media = @(
    @{InstanceId='ROOT\MEDIA\A';HardwareIdsKnown=$true;HardwareIds=@('VBAudioVACWDM');Provider='VB-Audio Software';Status='OK';ProblemCode=0},
    @{InstanceId='HDAUDIO\B';HardwareIdsKnown=$true;HardwareIds=@('HDAUDIO\B')}
)
$rows = @(Join-AudioEndpointInventory -Core $core -Pnp $pnp -CableMedia $media)
Assert-Equal 'all core endpoints retained' $rows.Count 4
Assert-Equal 'renamed render mapped' $rows[0].VbCable 'Confirmed'
Assert-Equal 'other parent not cable' $rows[1].VbCable 'Other'
Assert-Equal 'capture mapped independently of name' $rows[2].VbCable 'Confirmed'
Assert-Equal 'unmatched PnP unknown' $rows[3].VbCable 'Unknown'
Assert-Equal 'AC3 associated with own ID' $rows[1].Ac3At48k.State 'Supported'
$pnp += $pnp[0]
$rows = @(Join-AudioEndpointInventory -Core $core -Pnp $pnp -CableMedia $media)
Assert-Equal 'duplicate PnP match unknown' $rows[0].VbCable 'Unknown'
$media[0].ProblemCode=10
$rows = @(Join-AudioEndpointInventory -Core $core -Pnp $pnp -CableMedia $media)
Assert-Equal 'unhealthy parent not confirmed' $rows[2].VbCable 'Unknown'
Assert-Equal 'empty inventory retained' @(Join-AudioEndpointInventory -Core @() -Pnp @() -CableMedia @()).Count 0

$tokens=$null; $errors=$null
[void][System.Management.Automation.Language.Parser]::ParseFile(
    (Join-Path $PSScriptRoot '..\tools\Inspect-AudioEndpoints.ps1'), [ref]$tokens, [ref]$errors)
Assert-Equal 'diagnostic script syntax' @($errors).Count 0


# Device-format property parsing is independent of the shared mix format.
$pcm = [byte[]](1,0,2,0,128,187,0,0,0,238,2,0,4,0,16,0)
$f = [HdmiArcSurround.CoreAudio]::ParseDeviceFormat($pcm)
Assert-Equal 'legacy PCM channels' $f.Channels 2
Assert-Equal 'legacy PCM rate' $f.Rate 48000
Assert-Equal 'legacy PCM valid bits' $f.ValidBits 16
Assert-Equal 'legacy PCM mask absent' ($null -eq $f.ChannelMask) $true
Assert-Equal 'legacy PCM raw snapshot' $f.RawBase64 ([Convert]::ToBase64String($pcm))
$ext = [HdmiArcSurround.CoreAudio]::BuildAc3Format(48000,$false)
# Convert the fixture to six-channel PCM with 24 valid bits in a 32-bit container.
$ext[2]=6; $ext[12]=24; $ext[14]=32; $ext[18]=24; $ext[24]=1
[Array]::Copy([BitConverter]::GetBytes([int](48000*24)),0,$ext,8,4)
$f = [HdmiArcSurround.CoreAudio]::ParseDeviceFormat($ext)
Assert-Equal 'extensible PCM channels' $f.Channels 6
Assert-Equal 'extensible container bits' $f.ContainerBits 32
Assert-Equal 'extensible valid bits' $f.ValidBits 24
Assert-Equal 'extensible back mask' $f.ChannelMask 63
Assert-Equal 'extensible PCM subtype' $f.SubFormat '00000001-0000-0010-8000-00aa00389b71'
[Array]::Copy([BitConverter]::GetBytes([int]0x60f),0,$ext,20,4)
Assert-Equal 'side mask distinct' ([HdmiArcSurround.CoreAudio]::ParseDeviceFormat($ext)).ChannelMask 1551
[Array]::Clear($ext,20,4)
Assert-Equal 'zero capture mask retained' ([HdmiArcSurround.CoreAudio]::ParseDeviceFormat($ext)).ChannelMask 0
foreach ($bad in @([byte[]]@(1,0),[byte[]]($ext[0..38]),[byte[]]($pcm+@(0)))) {
    $rejected=$false
    try { [void][HdmiArcSurround.CoreAudio]::ParseDeviceFormat($bad) } catch { $rejected=$true }
    Assert-Equal 'truncated format rejected' $rejected $true
}
$core[0].DeviceFormat=$f
$core[0].DeviceFormatStatus='Read'
$core[0].PhysicalSpeakers=63
$core[0].PhysicalSpeakersStatus='Read'
$rows=@(Join-AudioEndpointInventory -Core $core -Pnp $pnp -CableMedia $media)
Assert-Equal 'device format retained per ID' $rows[0].DeviceFormat.Channels 6
Assert-Equal 'mix channels independent' $rows[0].MixChannels 2
Assert-Equal 'physical mask retained' $rows[0].PhysicalSpeakers 63
Assert-Equal 'missing format not invented' ($null -eq $rows[1].DeviceFormat) $true

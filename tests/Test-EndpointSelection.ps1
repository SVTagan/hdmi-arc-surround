# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\src\EndpointSelection.ps1')
function Assert-Equal {
    param([string]$Name,$Actual,$Expected)
    if ($Actual -ne $Expected) { throw "$Name failed: $Actual != $Expected" }
    Write-Host "PASS $Name"
}
function New-EndpointFixture {
    param($Id,$Flow,$VbCable,$Parent,$Ac3='Unsupported',$Name='same name')
    [pscustomobject]@{
        Id=$Id; Flow=$Flow; State=1; VbCable=$VbCable; Parent=$Parent; Name=$Name
        ActivationHResult='0x00000000'; MixChannels=2; MixRate=48000
        Ac3At48k=@{State=$Ac3}
    }
}
$capture=New-EndpointFixture 'capture' Capture Confirmed 'cable'
$render=New-EndpointFixture 'render' Render Confirmed 'cable'
$render16=New-EndpointFixture 'render16' Render Confirmed 'cable'
$tv=New-EndpointFixture 'tv' Render Other 'gpu' Supported
$monitor=New-EndpointFixture 'monitor' Render Other 'gpu'
$unknown=New-EndpointFixture 'unknown' Render Unknown 'unknown' Supported
$base=@($capture,$render,$render16,$tv,$monitor)
$r=Get-AudioEndpointCandidates $base
Assert-Equal 'ordinary case ready' $r.State 'Ready'
Assert-Equal 'unique capture' $r.Capture.Id 'capture'
Assert-Equal 'both cable renders kept for explicit choice' $r.Render.Count 2
Assert-Equal 'TV sole AC3 candidate' $r.Output.Count 1
Assert-Equal 'AC3 output exact ID' $r.Output[0].Id 'tv'
$r=Get-AudioEndpointCandidates (@($base)+@($unknown))
Assert-Equal 'unknown membership excluded' $r.Output.Count 1
Assert-Equal 'unknown warned' $r.UncertainOutputCount 1
$r=Get-AudioEndpointCandidates @($capture,$render,$monitor)
Assert-Equal 'disconnected TV' $r.State 'Ac3OutputMissing'
$r=Get-AudioEndpointCandidates @($capture,$render,$unknown)
Assert-Equal 'unconfirmed output not offered' $r.State 'Ac3OutputUnknown'
$r=Get-AudioEndpointCandidates @($render,$tv)
Assert-Equal 'no capture blocks' $r.State 'CableCaptureUnresolved'
$r=Get-AudioEndpointCandidates (@($base)+@(New-EndpointFixture 'capture2' Capture Confirmed 'cable'))
Assert-Equal 'multiple capture blocks' $r.State 'CableCaptureUnresolved'
$r=Get-AudioEndpointCandidates (@($base)+@(New-EndpointFixture 'capture2' Capture Unknown 'cable'))
Assert-Equal 'unknown same parent capture blocks' $r.State 'CableCaptureUnresolved'
$r=Get-AudioEndpointCandidates @($capture,$tv)
Assert-Equal 'no cable render blocks' $r.State 'CableRenderUnresolved'
$r=Get-AudioEndpointCandidates (@($base)+@(New-EndpointFixture 'render2' Render Confirmed 'othercable'))
Assert-Equal 'different cable parent blocks' $r.State 'CableRenderUnresolved'
$r=Get-AudioEndpointCandidates (@($base)+@(New-EndpointFixture 'tv2' Render Other 'gpu' Supported))
Assert-Equal 'two AC3 outputs retained for explicit choice' $r.Output.Count 2
$r=Get-AudioEndpointCandidates (@($base)+@($tv))
Assert-Equal 'duplicate ID blocks' $r.State 'EndpointInventoryAmbiguous'
$tv.State=2
$r=Get-AudioEndpointCandidates $base
Assert-Equal 'inactive output excluded' $r.State 'Ac3OutputMissing'
$tv.State=1
$tv.ActivationHResult='0x80070005'
$r=Get-AudioEndpointCandidates $base
Assert-Equal 'activation failure excluded' $r.State 'Ac3OutputUnknown'
$tv.ActivationHResult='0x00000000'
Assert-Equal 'empty inventory blocks' (Get-AudioEndpointCandidates @()).State 'CableCaptureUnresolved'
foreach ($f in @(
    @{Text='1';Index=0},@{Text=' 2 ';Index=1},@{Text='0';Index=-1},@{Text='';Index=-1},
    @{Text='3';Index=-2},@{Text='-1';Index=-2},@{Text='abc';Index=-2},@{Text='999999999999';Index=-2}
)) { Assert-Equal "choice '$($f.Text)'" (Get-EndpointChoiceIndex $f.Text 2) $f.Index }
$tokens=$null; $errors=$null
[void][System.Management.Automation.Language.Parser]::ParseFile(
    (Join-Path $PSScriptRoot '..\tools\Select-AudioEndpoints.ps1'),[ref]$tokens,[ref]$errors)
Assert-Equal 'selection script syntax' @($errors).Count 0

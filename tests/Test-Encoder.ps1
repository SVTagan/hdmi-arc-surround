# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\src\Encoder.ps1')
function Assert-Equal($Name,$Actual,$Expected) {
    if ($Actual -ne $Expected) { throw "$Name failed: $Actual != $Expected" }
    Write-Host "PASS $Name"
}
$inId='{0.0.1.00000000}.{14c71bdc-1e2e-4504-adcd-41b2ea65a835}'
$outId='{0.0.0.00000000}.{32a9687e-b47b-4c17-96fd-d5ac5cb9ff9a}'
$config=New-EncoderConfigText $inId $outId
$lines=$config -split '\r?\n'
Assert-Equal 'config input exact' ($lines -contains "in_id=$inId") $true
Assert-Equal 'config output exact' ($lines -contains "out_id=$outId") $true
Assert-Equal 'no upmix' ($lines -contains 'upmix=off') $true
Assert-Equal 'no loopback' ($lines -contains 'loopback=0') $true
Assert-Equal 'no spdif fallback' ($lines -contains 'out_spdif=0') $true
foreach ($bad in @($outId,($inId+[char]10+'bitrate=1'),'invalid')) {
    $rejected=$false
    try { [void](New-EncoderConfigText $bad $outId) } catch { $rejected=$true }
    Assert-Equal 'invalid capture rejected' $rejected $true
}
$spec=Get-EncoderPackageSpec
Assert-Equal 'pinned archive size' $spec.Size 78407487
Assert-Equal 'pinned hash length' $spec.Sha256.Length 64
Assert-Equal 'completed needs startup marker' (Get-EncoderRunAssessment 0 $false $false) Failed
Assert-Equal 'success and marker' (Get-EncoderRunAssessment 0 $true $false) Completed
Assert-Equal 'nonzero not success' (Get-EncoderRunAssessment 1 $true $false) Failed
Assert-Equal 'access denied separate' (Get-EncoderRunAssessment 1 $false $true) AccessDenied
$o=[pscustomobject]@{Id=$outId;State=1;Flow='Render';VbCable='Other';ActivationHResult='0x00000000';Ac3At48k=@{State='Supported'};Parent='gpu';Name='TV'}
Assert-Equal 'same output supported' (Test-EncoderOutputStillValid $o @($o)) $true
Assert-Equal 'duplicate output rejected' (Test-EncoderOutputStillValid $o @($o,$o)) $false
$o.Ac3At48k.State='Unknown'
Assert-Equal 'unknown output rejected' (Test-EncoderOutputStillValid $o @($o)) $false
$tokens=$null;$errors=$null
[void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot '..\tools\Test-Encoder.ps1'),[ref]$tokens,[ref]$errors)
Assert-Equal 'encoder tool syntax' @($errors).Count 0


$pair=[pscustomobject]@{Render=[pscustomobject]@{Name='CABLE Input'};Capture=[pscustomobject]@{Name='CABLE Output'}}
$output=[pscustomobject]@{Name='Smart TV'}
foreach ($lang in @('ru','en')) {
    $msg=Get-Content -LiteralPath (Join-Path $PSScriptRoot "..\locales\$lang.json") -Raw -Encoding UTF8 | ConvertFrom-Json
    $path=Get-EncoderSignalPath $pair $output $msg.EncoderSignalPath
    Assert-Equal "$lang signal path includes all stages in order" ($path -match 'CABLE Input.*CABLE Output.*AC3 Encoder.*Smart TV') $true
    $speaker=$msg.EncoderSpeakerCheck -f 'Renamed virtual input'
    $trial=$msg.EncoderTrialNotice -f 60,'Renamed virtual input'
    Assert-Equal "$lang speaker check names selected device" ($speaker.Contains('Renamed virtual input') -and $speaker.Contains('mmsys.cpl')) $true
    Assert-Equal "$lang trial notice duration and selected device" ($trial.Contains('60') -and $trial.Contains('Renamed virtual input')) $true
}

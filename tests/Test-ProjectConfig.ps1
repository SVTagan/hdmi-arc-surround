# SPDX-License-Identifier: GPL-3.0-only
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\src\Encoder.ps1')
. (Join-Path $PSScriptRoot '..\src\ProjectConfig.ps1')
. (Join-Path $PSScriptRoot '..\src\AudioFormatAssessment.ps1')
function Assert-Equal($Name,$Actual,$Expected) {
    if ($Actual -ne $Expected) { throw "$Name failed: $Actual != $Expected" }
    Write-Host "PASS $Name"
}
$r=[pscustomobject]@{Id='{0.0.0.00000000}.{92f66b12-df24-44a8-9156-ff28f1744a58}';Name='Renamed render';State=1;Flow='Render';VbCable='Confirmed';Parent='root';ActivationHResult='0x00000000'}
$c=[pscustomobject]@{Id='{0.0.1.00000000}.{14c71bdc-1e2e-4504-adcd-41b2ea65a835}';Name='Renamed capture';State=1;Flow='Capture';VbCable='Confirmed';Parent='root';ActivationHResult='0x00000000'}
$o=[pscustomobject]@{Id='{0.0.0.00000000}.{32a9687e-b47b-4c17-96fd-d5ac5cb9ff9a}';Name='TV'}
$pair=Get-SelectedVbFormatPair @($r,$c) $r.Id $c.Id
Assert-Equal 'renamed pair resolved by confirmed IDs' $pair.Render.Id $r.Id
$r.Name='CABLE In 16ch (VB-Audio Virtual Cable)'
Assert-Equal 'known 16ch excluded' ($null -eq (Get-SelectedVbFormatPair @($r,$c) $r.Id $c.Id)) $true
$r.Name='Renamed render'
Assert-Equal 'duplicate IDs blocked' ($null -eq (Get-SelectedVbFormatPair @($r,$r,$c) $r.Id $c.Id)) $true
$c.Parent='other'
Assert-Equal 'different parents blocked' ($null -eq (Get-SelectedVbFormatPair @($r,$c) $r.Id $c.Id)) $true
$c.Parent='root'
$config=New-ProjectConfig ru $pair $o
Assert-Equal 'tray startup off default' $config.runtime.start_with_windows $false
Assert-Equal 'encoder startup off default' $config.runtime.start_encoder $false
$dir=Join-Path ([IO.Path]::GetTempPath()) ('hdmi-config-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($dir)
try {
    Write-ProjectConfig $dir $config
    $read=Read-ProjectConfig $dir
    Assert-Equal 'config roundtrip capture' $read.audio.capture.id $c.Id
    $read.runtime.start_encoder=$true
    Write-ProjectConfig $dir $read
    $read=Read-ProjectConfig $dir
    Assert-Equal 'atomic config replacement' $read.runtime.start_encoder $true
    Assert-Equal 'preferences retained on reconfigure' (New-ProjectConfig en $pair $o $read).runtime.start_encoder $true
    $read.runtime.start_encoder='false'
    $bad=$false
    try { Write-ProjectConfig $dir $read } catch { $bad=$true }
    Assert-Equal 'non-boolean rejected' $bad $true
    Assert-Equal 'previous config unchanged' (Read-ProjectConfig $dir).runtime.start_encoder $true
    $read=Read-ProjectConfig $dir
    $read.audio.output.id=$r.Id
    $bad=$false
    try { Assert-ProjectConfig $read } catch { $bad=$true }
    Assert-Equal 'cable as output rejected' $bad $true
} finally { Remove-Item -LiteralPath $dir -Recurse -Force }
foreach ($name in @('Configure-Local.ps1','Configure-VbCableAudio.ps1','Test-Encoder.ps1','Start-Local.ps1')) {
    $tokens=$null;$errors=$null
    [void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot "..\tools\$name"),[ref]$tokens,[ref]$errors)
    Assert-Equal "$name syntax" @($errors).Count 0
}

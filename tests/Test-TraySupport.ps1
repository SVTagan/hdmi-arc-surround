# SPDX-License-Identifier: GPL-3.0-only
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\src\TraySupport.ps1')
Add-Type -Path (Join-Path $PSScriptRoot '..\src\OwnedEncoder.cs')
function Assert-Equal($Name,$Actual,$Expected) {
    if ($Actual -ne $Expected) { throw "$Name failed: $Actual != $Expected" }
    Write-Host "PASS $Name"
}
$root='D:\Program Files\HDMI ARC Surround'
$ps='C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe'
$arg=Get-LocalStartupArguments $root
Assert-Equal 'startup argument quoted' $arg '-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "D:\Program Files\HDMI ARC Surround\tools\Start-Local.ps1"'
$link=[pscustomobject]@{TargetPath=$ps;Arguments=$arg;WorkingDirectory=$root}
Assert-Equal 'own shortcut recognized' (Test-LocalStartupIdentity $link $root $ps) $true
Assert-Equal 'other installation shortcut excluded' (Test-LocalStartupIdentity $link 'C:\Other' $ps) $false
$link.Arguments+=' -extra'
Assert-Equal 'modified arguments excluded' (Test-LocalStartupIdentity $link $root $ps) $false
Assert-Equal 'no process stopped' (Get-TrayProcessState $false $false) Stopped
Assert-Equal 'unconfirmed process starting' (Get-TrayProcessState $true $false) Starting
Assert-Equal 'confirmed process running' (Get-TrayProcessState $true $true) Running
Assert-Equal 'exited process not running' (Get-TrayProcessState $false $true) Stopped
# Compile and inspect native interop; no real encoder, console signals or shortcut changes in CI.
Assert-Equal 'native process helper compiled' ([bool]('HdmiArcSurround.OwnedEncoder' -as [type])) $true
foreach ($name in @('Start-Local.ps1','Configure-Local.ps1','Uninstall-Local.ps1')) {
    $tokens=$null;$errors=$null
    [void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot "..\tools\$name"),[ref]$tokens,[ref]$errors)
    Assert-Equal "$name syntax" @($errors).Count 0
}

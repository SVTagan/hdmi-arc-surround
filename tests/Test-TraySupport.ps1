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
$launcher=Get-LocalLauncherPath $root
Assert-Equal 'launcher path' $launcher 'D:\Program Files\HDMI ARC Surround\HDMI ARC Surround.exe'
$link=[pscustomobject]@{TargetPath=$launcher;Arguments='';WorkingDirectory=$root}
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


$link=[pscustomobject]@{TargetPath=$ps;Arguments=('-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "{0}"' -f (Join-Path $root 'tools\Start-Local.ps1'));WorkingDirectory=$root}
Assert-Equal 'legacy own shortcut recognized for migration' (Test-LocalStartupIdentity $link $root $ps) $true
Add-Type -Path (Join-Path $PSScriptRoot '..\src\TrayIcons.cs') -ReferencedAssemblies System.Drawing
foreach ($state in @('Stopped','Starting','Running')) {
    $icon=[HdmiArcSurround.TrayIcons]::Create($state)
    try { Assert-Equal "$state icon size" $icon.Width 32 } finally { $icon.Dispose() }
}
$temp=Join-Path ([IO.Path]::GetTempPath()) ('hdmi-launcher-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory((Join-Path $temp 'src'))
try {
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '..\src\TrayLauncher.cs') -Destination (Join-Path $temp 'src')
    Build-LocalTrayLauncher $temp
    $bytes=[IO.File]::ReadAllBytes((Get-LocalLauncherPath $temp))
    $pe=[BitConverter]::ToInt32($bytes,60)
    Assert-Equal 'GUI launcher PE subsystem' ([BitConverter]::ToUInt16($bytes,$pe+24+68)) 2
    Assert-Equal 'GUI launcher x64' ([BitConverter]::ToUInt16($bytes,$pe+4)) 34404
    Build-LocalTrayLauncher $temp
    Assert-Equal 'launcher replacement' (Test-Path -LiteralPath (Get-LocalLauncherPath $temp) -PathType Leaf) $true
} finally { Remove-Item -LiteralPath $temp -Recurse -Force }

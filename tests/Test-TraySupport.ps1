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
    try { Assert-Equal "$state icon size" $icon.Width ([HdmiArcSurround.TrayIcons]::Size) } finally { $icon.Dispose() }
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


foreach ($size in @(16,20,24,32,48,64)) {
    $icon=[HdmiArcSurround.TrayIcons]::Create('Starting',$size,2,$false)
    try { Assert-Equal "wave icon $size" $icon.Width $size } finally { $icon.Dispose() }
}
Assert-Equal 'six animation frames' ([HdmiArcSurround.TrayIcons]::FrameCount) 6
Add-Type -AssemblyName System.Windows.Forms,System.Drawing
Add-Type -Path (Join-Path $PSScriptRoot '..\src\TrayMenu.cs') -ReferencedAssemblies System.Drawing,System.Windows.Forms
$menu=New-Object HdmiArcSurround.TrayMenu
try {
    $menu.AddHeader('HDMI ARC Surround','Stopped')
    Assert-Equal 'header title' $menu.Items[0].Text 'HDMI ARC Surround'
    Assert-Equal 'header status disabled' $menu.Items[1].Enabled $false
    $item=$menu.Items.Add('Start')
    $menu.SetGlyph($item,'Play')
    $menu.ApplyTheme()
    Assert-Equal 'menu item retained' $item.Tag Play
    Assert-Equal 'no separate check margin' $menu.ShowCheckMargin $false
} finally { $menu.Dispose() }
$source=Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\tools\Start-Local.ps1') -Raw
Assert-Equal 'no left click override' ($source -match 'Add_MouseClick') $false
Assert-Equal 'no progress window' ($source -match 'Windows.Forms.ProgressBar|Windows.Forms.Form\b') $false

Assert-Equal 'preflight restarts observation timer' ($source -match 'if \(\$script:timer\) \{ \$script:timer.Start\(\) \}') $true

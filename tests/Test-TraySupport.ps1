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
    $updateItem=$menu.Items.Add('Check for updates')
    $menu.SetGlyph($updateItem,'Update')
    Assert-Equal 'update glyph assigned' $updateItem.Tag Update
    Assert-Equal 'no separate check margin' $menu.ShowCheckMargin $false
    $rendererType=$menu.Renderer.GetType()
    $glyphTop=$rendererType.GetMethod('GlyphTop',[Reflection.BindingFlags]'Static,NonPublic')
    foreach ($bounds in @([Drawing.Rectangle]::new(30,0,120,18),[Drawing.Rectangle]::new(30,4,120,20),[Drawing.Rectangle]::new(30,9,120,24))) {
        Assert-Equal 'glyph center follows text bounds' ($glyphTop.Invoke($null,@($bounds))+8) ($bounds.Y+$bounds.Height/2.0)
    }
} finally { $menu.Dispose() }
$source=Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\tools\Start-Local.ps1') -Raw
Assert-Equal 'no left click override' ($source -match 'Add_MouseClick') $false
Assert-Equal 'no progress window' ($source -match 'Windows.Forms.ProgressBar|Windows.Forms.Form\b') $false

Assert-Equal 'preflight restarts observation timer' ($source -match 'if \(\$script:timer\) \{ \$script:timer.Start\(\) \}') $true


# Classify output failures without weakening the encoder's original gate.
. (Join-Path $PSScriptRoot '..\src\Encoder.ps1')
$o=[pscustomobject]@{Id='saved';State=1;Flow='Render';VbCable='Other';ActivationHResult='0x00000000';Ac3At48k=@{State='Supported'};Parent='gpu';Name='TV'}
Assert-Equal 'saved output ready' (Get-SavedOutputState saved @($o)) Ready
Assert-Equal 'missing output unavailable' (Get-SavedOutputState saved @()) TrayHdmiUnavailable
Assert-Equal 'duplicate output unavailable' (Get-SavedOutputState saved @($o,$o)) TrayHdmiUnavailable
$o.State=2
Assert-Equal 'inactive output unavailable' (Get-SavedOutputState saved @($o)) TrayHdmiUnavailable
$o.State=1
$o.Flow='Capture'
Assert-Equal 'non-render output unavailable' (Get-SavedOutputState saved @($o)) TrayHdmiUnavailable
$o.Flow='Render'
$o.VbCable='Unknown'
Assert-Equal 'unknown output identity unavailable' (Get-SavedOutputState saved @($o)) TrayHdmiUnavailable
$o.VbCable='Other'
$o.ActivationHResult='0x88890004'
Assert-Equal 'failed activation unavailable' (Get-SavedOutputState saved @($o)) TrayHdmiUnavailable
$o.ActivationHResult='0x00000000'
$o.Ac3At48k.State='Unsupported'
Assert-Equal 'active output without AC3 distinguished' (Get-SavedOutputState saved @($o)) TrayAc3Unsupported
$o.Ac3At48k.State='Unknown'
Assert-Equal 'unknown AC3 distinguished' (Get-SavedOutputState saved @($o)) TrayAc3Unknown
$o.Ac3At48k=$null
Assert-Equal 'missing probe not accepted' (Get-SavedOutputState saved @($o)) TrayAc3Unknown
$o.Ac3At48k=@{State='Supported'}
Assert-Equal 'restored output ready' (Get-SavedOutputState saved @($o)) Ready
foreach ($lang in @('ru','en')) {
    $msg=Get-Content -LiteralPath (Join-Path $PSScriptRoot "..\locales\$lang.json") -Raw -Encoding UTF8 | ConvertFrom-Json
    $unsupported=Get-TrayStartErrorMessage $msg TrayAc3Unsupported
    Assert-Equal "$lang AC3 guidance" ($unsupported.Contains('Dolby Digital (AC3)') -and -not $unsupported.Contains('Bypass') -and -not $unsupported.Contains('Configure.bat')) $true
    Assert-Equal "$lang unavailable guidance" ((Get-TrayStartErrorMessage $msg TrayHdmiUnavailable).Contains('Configure.bat')) $true
    Assert-Equal "$lang generic failure retains detail" (Get-TrayStartErrorMessage $msg 'fixture failure') ($msg.StartReconfigure+' fixture failure')
}

# Execute the actual completion handler. A mock warning reenters it as
# a WinForms modal message loop would.
$tokens=$null; $errors=$null
$ast=[System.Management.Automation.Language.Parser]::ParseInput($source,[ref]$tokens,[ref]$errors)
$complete=$ast.Find({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Complete-TrayPreflight'},$true)
. ([scriptblock]::Create($complete.Extent.Text))
$script:msg=Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\locales\en.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$script:warningCount=0
$script:menuUpdates=0
$script:lastWarning=$null
function Update-TrayMenu {
    Assert-Equal 'completion clears worker before menu update' ($null -eq $script:preflight) $true
    Assert-Equal 'completion clears pending before menu update' ($null -eq $script:pending) $true
    $script:menuUpdates++
}
function Show-TrayError($Message) {
    $script:warningCount++
    if ($script:warningCount -gt 8) { throw 'Reentrant warning loop.' }
    $script:lastWarning=$Message
    Assert-Equal 'menu restored before warning' $script:menuUpdates $script:warningCount
    Complete-TrayPreflight
    Complete-TrayPreflight
}
function Invoke-FailedPreflightFixture([string]$Body) {
    $worker=[PowerShell]::Create()
    [void]$worker.AddScript($Body)
    $script:preflight=$worker
    $script:pending=$worker.BeginInvoke()
    if (-not $script:pending.AsyncWaitHandle.WaitOne(15000)) { $worker.Dispose(); throw 'Fixture timeout.' }
    Complete-TrayPreflight
    Complete-TrayPreflight
    Assert-Equal 'failed preflight consumed' ($null -eq $script:preflight -and $null -eq $script:pending) $true
}
Invoke-FailedPreflightFixture '[pscustomobject]@{Plan=$null;Logging=$false;ErrorMessage="TrayAc3Unsupported"}'
Assert-Equal 'single warning on AC3 refusal' $script:warningCount 1
Assert-Equal 'localized AC3 failure' $script:lastWarning $script:msg.TrayAc3Unsupported
Invoke-FailedPreflightFixture 'throw "fixture EndInvoke failure"'
Assert-Equal 'retry and EndInvoke failure warn once' $script:warningCount 2
Invoke-FailedPreflightFixture 'Write-Error "fixture stream failure"'
Assert-Equal 'worker stream failure warns once' $script:warningCount 3
Assert-Equal 'modal warning guard present' ($source -match 'if \(\$script:showingError\) \{ return \}') $true


# Regression for the actual worker's catch path (rather than a pre-made result).
$workerAst=$ast.Find({param($n) $n -is [System.Management.Automation.Language.ScriptBlockExpressionAst] -and $n.Extent.Text.Contains('param([string]$Root)') -and $n.Extent.Text.Contains('Read-ProjectConfig $Root')},$true)
Assert-Equal 'real preflight worker found' ($null -ne $workerAst) $true
$fixture=Join-Path ([IO.Path]::GetTempPath()) ('hdmi-preflight-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory((Join-Path $fixture 'src'))
try {
    foreach ($name in @('VbCableSetup','Encoder','LocalPackage','ProjectConfig','VbCable','AudioEndpoints','AudioFormatAssessment','AudioConfiguration','TraySupport')) {
        [IO.File]::WriteAllText((Join-Path $fixture ('src\'+$name+'.ps1')),'')
    }
    [IO.File]::WriteAllText((Join-Path $fixture 'src\ProjectConfig.ps1'),'function Read-ProjectConfig { param($Root) [pscustomobject]@{runtime=@{logging=$true}} }')
    [IO.File]::WriteAllText((Join-Path $fixture 'src\TraySupport.ps1'),'function Get-EncoderLaunchPlan { param($Root,$Config) throw "TrayAc3Unsupported" }')
    $worker=[PowerShell]::Create()
    [void]$worker.AddScript($workerAst.ScriptBlock.Extent.Text.Trim().TrimStart('{').TrimEnd('}')).AddArgument($fixture)
    $script:preflight=$worker
    $script:pending=$worker.BeginInvoke()
    if (-not $script:pending.AsyncWaitHandle.WaitOne(15000)) { $worker.Dispose(); throw 'Fixture timeout.' }
    Complete-TrayPreflight
    Assert-Equal 'actual worker caught AC3 refusal warns once' $script:warningCount 4
    Assert-Equal 'actual worker caught AC3 refusal localized' $script:lastWarning $script:msg.TrayAc3Unsupported
} finally { Remove-Item -LiteralPath $fixture -Recurse -Force }
Invoke-FailedPreflightFixture 'Write-Error "caught error marker" -ErrorAction Continue; [pscustomobject]@{Plan=$null;Logging=$false;ErrorMessage="TrayAc3Unsupported"}'
Assert-Equal 'explicit failure with HadErrors warns once' $script:warningCount 5
Assert-Equal 'HadErrors does not mask explicit refusal' $script:lastWarning $script:msg.TrayAc3Unsupported
Invoke-FailedPreflightFixture ''
Assert-Equal 'empty result warns once' $script:warningCount 6
Assert-Equal 'empty result has useful detail' ($script:lastWarning -match 'count=0') $true
Invoke-FailedPreflightFixture '1;2'
Assert-Equal 'multiple results rejected' $script:warningCount 7
Assert-Equal 'multiple results have useful detail' ($script:lastWarning -match 'count=2') $true

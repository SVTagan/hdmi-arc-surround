# SPDX-License-Identifier: GPL-3.0-only
# Isolated Windows integration fixture. Actual update code runs in the installed
# directory in separate processes. Substitute only public HTTP, vendor/admin
# preconditions, interactive UI, and OS-level uninstall/shortcut boundaries.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
foreach ($name in @('LocalPackage','Encoder','VbCableSetup','ProjectConfig','TraySupport','UpdateManifest','UpdateDiscovery','UpdateGuard','UpdateTransaction','UpdateUi')) {
    . (Join-Path $root ('src\'+$name+'.ps1'))
}
function Assert-Equal($Name,$Actual,$Expected) {
    if ($Actual -cne $Expected) { throw "$Name failed: $Actual != $Expected" }
    Write-Host "PASS $Name"
}
function Assert-Rejected($Name,[scriptblock]$Body) {
    $rejected=$false
    try { & $Body | Out-Null } catch { $rejected=$true; Write-Host ('  refusal: '+$_.Exception.Message) }
    Assert-Equal $Name $rejected $true
}
function Get-Snapshot([string]$Dir) {
    @(Get-ChildItem -LiteralPath $Dir -Recurse -Force -File | ForEach-Object {
        $_.FullName.Substring($Dir.Length)+':'+(Get-FileHash -LiteralPath $_.FullName).Hash
    } | Sort-Object) -join '|'
}
function Get-Bytes([string]$Text) { return ,([Text.UTF8Encoding]::new($false).GetBytes($Text)) }
function New-Manifest($Map,[string]$Version,[string]$Commit) {
    $paths=[string[]]@($Map.Keys); [Array]::Sort($paths,[StringComparer]::Ordinal)
    $files=@(foreach ($p in $paths) {
        [pscustomobject]@{path=$p;size=$Map[$p].Length;sha256=(Get-UpdateSha256 $Map[$p])}
    })
    $m=[pscustomobject]@{schema=1;version=$Version;commit=$Commit;compatibility=[pscustomobject](Get-UpdateCompatibility);files=$files}
    Assert-UpdateManifest $m
    $m
}
function Copy-Map($Map) { $new=@{}; foreach ($p in $Map.Keys) { $new[$p]=$Map[$p] }; $new }
function Wait-FixtureFile([string]$Path) {
    $clock=[Diagnostics.Stopwatch]::StartNew()
    while (-not [IO.File]::Exists($Path)) {
        if ($clock.ElapsedMilliseconds -gt 30000) { throw "Fixture timeout: $Path" }
        Start-Sleep -Milliseconds 50
    }
}
function Start-FixtureProcess([string]$Script,[string]$Directory) {
    $info=New-Object Diagnostics.ProcessStartInfo
    $info.FileName=Join-Path $PSHOME 'powershell.exe'
    $info.Arguments=('-NoProfile -ExecutionPolicy Bypass -STA -File "{0}"' -f $Script)
    $info.WorkingDirectory=$Directory; $info.UseShellExecute=$false; $info.CreateNoWindow=$true
    $info.RedirectStandardError=$true; $info.RedirectStandardOutput=$true
    [Diagnostics.Process]::Start($info)
}
function Complete-FixtureProcess($Process,[int]$Timeout=60000) {
    try {
        $stderr=$Process.StandardError.ReadToEndAsync()
        $stdout=$Process.StandardOutput.ReadToEndAsync()
        if (-not $Process.WaitForExit($Timeout)) { $Process.Kill(); $Process.WaitForExit(); throw 'Fixture process timeout.' }
        if ($Process.ExitCode -ne 0) { throw ("Fixture exit "+$Process.ExitCode+": "+$stderr.Result+" "+$stdout.Result) }
    } finally { $Process.Dispose() }
}

# The fixture-only overrides are part of the hashed synthetic releases;
# no runtime switch or hook is introduced in production.
$httpFixture=@'

function Invoke-UpdateHttp {
    param([uri]$Uri,[int]$MaxBytes,[switch]$Asset,[switch]$Payload)
    $fixture=$env:HDMI_E2E_FEED
    $list=[IO.File]::ReadAllText((Join-Path $fixture 'releases.json'))
    $path=$Uri.AbsolutePath
    if ($Payload) {
        if ($Uri.Host -cne 'raw.githubusercontent.com') { throw 'Unexpected fixture payload host.' }
        $parts=$path.Split('/')
        $relative=($parts[4..($parts.Length-1)] -join '/')
        if (-not (Test-UpdatePath $relative)) { throw 'Unexpected fixture payload path.' }
        $file=Join-Path (Join-Path $fixture $parts[3]) $relative
        $bytes=[IO.File]::ReadAllBytes($file)
        [IO.File]::AppendAllText((Join-Path $fixture 'requests.txt'),$relative+[char]10)
        if ($env:HDMI_E2E_FAIL -ceq 'download') { throw 'Injected transport failure.' }
    } elseif ($Asset) {
        $tag=$path.Split('/')[-2]
        $bytes=[IO.File]::ReadAllBytes((Join-Path $fixture ($tag+'.json')))
    } elseif ($path -like '*/releases') {
        $bytes=[Text.Encoding]::UTF8.GetBytes($list)
    } elseif ($path -like '*/git/ref/tags/v*') {
        $tag=$path.Split('/')[-1]
        $m=ConvertFrom-Json ([IO.File]::ReadAllText((Join-Path $fixture ($tag+'.json'))))
        $bytes=[Text.Encoding]::UTF8.GetBytes((@{ref=('refs/tags/'+$tag);object=@{type='commit';sha=$m.commit}} | ConvertTo-Json -Depth 4 -Compress))
    } else { throw 'Unexpected fixture HTTP path.' }
    if ($bytes.Length -gt $MaxBytes) { throw 'Fixture response exceeds limit.' }
    [pscustomobject]@{Bytes=$bytes}
}
'@
$sender=@'
$ErrorActionPreference='Stop'
$root=$env:HDMI_E2E_ROOT
. (Join-Path $root 'src\UpdateGuard.ps1')
$lock=Enter-UpdateLock
if (-not $lock) { throw 'Fixture tray lock unavailable.' }
try {
    foreach ($name in @('LocalPackage','Encoder','VbCableSetup','ProjectConfig','UpdateManifest','UpdateDiscovery','UpdateTransaction','UpdateUi')) {
        . (Join-Path $root ('src\'+$name+'.ps1'))
    }
    Assert-NoPendingUpdate $root
    $plan=Get-UpdateCheck $root
    [IO.File]::WriteAllText((Join-Path $env:HDMI_E2E_FEED 'plan.json'),($plan | ConvertTo-Json -Depth 9 -Compress))
    if ($plan.State -ceq 'NoUpdate') { exit 0 }
    if ($plan.State -cne 'Ready') { throw 'Fixture plan not ready.' }
    if ($env:HDMI_E2E_FAIL -ceq 'download') {
        $failed=$false
        try { Get-PreparedUpdate $plan | Out-Null } catch { $failed=$_.Exception.Message -like '*Injected transport failure*' }
        if (-not $failed) { throw 'Expected download failure.' }
        exit 0
    }
    $prepared=Get-PreparedUpdate $plan
    Start-UpdateHandoff $root en $prepared
    # Receiver must not mutate until the parent really exits.
    if ([IO.File]::ReadAllText((Join-Path $root 'VERSION')).Trim() -cne $plan.CurrentVersion) { throw 'Mutation before tray exit.' }
} finally { Exit-UpdateLock $lock }
'@
$base=Join-Path ([IO.Path]::GetTempPath()) ('hdmi-e2e-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($base)
try {
    $feed=Join-Path $base 'feed'
    $install=Join-Path $base 'installed space'
    [void][IO.Directory]::CreateDirectory($feed)
    [void][IO.Directory]::CreateDirectory($install)
    $env:HDMI_E2E_FEED=$feed; $env:HDMI_E2E_ROOT=$install; $env:HDMI_E2E_FAIL=''
    $senderPath=Join-Path $base 'sender.ps1'
    [IO.File]::WriteAllText($senderPath,$sender)
    $map=@{}
    foreach ($p in (Get-UpdateManagedPaths)) { $map[$p]=[IO.File]::ReadAllBytes((Join-Path $root $p)) }
    # Keep real pinned compatibility metadata. Substitute archive authenticity
    # and admin probes only; the fixture archive contents are still compared
    # against extracted runtime files by the real removal-scope implementation.
    $map['src/VbCableSetup.ps1']=Get-Bytes (([Text.Encoding]::UTF8.GetString($map['src/VbCableSetup.ps1']))+[Environment]::NewLine+'function Test-VbCableAdministrator { $false }'+[Environment]::NewLine+'function Assert-VbCableArchive([string]$Path) { if (-not [IO.File]::Exists($Path)) { throw "Fixture driver missing." } }')
    $map['src/Encoder.ps1']=Get-Bytes (([Text.Encoding]::UTF8.GetString($map['src/Encoder.ps1']))+[Environment]::NewLine+'function Test-EncoderArchive([string]$Path) { (Get-Item -LiteralPath $Path -ErrorAction Stop).FullName }')
    $map['src/UpdateDiscovery.ps1']=Get-Bytes (([Text.Encoding]::UTF8.GetString($map['src/UpdateDiscovery.ps1']))+$httpFixture)
    # The actual receiver runs all transaction and restart code. Replace only
    # message-box rendering with a durable test signal, not the transaction.
    $apply=[Text.Encoding]::UTF8.GetString($map['tools/Apply-Update.ps1'])
    $line='    [void][Windows.Forms.MessageBox]::Show($Text,''HDMI ARC Surround'',[Windows.Forms.MessageBoxButtons]::OK,$Icon)'
    if (-not $apply.Contains($line)) { throw 'Apply UI boundary changed.' }
    $apply=$apply.Replace($line,'    [IO.File]::AppendAllText((Join-Path $env:HDMI_E2E_FEED ''result.txt''),(([int]$Icon).ToString()+'':''+$Text+[Environment]::NewLine))')
    $map['tools/Apply-Update.ps1']=Get-Bytes $apply
    # Safe stand-in for the tray executable, compiled by the actual launcher
    # builder and restarted by the actual Apply-Update.ps1 code.
    $launcher=@'
using System;
using System.IO;
internal static class FixtureLauncher {
    [STAThread] static void Main() {
        string dir=Environment.GetEnvironmentVariable("HDMI_E2E_FEED");
        string root=AppDomain.CurrentDomain.BaseDirectory;
        string text=File.ReadAllText(Path.Combine(root,"VERSION")).Trim()+"|BUILD";
        File.WriteAllText(Path.Combine(dir,"restart.tmp"),text);
        File.Move(Path.Combine(dir,"restart.tmp"),Path.Combine(dir,"restart.txt"));
    }
}
'@
    $map['src/TrayLauncher.cs']=Get-Bytes ($launcher.Replace('BUILD','first'))
    $map['VERSION']=Get-Bytes ('0.1.2'+[char]10)
    $v1=New-Manifest $map '0.1.2' ('a'*40)
    $map2=Copy-Map $map
    $map2['VERSION']=Get-Bytes ('0.1.4'+[char]10)
    $map2['src/TrayLauncher.cs']=Get-Bytes ($launcher.Replace('BUILD','second'))
    $map2['src/UpdateTransaction.ps1']=Get-Bytes (([Text.Encoding]::UTF8.GetString($map['src/UpdateTransaction.ps1']))+[Environment]::NewLine+'# self-update fixture 1')
    $map2['src/new-fixture.ps1']=Get-Bytes '# added in second release'
    $map2.Remove('assets/flag-en.svg')
    $v2=New-Manifest $map2 '0.1.4' ('b'*40)
    $map3=Copy-Map $map2
    $map3['VERSION']=Get-Bytes ('0.1.5'+[char]10)
    $map3['src/TrayLauncher.cs']=Get-Bytes ($launcher.Replace('BUILD','third'))
    $map3['src/UpdateTransaction.ps1']=Get-Bytes (([Text.Encoding]::UTF8.GetString($map2['src/UpdateTransaction.ps1']))+[Environment]::NewLine+'# self-update fixture 2')
    $map3.Remove('src/new-fixture.ps1')
    $map3['assets/flag-en.svg']=$map['assets/flag-en.svg']
    $v3=New-Manifest $map3 '0.1.5' ('c'*40)
    function Add-FeedRelease($Manifest,$Map) {
        $tag='v'+$Manifest.version
        $bytes=Get-Bytes (ConvertTo-UpdateManifestText $Manifest)
        [IO.File]::WriteAllBytes((Join-Path $feed ($tag+'.json')),$bytes)
        $dir=Join-Path $feed $Manifest.commit
        foreach ($p in $Map.Keys) {
            $dest=Join-Path $dir $p
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dest))
            [IO.File]::WriteAllBytes($dest,$Map[$p])
        }
        [pscustomobject]@{tag_name=$tag;draft=$false;prerelease=$true;immutable=$true;published_at='2026-12-10T00:00:00Z';assets=@([pscustomobject]@{name='update-manifest.json';size=$bytes.Length;digest=('sha256:'+(Get-UpdateSha256 $bytes));state='uploaded'})}
    }
    $r1=Add-FeedRelease $v1 $map
    $r2=Add-FeedRelease $v2 $map2
    $r3=Add-FeedRelease $v3 $map3
    function Set-Feed($Releases) {
        [IO.File]::WriteAllText((Join-Path $feed 'releases.json'),(ConvertTo-Json -InputObject @($Releases) -Depth 7 -Compress))
        foreach ($name in @('requests.txt','plan.json','result.txt','restart.txt','restart.tmp')) {
            $path=Join-Path $feed $name
            if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force }
        }
    }
    foreach ($p in $map.Keys) {
        $dest=Join-Path $install $p
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dest))
        [IO.File]::WriteAllBytes($dest,$map[$p])
    }
    [void][IO.Directory]::CreateDirectory((Join-Path $install 'vendor'))
    [IO.File]::WriteAllText((Join-Path $install 'vendor\VBCABLE_Driver_Pack46.zip'),'driver fixture')
    $archive=Join-Path $install ('vendor\'+(Get-EncoderPackageSpec).Name)
    Add-Type -AssemblyName System.IO.Compression,System.IO.Compression.FileSystem
    $zip=[IO.Compression.ZipFile]::Open($archive,[IO.Compression.ZipArchiveMode]::Create)
    try {
        $entry=$zip.CreateEntry('fixture.dll'); $s=$entry.Open()
        try { $s.WriteByte(42) } finally { $s.Dispose() }
    } finally { $zip.Dispose() }
    # Use the actual initializer with only the archive verification substituted.
    function Assert-LocalPackageArchives([string]$Root,[switch]$PublicPackage) {}
    function Test-EncoderArchive([string]$Path) { (Get-Item -LiteralPath $Path -ErrorAction Stop).FullName }
    Initialize-LocalInstallation $install ru
    Assert-UpdateInstalledOwnership $install $v1
    Write-Host 'PASS actual initializer ownership matches update baseline'
    $pair=[pscustomobject]@{Render=[pscustomobject]@{Id='{0.0.0.00000000}.{11111111-1111-1111-1111-111111111111}';Name='Cable input'};Capture=[pscustomobject]@{Id='{0.0.1.00000000}.{22222222-2222-2222-2222-222222222222}';Name='Cable output'}}
    $output=[pscustomobject]@{Id='{0.0.0.00000000}.{33333333-3333-3333-3333-333333333333}';Name='HDMI'}
    $config=New-ProjectConfig ru $pair $output $null
    $config.runtime.start_with_windows=$true; $config.runtime.start_encoder=$true; $config.runtime.logging=$true
    Write-ProjectConfig $install $config
    $runtime=Join-Path $install 'runtime\encoder'
    [void][IO.Directory]::CreateDirectory($runtime)
    [IO.File]::WriteAllBytes((Join-Path $runtime 'fixture.dll'),[byte[]]@(42))
    [IO.File]::WriteAllText((Join-Path $runtime 'hdmi-arc-surround.conf'),(New-EncoderConfigText $pair.Capture.Id $output.Id))
    [IO.File]::WriteAllText((Join-Path $install 'runtime\encoder.log'),'preserved log')
    Build-LocalTrayLauncher $install
    $shortcutPath=Join-Path $base 'fixture-startup.lnk'
    $shell=New-Object -ComObject WScript.Shell
    try {
        $shortcut=$shell.CreateShortcut($shortcutPath)
        $target=[string](Get-LocalLauncherPath $install)
        if (-not [IO.File]::Exists($target)) { throw 'Fixture launcher missing.' }
        $shortcut.TargetPath=$target
        $shortcut.WorkingDirectory=$install
        $shortcut.Save()
    } finally { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($shortcut); [void][Runtime.InteropServices.Marshal]::ReleaseComObject($shell) }
    $shortcutHash=(Get-FileHash -LiteralPath $shortcutPath).Hash
    $protected=Get-UpdateProtectedState $install
    $vendorSnapshot=Get-Snapshot (Join-Path $install 'vendor')
    $runtimeSnapshot=Get-Snapshot (Join-Path $install 'runtime')
    Assert-LocalRemovalScope $install
    Write-Host 'PASS fresh installation removal scope'
    function Assert-Preserved {
        Assert-Equal 'configuration and language byte identity' (Get-UpdateProtectedState $install) $protected
        Assert-Equal 'vendor byte identity' (Get-Snapshot (Join-Path $install 'vendor')) $vendorSnapshot
        Assert-Equal 'runtime and log byte identity' (Get-Snapshot (Join-Path $install 'runtime')) $runtimeSnapshot
        Assert-Equal 'startup shortcut byte identity' (Get-FileHash -LiteralPath $shortcutPath).Hash $shortcutHash
        $c=Read-ProjectConfig $install
        Assert-Equal 'startup preference retained' $c.runtime.start_with_windows $true
        Assert-Equal 'encoder startup preference retained' $c.runtime.start_encoder $true
        $shell=New-Object -ComObject WScript.Shell
        try {
            $s=$shell.CreateShortcut($shortcutPath)
            Assert-Equal 'startup shortcut still targets launcher' (Test-LocalStartupIdentity $s $install (Join-Path $PSHOME 'powershell.exe')) $true
        } finally { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($s); [void][Runtime.InteropServices.Marshal]::ReleaseComObject($shell) }
    }
    Set-Feed @($r1,$r2)
    $before=Get-Snapshot $install
    $env:HDMI_E2E_FAIL='download'
    Complete-FixtureProcess (Start-FixtureProcess $senderPath $base)
    Assert-Equal 'end-to-end transport failure changes nothing' (Get-Snapshot $install) $before
    Assert-Equal 'failed download no restart' (Test-Path -LiteralPath (Join-Path $feed 'restart.txt')) $false
    $env:HDMI_E2E_FAIL=''
    function Invoke-FixtureUpgrade($Old,$New,[string]$ExpectedRestart) {
        Complete-FixtureProcess (Start-FixtureProcess $senderPath $base)
        Wait-FixtureFile (Join-Path $feed 'restart.txt')
        $result=[IO.File]::ReadAllText((Join-Path $feed 'result.txt'))
        if ($result -notmatch '(?m)^64:' -or $result -match '(?m)^48:') { throw "Unexpected apply result: $result" }
        Assert-Equal 'updated launcher actually restarted' ([IO.File]::ReadAllText((Join-Path $feed 'restart.txt'))) $ExpectedRestart
        $plan=ConvertFrom-Json ([IO.File]::ReadAllText((Join-Path $feed 'plan.json')))
        Assert-Equal 'end-to-end selected target' $plan.TargetVersion $New.version
        $downloaded=[IO.File]::ReadAllLines((Join-Path $feed 'requests.txt'))
        $expected=@($plan.Files | Where-Object Action -cin @('Add','Replace') | ForEach-Object Path)
        Assert-Equal 'exact changed payload requests' (($downloaded | Sort-Object) -join '|') (($expected | Sort-Object) -join '|')
        Assert-UpdatedFiles $install $Old $New
        Write-Host 'PASS target files and ownership verified after process restart'
        Assert-NoPendingUpdate $install
        Assert-Preserved
        Assert-LocalRemovalScope $install
        Write-Host 'PASS updated installation removal scope'
    }
    Set-Feed @($r1,$r2)
    Invoke-FixtureUpgrade $v1 $v2 '0.1.4|second'
    Assert-Equal 'skipped version accepted' ([IO.File]::ReadAllText((Join-Path $install 'VERSION')).Trim()) '0.1.4'
    Assert-Equal 'obsolete asset removed' (Test-Path -LiteralPath (Join-Path $install 'assets\flag-en.svg')) $false
    # Fresh process loads the actual updated updater from the installed tree.
    Set-Feed @($r1,$r2,$r3)
    Invoke-FixtureUpgrade $v2 $v3 '0.1.5|third'
    Assert-Equal 'second self-update present' ([IO.File]::ReadAllText((Join-Path $install 'src\UpdateTransaction.ps1')).Contains('# self-update fixture 2')) $true
    Assert-Equal 'obsolete added file removed on next update' (Test-Path -LiteralPath (Join-Path $install 'src\new-fixture.ps1')) $false
    Assert-Equal 'removed asset restored by next release' (Test-Path -LiteralPath (Join-Path $install 'assets\flag-en.svg')) $true
    Set-Feed @($r1,$r2,$r3)
    $before=Get-Snapshot $install
    Complete-FixtureProcess (Start-FixtureProcess $senderPath $base)
    $p=ConvertFrom-Json ([IO.File]::ReadAllText((Join-Path $feed 'plan.json')))
    Assert-Equal 'up-to-date check after sequential updates' $p.State NoUpdate
    Assert-Equal 'up-to-date check downloads no payload' (Test-Path -LiteralPath (Join-Path $feed 'requests.txt')) $false
    Assert-Equal 'up-to-date check no changes' (Get-Snapshot $install) $before
    $foreign=Join-Path $install 'foreign.txt'
    [IO.File]::WriteAllText($foreign,'foreign')
    Assert-Rejected 'removal scope refuses foreign file after updates' { Assert-LocalRemovalScope $install }
    Remove-Item -LiteralPath $foreign
    Assert-LocalRemovalScope $install
    # Exercise the actual uninstall script's consent and ownership checks;
    # substitute only interactive answers, real Startup folder, and recycle bin.
    $uninstall=Join-Path $install 'tools\Uninstall-Local.ps1'
    $source=[IO.File]::ReadAllText($uninstall)
    $source=$source.Replace('    if ((Read-Host $msg.RemoveConsent) -ne ''y'') { exit 3 }','    # fixture consent: yes')
    $source=$source.Replace('    if ((Read-Host $msg.RemoveCableChoice) -eq ''y'') {','    if ($false) {')
    $source=$source.Replace('    Set-LocalStartup $root $false','    Remove-Item -LiteralPath $env:HDMI_E2E_SHORTCUT -ErrorAction Stop')
    $start=$source.IndexOf('    [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory(')
    $end=$source.IndexOf('    if (Test-Path -LiteralPath $root)', $start)
    if ($start -lt 0 -or $end -lt 0) { throw 'Uninstall delete boundary changed.' }
    $source=$source.Substring(0,$start)+'    [IO.Directory]::Delete($root,$true)'+[Environment]::NewLine+$source.Substring($end)
    $source=$source.Replace('    [void](Read-Host $msg.RemoveClose)','    # fixture close')
    [IO.File]::WriteAllText($uninstall,$source)
    $env:HDMI_E2E_SHORTCUT=$shortcutPath
    Complete-FixtureProcess (Start-FixtureProcess $uninstall $base)
    Assert-Equal 'uninstall removes updated fixture directory' (Test-Path -LiteralPath $install) $false
    Assert-Equal 'uninstall removes fixture shortcut' (Test-Path -LiteralPath $shortcutPath) $false
    Assert-Equal 'uninstall leaves outside feed untouched' (Test-Path -LiteralPath $feed) $true
} finally {
    foreach ($name in @('HDMI_E2E_FEED','HDMI_E2E_ROOT','HDMI_E2E_FAIL','HDMI_E2E_SHORTCUT')) {
        Remove-Item "Env:$name" -ErrorAction SilentlyContinue
    }
    Remove-Item -LiteralPath $base -Recurse -Force
}

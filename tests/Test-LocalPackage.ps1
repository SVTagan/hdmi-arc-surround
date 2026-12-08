# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\src\LocalPackage.ps1')
function Assert-Equal($Name,$Actual,$Expected) {
    if ($Actual -ne $Expected) { throw "$Name failed: $Actual != $Expected" }
    Write-Host "PASS $Name"
}
Assert-Equal 'no pending boot' (Get-LocalResumeState '' '200') Continue
Assert-Equal 'same boot blocked' (Get-LocalResumeState '200' '200') RestartRequired
Assert-Equal 'new boot resumes' (Get-LocalResumeState '200' '300') Continue
Assert-Equal 'older boot unknown' (Get-LocalResumeState '200' '100') Unknown
Assert-Equal 'invalid marker unknown' (Get-LocalResumeState 'x' '300') Unknown
Assert-Equal 'driver success' (Get-LocalPhaseState 0 -DriverPhase) Continue
Assert-Equal 'driver reboot boundary' (Get-LocalPhaseState 4 -DriverPhase) RestartRequired
Assert-Equal 'driver failure stops' (Get-LocalPhaseState 2 -DriverPhase) Stop
Assert-Equal 'audio refusal stops' (Get-LocalPhaseState 3) Stop
Assert-Equal 'non-driver 4 stops' (Get-LocalPhaseState 4) Stop
Assert-Equal 'runtime not copied' ('runtime' -notin (Get-LocalPackageFiles)) $true
Assert-Equal 'vendor included' ('vendor' -in (Get-LocalPackageFiles)) $true
foreach ($name in @('Install-Local.ps1','Configure-Local.ps1','Build-LocalPackage.ps1','Test-Encoder.ps1','Start-Local.ps1','Uninstall-Local.ps1','Remove-VbCable.ps1')) {
    $tokens=$null;$errors=$null
    [void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot "..\tools\$name"),[ref]$tokens,[ref]$errors)
    Assert-Equal "$name syntax" @($errors).Count 0
}


Assert-Equal 'overflow marker unknown' (Get-LocalResumeState '9999999999999999999' '300') Unknown

# Exercise real filesystem operations with a tiny synthetic archive.
# Only archive identity checks are mocked; no binaries are executed.
. (Join-Path $PSScriptRoot '..\src\Encoder.ps1')
function Assert-VbCableArchive([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw 'Missing test archive.' }
}
function Test-EncoderArchive([string]$Path) {
    (Get-Item -LiteralPath $Path -ErrorAction Stop).FullName
}
$base=Join-Path ([IO.Path]::GetTempPath()) ('hdmi-test-'+[Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($base)
try {
    $source=Join-Path $base 'source'
    $parent=Join-Path $base ('target space '+[char]0x0416)
    $fixture=Join-Path $base 'fixture'
    foreach ($folder in @($source,$parent,$fixture)) { [void][IO.Directory]::CreateDirectory($folder) }
    foreach ($name in (Get-LocalPackageFiles)) {
        if ($name -in @('src','locales','tools','vendor','docs','assets')) { [void][IO.Directory]::CreateDirectory((Join-Path $source $name)) }
        else { [IO.File]::WriteAllText((Join-Path $source $name),'fixture') }
    }
    foreach ($folder in @('src','locales','tools','docs','assets')) {
        foreach ($name in (Get-LocalPackageChildFiles $folder)) {
            [IO.File]::WriteAllText((Join-Path $source "$folder\$name"),'fixture')
        }
    }
    [IO.File]::WriteAllText((Join-Path $source 'src\private-notes.ps1'),'private')
    [IO.File]::WriteAllText((Join-Path $source 'tools\Test-CaptureFormat.ps1'),'developer-only')
    [IO.File]::WriteAllText((Join-Path $source 'tools\Build-LocalPackage.ps1'),'developer-only')
    [IO.File]::WriteAllText((Join-Path $source 'vendor\VBCABLE_Driver_Pack46.zip'),'fixture')
    foreach ($name in @('engine.exe','LICENSE','NOTICE.md','virtual-ac3-encoder.conf','avcodec-62.dll','avformat-62.dll','avutil-60.dll','swresample-6.dll','avfilter-11.dll','swscale-9.dll','avdevice-62.dll')) {
        [IO.File]::WriteAllText((Join-Path $fixture $name),$name)
    }
    $archive=Join-Path $source ('vendor\'+(Get-EncoderPackageSpec).Name)
    Compress-Archive -Path (Join-Path $fixture '*') -DestinationPath $archive
    # Exercise public packaging with the full upstream archive present in source.
    # Foreign binary names in vendor and runtime must not enter the ZIP.
    [IO.File]::WriteAllText((Join-Path $source 'vendor\unexpected.dll'),'foreign')
    $public=Join-Path $parent 'HDMI-ARC-Surround'
    [void][IO.Directory]::CreateDirectory($public)
    Copy-LocalPackageFiles $source $public -PublicPackage
    Assert-Equal 'public VB-CABLE included' (Test-Path -LiteralPath (Join-Path $public 'vendor\VBCABLE_Driver_Pack46.zip')) $true
    Assert-Equal 'public changelog included' (Test-Path -LiteralPath (Join-Path $public 'CHANGELOG.md')) $true
    Assert-Equal 'public version included' (Test-Path -LiteralPath (Join-Path $public 'VERSION')) $true
    Assert-Equal 'public encoder excluded despite source archive' (Test-Path -LiteralPath (Join-Path $public ('vendor\'+(Get-EncoderPackageSpec).Name))) $false
    Assert-Equal 'public foreign DLL excluded' (Test-Path -LiteralPath (Join-Path $public 'vendor\unexpected.dll')) $false
    $publicZip=Join-Path $base 'public.zip'
    Compress-Archive -LiteralPath $public -DestinationPath $publicZip
    Assert-PublicPackageZip $publicZip
    Write-Host 'PASS public ZIP exact whitelist'
    $refused=$false
    try { Initialize-LocalInstallation $public ru } catch { $refused=$true }
    Assert-Equal 'public install without encoder blocked' $refused $true
    Assert-Equal 'missing encoder leaves no marker' (Test-Path -LiteralPath (Join-Path $public '.hdmi-arc-install')) $false
    $publicEncoder=Join-Path $public ('vendor\'+(Get-EncoderPackageSpec).Name)
    Copy-Item -LiteralPath $archive -Destination $publicEncoder
    $unsafeZip=Join-Path $base 'unsafe.zip'
    Compress-Archive -LiteralPath $public -DestinationPath $unsafeZip
    $refused=$false
    try { Assert-PublicPackageZip $unsafeZip } catch { $refused=$true }
    Assert-Equal 'ZIP containing encoder rejected' $refused $true
    Initialize-LocalInstallation $public en
    Assert-Equal 'public install after user adds encoder' (Test-Path -LiteralPath (Join-Path $public '.hdmi-arc-install')) $true
    Assert-LocalRemovalScope $public
    Write-Host 'PASS user-supplied encoder admitted to removal scope'
    $withoutEncoder=Join-Path $parent 'public without upstream'
    [void][IO.Directory]::CreateDirectory($withoutEncoder)
    $savedArchive=$archive+'.saved'
    Move-Item -LiteralPath $archive -Destination $savedArchive
    try {
        Copy-LocalPackageFiles $source $withoutEncoder -PublicPackage
        Assert-Equal 'public build needs no encoder source' (Test-Path -LiteralPath (Join-Path $withoutEncoder 'vendor\VBCABLE_Driver_Pack46.zip')) $true
        $refused=$false
        try { Assert-LocalPackageArchives $source } catch { $refused=$true }
        Assert-Equal 'full local build still requires encoder' $refused $true
    } finally { Move-Item -LiteralPath $savedArchive -Destination $archive }
    $installed=Join-Path $parent 'Portable arbitrary name'
    [void][IO.Directory]::CreateDirectory($installed)
    Copy-LocalPackageFiles $source $installed
    Assert-Equal 'Russian guide included' (Test-Path -LiteralPath (Join-Path $installed 'docs\USER-GUIDE.ru.md')) $true
    Assert-Equal 'English guide included' (Test-Path -LiteralPath (Join-Path $installed 'docs\USER-GUIDE.en.md')) $true
    Assert-Equal 'documentation icon included' (Test-Path -LiteralPath (Join-Path $installed 'assets\waveform.svg')) $true
    Assert-Equal 'tray-menu.ru.svg included' (Test-Path -LiteralPath (Join-Path $installed 'assets\tray-menu.ru.svg')) $true
    Assert-Equal 'encoder-states.ru.svg included' (Test-Path -LiteralPath (Join-Path $installed 'assets\encoder-states.ru.svg')) $true
    Assert-Equal 'signal-path.ru.svg included' (Test-Path -LiteralPath (Join-Path $installed 'assets\signal-path.ru.svg')) $true
    Assert-Equal 'tray-menu.en.svg included' (Test-Path -LiteralPath (Join-Path $installed 'assets\tray-menu.en.svg')) $true
    Assert-Equal 'encoder-states.en.svg included' (Test-Path -LiteralPath (Join-Path $installed 'assets\encoder-states.en.svg')) $true
    Assert-Equal 'signal-path.en.svg included' (Test-Path -LiteralPath (Join-Path $installed 'assets\signal-path.en.svg')) $true
    Assert-Equal 'developer experiment excluded' (Test-Path -LiteralPath (Join-Path $installed 'tools\Test-CaptureFormat.ps1')) $false
    Assert-Equal 'builder excluded from end user package' (Test-Path -LiteralPath (Join-Path $installed 'tools\Build-LocalPackage.ps1')) $false
    Assert-Equal 'unrecognized source script excluded' (Test-Path -LiteralPath (Join-Path $installed 'src\private-notes.ps1')) $false
    $foreign=Join-Path $installed 'src\personal.ps1'
    [IO.File]::WriteAllText($foreign,'private')
    $refused=$false
    try { Initialize-LocalInstallation $installed ru } catch { $refused=$true }
    Assert-Equal 'foreign script blocks initialization' $refused $true
    Assert-Equal 'foreign script preserved' ([IO.File]::ReadAllText($foreign)) private
    Remove-Item -LiteralPath $foreign
    $refused=$false
    try { Assert-DedicatedInstallationDirectory ([IO.Path]::GetPathRoot($installed)) } catch { $refused=$true }
    Assert-Equal 'drive root rejected as installation' $refused $true
    Initialize-LocalInstallation $installed ru
    Assert-Equal 'installed path with spaces and Unicode' $installed (Join-Path $parent 'Portable arbitrary name')
    Assert-Equal 'marker installed' ([IO.File]::ReadAllText((Join-Path $installed '.hdmi-arc-install'))) 'HDMI-ARC-SURROUND-LOCAL-1'
    Assert-Equal 'chosen language persisted' (Get-LocalLanguage $installed auto) ru
    Assert-Equal 'script copied' (Test-Path -LiteralPath (Join-Path $installed 'src\AudioConfiguration.ps1')) $true
    $refused=$false
    try { Initialize-LocalInstallation $installed en } catch { $refused=$true }
    Assert-Equal 'existing installation refused' $refused $true
    $runtime=Join-Path $installed 'runtime'
    $first=New-EncoderInstalledDirectory $archive $runtime 'config1'
    Assert-Equal 'complete upstream file retained' (Test-Path -LiteralPath (Join-Path $first.Directory 'avdevice-62.dll')) $true
    Assert-LocalRemovalScope $installed
    Write-Host 'PASS known files accepted for removal'
    Assert-Equal 'first config' ([IO.File]::ReadAllText($first.Config)) 'config1'
    $second=New-EncoderInstalledDirectory $archive $runtime 'config2'
    Assert-Equal 'same persistent encoder directory' $second.Directory $first.Directory
    Assert-Equal 'reconfigure updates only config' ([IO.File]::ReadAllText($second.Config)) 'config2'
    $valid=New-EncoderConfigText '{0.0.1.00000000}.{14c71bdc-1e2e-4504-adcd-41b2ea65a835}' '{0.0.0.00000000}.{32a9687e-b47b-4c17-96fd-d5ac5cb9ff9a}'
    [IO.File]::WriteAllText($second.Config,$valid,[Text.Encoding]::ASCII)
    Assert-Equal 'saved config parsed' (Read-InstalledEncoderConfig $second.Config).CaptureId '{0.0.1.00000000}.{14c71bdc-1e2e-4504-adcd-41b2ea65a835}'
    [IO.File]::AppendAllText($second.Config,'upmix=on')
    $refused=$false
    try { [void](Read-InstalledEncoderConfig $second.Config) } catch { $refused=$true }
    Assert-Equal 'modified config rejected' $refused $true
    [IO.File]::WriteAllText($second.Config,'config2')
    [IO.File]::WriteAllText((Join-Path $installed 'personal.txt'),'fixture')
    $refused=$false
    try { Assert-LocalRemovalScope $installed } catch { $refused=$true }
    Assert-Equal 'unrecognized project file blocks removal' $refused $true
    Remove-Item -LiteralPath (Join-Path $installed 'personal.txt')
    $external=Join-Path $base 'outside'
    [void][IO.Directory]::CreateDirectory($external)
    [IO.File]::WriteAllText((Join-Path $external 'keep.txt'),'keep')
    $junction=Join-Path $installed 'src\outside-link'
    [void](New-Item -ItemType Junction -Path $junction -Target $external -ErrorAction Stop)
    try {
        $refused=$false
        try { Assert-LocalRemovalScope $installed } catch { $refused=$true }
        Assert-Equal 'junction blocks removal' $refused $true
        Assert-Equal 'external data unchanged' ([IO.File]::ReadAllText((Join-Path $external 'keep.txt'))) keep
    } finally { [IO.Directory]::Delete($junction) }
    [IO.File]::WriteAllText((Join-Path $second.Directory 'unexpected.dll'),'fixture')
    $refused=$false
    try { [void](New-EncoderInstalledDirectory $archive $runtime 'config3') } catch { $refused=$true }
    Assert-Equal 'unexpected runtime file blocks reuse' $refused $true
    Assert-Equal 'existing config unchanged after refusal' ([IO.File]::ReadAllText($second.Config)) 'config2'
}
finally {
    Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction Stop
}


$hashes=Get-EncoderBinaryHashes
Assert-Equal 'all 11 original binary hashes' $hashes.Count 11
Assert-Equal 'all hashes are SHA256' @($hashes.Values | Where-Object { $_ -notmatch '^[0-9a-f]{64}$' }).Count 0
$dir=Join-Path ([IO.Path]::GetTempPath()) ('hdmi-launch-'+[Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($dir)
try {
    [IO.File]::WriteAllText((Join-Path $dir 'engine.exe'),'fixture')
    function Get-EncoderBinaryHashes { @{ 'engine.exe'=(Get-FileHash -LiteralPath (Join-Path $dir 'engine.exe')).Hash } }
    $expected=Get-EncoderBinaryHashes
    function Get-EncoderBinaryHashes { $expected }
    Assert-EncoderLaunchFiles $dir
    Write-Host 'PASS launch hash verified'
    [IO.File]::WriteAllText((Join-Path $dir 'foreign.dll'),'fixture')
    $refused=$false
    try { Assert-EncoderLaunchFiles $dir } catch { $refused=$true }
    Assert-Equal 'unexpected DLL blocks launch' $refused $true
    Remove-Item -LiteralPath (Join-Path $dir 'foreign.dll')
    [IO.File]::WriteAllText((Join-Path $dir 'engine.exe'),'changed')
    $refused=$false
    try { Assert-EncoderLaunchFiles $dir } catch { $refused=$true }
    Assert-Equal 'changed binary blocks launch' $refused $true
}
finally { Remove-Item -LiteralPath $dir -Recurse -Force }


# Verify every declared source and tool actually exists in the checkout.
$checkout=Split-Path -Parent $PSScriptRoot
Assert-Equal 'version format' ([IO.File]::ReadAllText((Join-Path $checkout 'VERSION')).Trim() -match '^0\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)
foreach ($folder in @('src','locales','tools','docs','assets')) {
    foreach ($name in (Get-LocalPackageChildFiles $folder)) {
        # Test fixture above overrides Test-Path only in the setup test process,
        # not in this script.
        Assert-Equal "distribution $folder/$name exists" ([IO.File]::Exists((Join-Path $checkout "$folder\$name"))) $true
    }
}


# Verify local Markdown links and image sources, including section anchors.
foreach ($doc in @('README.md','README.en.md','docs\USER-GUIDE.ru.md','docs\USER-GUIDE.en.md')) {
    $file=Join-Path $checkout $doc
    $body=[IO.File]::ReadAllText($file)
    $links=@([regex]::Matches($body,'\]\(([^)\s]+)\)|\bsrc="([^"]+)"'))
    foreach ($match in $links) {
        $url=if ($match.Groups[1].Success) {$match.Groups[1].Value} else {$match.Groups[2].Value}
        if ($url -match '^[a-zA-Z][a-zA-Z0-9+.-]*:') { continue }
        $parts=$url.Split('#',2)
        $target=if ($parts[0]) {Join-Path (Split-Path -Parent $file) $parts[0]} else {$file}
        Assert-Equal "$doc local link $url" ([IO.File]::Exists($target)) $true
        if ($parts.Length -eq 2 -and $parts[1]) {
            $headings=@([regex]::Matches([IO.File]::ReadAllText($target),'(?m)^#{1,6}[ \t]+([^\r\n]+)') | ForEach-Object {
                ($_.Groups[1].Value.Trim().ToLowerInvariant() -replace '[^\p{L}\p{N}\s_-]','') -replace '\s','-'
            })
            Assert-Equal "$doc anchor $url" ($parts[1] -in $headings) $true
        }
    }
}

# Validate the actual SVG XML, not the package fixture text.
foreach ($name in @('tray-menu.ru.svg','encoder-states.ru.svg','signal-path.ru.svg','tray-menu.en.svg','encoder-states.en.svg','signal-path.en.svg')) {
    [xml]$image=[IO.File]::ReadAllText((Join-Path $checkout ('assets\'+$name)))
    Assert-Equal "$name SVG root" $image.DocumentElement.LocalName svg
    Assert-Equal "$name SVG namespace" $image.DocumentElement.NamespaceURI 'http://www.w3.org/2000/svg'
}
) $true
foreach ($folder in @('src','locales','tools','docs','assets')) {
    foreach ($name in (Get-LocalPackageChildFiles $folder)) {
        # Test fixture above overrides Test-Path only in the setup test process,
        # not in this script.
        Assert-Equal "distribution $folder/$name exists" ([IO.File]::Exists((Join-Path $checkout "$folder\$name"))) $true
    }
}


# Verify local Markdown links and image sources, including section anchors.
foreach ($doc in @('README.md','README.en.md','docs\USER-GUIDE.ru.md','docs\USER-GUIDE.en.md')) {
    $file=Join-Path $checkout $doc
    $body=[IO.File]::ReadAllText($file)
    $links=@([regex]::Matches($body,'\]\(([^)\s]+)\)|\bsrc="([^"]+)"'))
    foreach ($match in $links) {
        $url=if ($match.Groups[1].Success) {$match.Groups[1].Value} else {$match.Groups[2].Value}
        if ($url -match '^[a-zA-Z][a-zA-Z0-9+.-]*:') { continue }
        $parts=$url.Split('#',2)
        $target=if ($parts[0]) {Join-Path (Split-Path -Parent $file) $parts[0]} else {$file}
        Assert-Equal "$doc local link $url" ([IO.File]::Exists($target)) $true
        if ($parts.Length -eq 2 -and $parts[1]) {
            $headings=@([regex]::Matches([IO.File]::ReadAllText($target),'(?m)^#{1,6}[ \t]+([^\r\n]+)') | ForEach-Object {
                ($_.Groups[1].Value.Trim().ToLowerInvariant() -replace '[^\p{L}\p{N}\s_-]','') -replace '\s','-'
            })
            Assert-Equal "$doc anchor $url" ($parts[1] -in $headings) $true
        }
    }
}

# Validate the actual SVG XML, not the package fixture text.
foreach ($name in @('tray-menu.ru.svg','encoder-states.ru.svg','signal-path.ru.svg','tray-menu.en.svg','encoder-states.en.svg','signal-path.en.svg')) {
    [xml]$image=[IO.File]::ReadAllText((Join-Path $checkout ('assets\'+$name)))
    Assert-Equal "$name SVG root" $image.DocumentElement.LocalName svg
    Assert-Equal "$name SVG namespace" $image.DocumentElement.NamespaceURI 'http://www.w3.org/2000/svg'
}

# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
# Local and public package preparation. Does not publish or download third-party files.

function Get-LocalPackageFiles {
    @('Install.bat','Configure.bat','Start.bat','Uninstall.bat','Recover-Update.bat','LICENSE','NOTICE','README.md','README.en.md','THIRD_PARTY_NOTICES.md','CHANGELOG.md','VERSION',
      'src','locales','tools','vendor','docs','assets')
}

# Explicit distribution contents; developer-only format-write experiments
# and the package builder itself remain in the source repository.
function Get-LocalPackageChildFiles {
    param([ValidateSet('src','locales','tools','vendor','docs','assets')][string]$Directory,[switch]$PublicPackage)
    switch ($Directory) {
        'src' { @('AudioConfiguration.ps1','AudioEndpoints.ps1','AudioFormatAssessment.ps1',
            'CaptureFormatPolicy.cs','CoreAudio.cs','Encoder.ps1','EndpointSelection.ps1',
            'LocalPackage.ps1','OwnedEncoder.cs','ProjectConfig.ps1','TrayIcons.cs',
            'TrayLauncher.cs','TrayMenu.cs','TraySupport.ps1','UpdateManifest.ps1','UpdateDiscovery.ps1','UpdateGuard.ps1','UpdateTransaction.ps1','UpdateUi.ps1','VbCable.ps1',
            'VbCablePackage.ps1','VbCableSetup.ps1') }
        'locales' { @('ru.json','en.json') }
        'tools' { @('Configure-Local.ps1','Configure-VbCableAudio.ps1','Install-Local.ps1',
            'Install-VbCable.ps1','Remove-VbCable.ps1','Start-Local.ps1','Test-Encoder.ps1',
            'Uninstall-Local.ps1','Recover-Update.ps1','Update-Local.ps1','Apply-Update.ps1','Inspect-AudioEndpoints.ps1','Inspect-VbCable.ps1',
            'Inspect-VbCablePackage.ps1','Select-AudioEndpoints.ps1') }
        'vendor' {
            'VBCABLE_Driver_Pack46.zip'
            if (-not $PublicPackage) { (Get-EncoderPackageSpec).Name }
        }
        'docs' { @('USER-GUIDE.ru.md','USER-GUIDE.en.md') }
        'assets' { @('waveform.svg','flag-ru.svg','flag-en.svg',
            'tray-menu.ru.svg','encoder-states.ru.svg','signal-path.ru.svg','tray-menu.en.svg','encoder-states.en.svg','signal-path.en.svg') }
    }
}

function Assert-LocalPackageArchives {
    param([string]$Root,[switch]$PublicPackage)
    Assert-VbCableArchive (Join-Path $Root 'vendor\VBCABLE_Driver_Pack46.zip')
    if (-not $PublicPackage) { [void](Test-EncoderArchive (Join-Path $Root ('vendor\'+(Get-EncoderPackageSpec).Name))) }
}

function Assert-PlainLocalDirectory {
    param([string]$Path)
    $item=Get-Item -LiteralPath $Path -ErrorAction Stop
    if (-not $item.PSIsContainer -or $item.FullName -notmatch '^[A-Za-z]:\\') {
        throw 'An existing local drive directory is required.'
    }
    $drive=New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($item.FullName))
    if ($drive.DriveType -ne [IO.DriveType]::Fixed) { throw 'A local fixed drive is required.' }
    $parent=$item
    while ($parent) {
        if ($parent.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Reparse-point directories are not supported.' }
        $parent=$parent.Parent
    }
    $item.FullName
}

# Windows and all bundled third-party components must agree on the path.
# Restrict installation, not general package-build or removal operations.
function Assert-SupportedInstallationPath {
    param([string]$Root,[string]$Message='Choose an installation path containing only ASCII characters (spaces are allowed).')
    $path=Assert-DedicatedInstallationDirectory $Root
    if ($path -match '[^\x20-\x7e]') { throw $Message }
    $path
}

function Assert-DedicatedInstallationDirectory {
    param([string]$Root)
    $path=Assert-PlainLocalDirectory $Root
    if ($path.TrimEnd('\') -ieq [IO.Path]::GetPathRoot($path).TrimEnd('\')) {
        throw 'The installation must be in a dedicated subdirectory, not the drive root.'
    }
    $path
}

function Copy-LocalPackageFiles {
    param([string]$Source,[string]$Destination,[switch]$PublicPackage)
    # Destination is a fresh staging directory; never merge with an existing installation.
    foreach ($name in (Get-LocalPackageFiles)) {
        $path=Join-Path $Source $name
        $item=Get-Item -LiteralPath $path -Force -ErrorAction Stop
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Unexpected reparse point: $name" }
        if ($name -in @('src','locales','tools','vendor','docs','assets')) {
            if (-not $item.PSIsContainer) { throw "Expected package directory: $name" }
            $target=Join-Path $Destination $name
            [void][IO.Directory]::CreateDirectory($target)
            foreach ($child in (Get-LocalPackageChildFiles $name -PublicPackage:$PublicPackage)) {
                $file=Get-Item -LiteralPath (Join-Path $path $child) -Force -ErrorAction Stop
                if ($file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                    throw "Invalid package file: $name\$child"
                }
                Copy-Item -LiteralPath $file.FullName -Destination $target -ErrorAction Stop
            }
        }
        else {
            if ($item.PSIsContainer) { throw "Expected package file: $name" }
            Copy-Item -LiteralPath $path -Destination $Destination -ErrorAction Stop
        }
    }
    Assert-LocalPackageArchives $Destination -PublicPackage:$PublicPackage
}

# Validate the actual ZIP before moving a public package to its output path.
# Only explicitly allowed files and their parent directories may be present.
function Assert-PublicPackageZip {
    param([string]$Path)
    $prefix='HDMI-ARC-Surround/'
    $files=@()
    $directories=@($prefix)
    foreach ($name in (Get-LocalPackageFiles)) {
        if ($name -in @('src','locales','tools','vendor','docs','assets')) {
            $directories+=($prefix+$name+'/')
            foreach ($child in (Get-LocalPackageChildFiles $name -PublicPackage)) {
                $files+=($prefix+$name+'/'+$child)
            }
        } else { $files+=($prefix+$name) }
    }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip=[IO.Compression.ZipFile]::OpenRead($Path)
    try {
        $seen=@{}
        foreach ($entry in $zip.Entries) {
            $name=$entry.FullName.Replace('\','/')
            if ($seen.ContainsKey($name)) { throw "Duplicate public ZIP entry: $name" }
            $seen[$name]=$true
            if ($name.EndsWith('/')) {
                if ($name -cnotin $directories -or $entry.Length -ne 0) { throw "Unexpected public ZIP directory: $name" }
            } elseif ($name -cnotin $files) { throw "Unexpected public ZIP file: $name" }
        }
        foreach ($name in $files) {
            if (-not $seen.ContainsKey($name)) { throw "Missing public ZIP file: $name" }
        }
    } finally { $zip.Dispose() }
}

# Record only files explicitly admitted into the distributable package.
# The unpacked folder itself is the installation directory.
function Initialize-LocalInstallation {
    param([string]$Root,[ValidateSet('ru','en')][string]$Language)
    $Root=Assert-SupportedInstallationPath $Root
    $all=@(Get-PlainDirectoryItems $Root)
    Assert-LocalPackageArchives $Root
    $marker=Join-Path $Root '.hdmi-arc-install'
    if (Test-Path -LiteralPath $marker) { throw 'Already configured; use Configure.bat.' }
    $owned=@()
    foreach ($name in (Get-LocalPackageFiles)) {
        $path=Join-Path $Root $name
        $item=Get-Item -LiteralPath $path -Force -ErrorAction Stop
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Unexpected reparse point.' }
        $owned+=$name
        if ($name -in @('src','locales','tools','vendor','docs','assets')) {
            if (-not $item.PSIsContainer) { throw "Expected package directory: $name" }
            foreach ($child in (Get-LocalPackageChildFiles $name)) {
                $file=Get-Item -LiteralPath (Join-Path $path $child) -Force -ErrorAction Stop
                if ($file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                    throw "Invalid package file: $name\$child"
                }
                $owned+=($name+'\'+$child)
            }
        } elseif ($item.PSIsContainer) { throw "Expected package file: $name" }
    }
    # Refuse foreign files rather than treating an arbitrary directory as ours.
    foreach ($item in $all) {
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint -or
            $item.FullName.Substring($Root.Length+1) -notin $owned) {
            throw 'Extract the distribution ZIP into its own empty directory.'
        }
    }
    [IO.File]::WriteAllLines((Join-Path $Root '.installed-files'),[string[]]($owned+@('.hdmi-arc-install','.language')),[Text.Encoding]::UTF8)
    [IO.File]::WriteAllText((Join-Path $Root '.language'),$Language,[Text.Encoding]::ASCII)
    [IO.File]::WriteAllText($marker,'HDMI-ARC-SURROUND-LOCAL-1',[Text.Encoding]::ASCII)
}

function Get-LocalLanguage {
    param([string]$Root,[string]$Language='auto',[switch]$Choose)
    if ($Language -in @('ru','en')) { return $Language }
    if (-not $Choose -and (Test-Path -LiteralPath (Join-Path $Root 'config.json') -PathType Leaf)) {
        try {
            $config=Get-Content -LiteralPath (Join-Path $Root 'config.json') -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
            if ($config.language -in @('ru','en')) { return [string]$config.language }
        } catch {}
    }
    $file=Join-Path $Root '.language'
    if (-not $Choose -and (Test-Path -LiteralPath $file -PathType Leaf)) {
        $saved=[IO.File]::ReadAllText($file)
        if ($saved -in @('ru','en')) { return $saved }
    }
    $geo=$null
    try { $geo=(Get-WinHomeLocation -ErrorAction Stop).GeoId } catch {}
    $default=Get-VbCableSetupLanguage -Language auto -GeoId $geo
    if (-not $Choose) { return $default }
    $number=if ($default -eq 'ru') {'1'} else {'2'}
    while ($true) {
        Write-Host ('1. '+(-join [char[]]@(1056,1091,1089,1089,1082,1080,1081)))
        Write-Host '2. English'
        $choice=Read-Host ("Language / "+(-join [char[]]@(1071,1079,1099,1082))+" [$number]")
        switch ($choice) {
            '1' { return 'ru' }
            '2' { return 'en' }
            '' { return $default }
        }
    }
}

function Get-LocalBootId {
    $os=Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
    if (-not $os.LastBootUpTime) { throw 'Unable to determine Windows boot time.' }
    ([datetime]$os.LastBootUpTime).ToUniversalTime().Ticks.ToString([Globalization.CultureInfo]::InvariantCulture)
}

function Get-LocalResumeState {
    param([string]$PendingBoot,[string]$CurrentBoot)
    if (-not $PendingBoot) { return 'Continue' }
    if ($PendingBoot -notmatch '^[0-9]{1,19}$' -or $CurrentBoot -notmatch '^[0-9]{1,19}$') { return 'Unknown' }
    if ($PendingBoot -eq $CurrentBoot) { return 'RestartRequired' }
    $old=0L; $new=0L
    if (-not [long]::TryParse($PendingBoot,[ref]$old) -or
        -not [long]::TryParse($CurrentBoot,[ref]$new) -or $new -le $old) { return 'Unknown' }
    'Continue'
}

function Get-LocalPhaseState {
    param([int]$ExitCode,[switch]$DriverPhase)
    if ($ExitCode -eq 0) { return 'Continue' }
    if ($DriverPhase -and $ExitCode -eq 4) { return 'RestartRequired' }
    'Stop'
}


function Assert-LocalInstallation {
    param([string]$Root)
    [void](Assert-DedicatedInstallationDirectory $Root)
    $marker=Join-Path $Root '.hdmi-arc-install'
    if (-not (Test-Path -LiteralPath $marker -PathType Leaf)) { throw 'Not an installed project directory.' }
    $item=Get-Item -LiteralPath $marker -Force -ErrorAction Stop
    if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
        [IO.File]::ReadAllText($marker) -cne 'HDMI-ARC-SURROUND-LOCAL-1') { throw 'Not an installed project directory.' }
}

# Refuse to remove anything that was not installed by our package.
# The runtime can contain only original archive entries and our generated config.
function Assert-LocalRemovalScope {
    param([string]$Root)
    Assert-LocalInstallation $Root
    $all=@(Get-PlainDirectoryItems $Root)
    $manifest=Join-Path $Root '.installed-files'
    if (-not (Test-Path -LiteralPath $manifest -PathType Leaf)) { throw 'Installation file list missing. Remove manually.' }
    $allowed=@([IO.File]::ReadAllLines($manifest))
    $allowed+=@('.installed-files','.restart-pending','config.json','HDMI ARC Surround.exe')
    $runtime=Join-Path $Root 'runtime'
    if (Test-Path -LiteralPath $runtime) {
        [void](Assert-PlainLocalDirectory $runtime)
        $target=Join-Path $runtime 'encoder'
        $allowed+=@('runtime','runtime\encoder.log')
        if (Test-Path -LiteralPath $target) {
            $archive=Join-Path $Root ('vendor\'+(Get-EncoderPackageSpec).Name)
            Assert-InstalledEncoderFiles $archive $target
            $allowed+='runtime\encoder'
            $allowed+=@($all | Where-Object { $_.FullName.StartsWith($target+'\',[StringComparison]::OrdinalIgnoreCase) } | ForEach-Object { $_.FullName.Substring($Root.Length+1) })
        }
    }
    foreach ($item in $all) {
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Unexpected reparse point; remove manually.' }
        $relative=$item.FullName.Substring($Root.Length+1)
        if ($relative -notin $allowed) { throw "Unrecognized file or directory: $relative. Remove manually." }
    }
}

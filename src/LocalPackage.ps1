# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
# Local development packaging only. Does not publish or download third-party files.

function Get-LocalPackageFiles {
    @('Install.bat','Configure.bat','LICENSE','NOTICE','README.md','README.en.md','THIRD_PARTY_NOTICES.md',
      'src','locales','tools','vendor')
}

function Assert-LocalPackageArchives {
    param([string]$Root)
    Assert-VbCableArchive (Join-Path $Root 'vendor\VBCABLE_Driver_Pack46.zip')
    [void](Test-EncoderArchive (Join-Path $Root ('vendor\'+(Get-EncoderPackageSpec).Name)))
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

function Copy-LocalPackageFiles {
    param([string]$Source,[string]$Destination)
    # Destination is a fresh staging directory; never merge with an existing installation.
    foreach ($name in (Get-LocalPackageFiles)) {
        if ($name -eq 'vendor') { continue }
        $path=Join-Path $Source $name
        if (-not (Test-Path -LiteralPath $path)) { throw "Missing package file: $name" }
        $item=Get-Item -LiteralPath $path
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Unexpected reparse point: $name" }
        if ($item.PSIsContainer) {
            $target=Join-Path $Destination $name
            [void][IO.Directory]::CreateDirectory($target)
            # All current script/source folders are flat. Do not copy arbitrary
            # nested directories or user-generated files.
            foreach ($file in @(Get-ChildItem -LiteralPath $path -File)) {
                if ($file.Extension -notin @('.ps1','.cs','.json')) { continue }
                if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Unexpected reparse point: $($file.Name)" }
                Copy-Item -LiteralPath $file.FullName -Destination $target -ErrorAction Stop
            }
        }
        else { Copy-Item -LiteralPath $path -Destination $Destination -ErrorAction Stop }
    }
    $vendor=Join-Path $Destination 'vendor'
    [void][IO.Directory]::CreateDirectory($vendor)
    foreach ($name in @('VBCABLE_Driver_Pack46.zip',(Get-EncoderPackageSpec).Name)) {
        Copy-Item -LiteralPath (Join-Path $Source "vendor\$name") -Destination $vendor -ErrorAction Stop
    }
    Assert-LocalPackageArchives $Destination
}

function New-LocalInstallation {
    param([string]$Source,[string]$Parent)
    $parentPath=Assert-PlainLocalDirectory $Parent
    $target=Join-Path $parentPath 'HDMI ARC Surround'
    if (Test-Path -LiteralPath $target) { throw 'Installation directory already exists. Use its Configure.bat; no files overwritten.' }
    Assert-LocalPackageArchives $Source
    $stage=Join-Path $parentPath ('.hdmi-arc-stage-'+[Guid]::NewGuid().ToString('N'))
    if (Test-Path -LiteralPath $stage) { throw 'Staging directory collision.' }
    [void][IO.Directory]::CreateDirectory($stage)
    try {
        Copy-LocalPackageFiles $Source $stage
        [IO.File]::WriteAllText((Join-Path $stage '.hdmi-arc-install'),'HDMI-ARC-SURROUND-LOCAL-1',[Text.Encoding]::ASCII)
        [IO.Directory]::Move($stage,$target)
        $target
    }
    catch {
        if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue }
        throw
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

# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
# Pinned upstream portable package. No installer, services or scheduled tasks.

function Get-EncoderPackageSpec {
    [pscustomobject]@{
        Name='virtual-ac3-encoder-0.1.5-win64.zip'
        Sha256='6C85775C1E0DA88B81D93D85AFADD7DB0BF423BB754BD07759289779B9E440A1'
        Size=78407487
        Version='0.1.5'
    }
}

function New-EncoderConfigText {
    param([string]$CaptureId,[string]$OutputId)
    $guid='\{[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\}'
    if ($CaptureId -cnotmatch ('^\{0\.0\.1\.00000000\}\.'+$guid+'\z') -or
        $OutputId -cnotmatch ('^\{0\.0\.0\.00000000\}\.'+$guid+'\z')) {
        throw 'Invalid encoder endpoint ID.'
    }
    @(
        '# hdmi-arc-surround - virtual-ac3-encoder 0.1.5'
        "in_id=$CaptureId"
        "out_id=$OutputId"
        'bitrate=640000'
        'safe=1536'
        'loopback=0'
        'out_spdif=0'
        'upmix=off'
        ''
    ) -join [Environment]::NewLine
}

function Test-EncoderArchive {
    param([string]$Path)
    $spec=Get-EncoderPackageSpec
    $file=Get-Item -LiteralPath $Path -ErrorAction Stop
    if ($file.PSIsContainer -or $file.Length -ne $spec.Size -or
        (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash -ne $spec.Sha256) {
        throw 'Encoder archive size or SHA-256 does not match the pinned release.'
    }
    $file.FullName
}

function New-EncoderTrialDirectory {
    param([string]$ArchivePath,[string]$RuntimeRoot,[string]$ConfigText)
    $source=Test-EncoderArchive $ArchivePath
    $root=[IO.Directory]::CreateDirectory($RuntimeRoot).FullName
    $folder=Join-Path $root ('trial-'+[Guid]::NewGuid().ToString('N'))
    if (Test-Path -LiteralPath $folder) { throw 'Trial directory collision.' }
    [void][IO.Directory]::CreateDirectory($folder)
    try {
        $copy=Join-Path $folder 'upstream.zip'
        Copy-Item -LiteralPath $source -Destination $copy -ErrorAction Stop
        [void](Test-EncoderArchive $copy)
        $dist=Join-Path $folder 'encoder'
        Expand-Archive -LiteralPath $copy -DestinationPath $dist -ErrorAction Stop
        Remove-Item -LiteralPath $copy -ErrorAction Stop
        foreach ($name in @('engine.exe','LICENSE','NOTICE.md','virtual-ac3-encoder.conf')) {
            if (-not (Test-Path -LiteralPath (Join-Path $dist $name) -PathType Leaf)) {
                throw "Pinned archive missing $name."
            }
        }
        foreach ($pattern in @('avcodec-*.dll','avformat-*.dll','avutil-*.dll','swresample-*.dll','avfilter-*.dll')) {
            if (@(Get-ChildItem -LiteralPath $dist -Filter $pattern -File).Count -ne 1) {
                throw "Pinned archive missing or ambiguous DLL: $pattern."
            }
        }
        $config=Join-Path $dist 'hdmi-arc-surround.conf'
        if (Test-Path -LiteralPath $config) { throw 'Generated config already exists.' }
        [IO.File]::WriteAllText($config,$ConfigText,[Text.Encoding]::ASCII)
        [pscustomobject]@{Directory=$dist;Exe=(Join-Path $dist 'engine.exe');Config=$config}
    }
    catch {
        Remove-Item -LiteralPath $folder -Recurse -Force -ErrorAction SilentlyContinue
        throw
    }
}

function Get-EncoderTrialSelection {
    param($Pair,[AllowEmptyCollection()][object[]]$Inventory=@())
    $c=Get-AudioEndpointCandidates $Inventory
    if ($c.State -ne 'Ready' -or $c.Capture.Id -ne $Pair.Capture.Id -or
        $Pair.Render.Id -notin @($c.Render | ForEach-Object { $_.Id })) {
        throw "Endpoint selection not ready: $($c.State)"
    }
    $c.Output
}

function Test-EncoderOutputStillValid {
    param($Selected,[AllowEmptyCollection()][object[]]$Inventory=@())
    $matches=@($Inventory | Where-Object { $_.Id -ceq $Selected.Id })
    if ($matches.Count -ne 1) { return $false }
    $e=$matches[0]
    $e.State -eq 1 -and $e.Flow -eq 'Render' -and $e.VbCable -eq 'Other' -and
    $e.ActivationHResult -eq '0x00000000' -and $e.Ac3At48k.State -eq 'Supported' -and
    $e.Parent -ceq $Selected.Parent -and $e.Name -ceq $Selected.Name
}

function Get-EncoderRunAssessment {
    param([int]$ExitCode,[bool]$Started,[bool]$AccessDenied)
    if ($AccessDenied) { return 'AccessDenied' }
    if ($ExitCode -eq 0 -and $Started) { return 'Completed' }
    return 'Failed'
}


function Get-EncoderSignalPath {
    param($Pair,$Output,[string]$Template)
    $Template -f $Pair.Render.Name,$Pair.Capture.Name,$Output.Name
}


# Installed encoder is extracted once, preserving the complete original archive.
# Reconfiguration verifies the existing original files and replaces only the
# generated config after explicit trial consent.
function New-EncoderInstalledDirectory {
    param([string]$ArchivePath,[string]$RuntimeRoot,[string]$ConfigText)
    $root=[IO.Directory]::CreateDirectory($RuntimeRoot).FullName
    $target=Join-Path $root 'encoder'
    foreach ($path in @($root,$target)) {
        if (Test-Path -LiteralPath $path) {
            $item=Get-Item -LiteralPath $path
            if (-not $item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                throw 'Invalid encoder runtime directory.'
            }
        }
    }
    if (Test-Path -LiteralPath $target) {
        Assert-InstalledEncoderFiles $ArchivePath $target
        $config=Join-Path $target 'hdmi-arc-surround.conf'
        $tmp=Join-Path $target ('.config-'+[Guid]::NewGuid().ToString('N'))
        try {
            [IO.File]::WriteAllText($tmp,$ConfigText,[Text.Encoding]::ASCII)
            if (Test-Path -LiteralPath $config) {
                $backup=Join-Path $target ('.backup-'+[Guid]::NewGuid().ToString('N'))
                [IO.File]::Replace($tmp,$config,$backup)
                Remove-Item -LiteralPath $backup -ErrorAction Stop
            }
            else { [IO.File]::Move($tmp,$config) }
        }
        finally { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force } }
    }
    else {
        $trial=New-EncoderTrialDirectory $ArchivePath $root $ConfigText
        [IO.Directory]::Move($trial.Directory,$target)
        Remove-Item -LiteralPath (Split-Path -Parent $trial.Directory) -ErrorAction Stop
    }
    [pscustomobject]@{Directory=$target;Exe=(Join-Path $target 'engine.exe');Config=(Join-Path $target 'hdmi-arc-surround.conf')}
}


# Verify original files and reject unknown files before loading any DLL.
# Inspect each child before descending. Do not rely on version-dependent
# Get-ChildItem -Recurse behavior around junctions and symbolic links.
function Get-PlainDirectoryItems {
    param([string]$Directory)
    $root=Get-Item -LiteralPath $Directory -Force -ErrorAction Stop
    if (-not $root.PSIsContainer -or ($root.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'Invalid directory for inspection.'
    }
    foreach ($item in @(Get-ChildItem -LiteralPath $root.FullName -Force -ErrorAction Stop)) {
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Unexpected reparse point.' }
        $item
        if ($item.PSIsContainer) { Get-PlainDirectoryItems $item.FullName }
    }
}

function Assert-InstalledEncoderFiles {
    param([string]$ArchivePath,[string]$Target)
    $item=Get-Item -LiteralPath $Target -ErrorAction Stop
    if (-not $item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Invalid encoder runtime directory.' }
    # The installed copy can be reused only when every original entry
    # matches its verified archive and no unrecognized file is present.
    $source=Test-EncoderArchive $ArchivePath
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip=[IO.Compression.ZipFile]::OpenRead($source)
    try {
        $all=@(Get-PlainDirectoryItems $target)
        $expected=@()
        foreach ($entry in $zip.Entries) {
            if (-not $entry.Name) { continue }
            $relative=$entry.FullName.Replace('/','\')
            $expected+=$relative
            $file=Join-Path $target $relative
            if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "Missing installed encoder file: $relative" }
            $item=Get-Item -LiteralPath $file
            if ($item.Length -ne $entry.Length -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                throw "Installed encoder file changed: $relative"
            }
            $stream=$entry.Open()
            try { $hash=(Get-FileHash -InputStream $stream -Algorithm SHA256).Hash }
            finally { $stream.Dispose() }
            if ((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $hash) { throw "Installed encoder file changed: $relative" }
        }
        foreach ($folder in @($all | Where-Object PSIsContainer)) {
        $rel=$folder.FullName.Substring($target.Length+1)
        if (-not @($expected | Where-Object { $_.StartsWith($rel+'\',[StringComparison]::OrdinalIgnoreCase) }).Count) {
            throw "Unexpected encoder directory: $rel"
        }
    }
    foreach ($file in @($all | Where-Object { -not $_.PSIsContainer })) {
            $rel=$file.FullName.Substring($target.Length+1)
            if ($rel -notin $expected -and $rel -ne 'hdmi-arc-surround.conf') { throw "Unexpected encoder file: $rel" }
        }
    }
    finally { $zip.Dispose() }
}


function Read-InstalledEncoderConfig {
    param([string]$Path)
    $text=[IO.File]::ReadAllText($Path)
    $lines=$text -split '\r?\n'
    $in=@($lines | Where-Object { $_ -clike 'in_id=*' })
    $out=@($lines | Where-Object { $_ -clike 'out_id=*' })
    if ($in.Count -ne 1 -or $out.Count -ne 1) { throw 'Invalid saved encoder configuration.' }
    $capture=$in[0].Substring(6); $output=$out[0].Substring(7)
    if ($text -cne (New-EncoderConfigText $capture $output)) { throw 'Saved encoder configuration changed.' }
    [pscustomobject]@{CaptureId=$capture;OutputId=$output}
}


# Hashes from the inspected, SHA-256 verified v0.1.5 archive.
# Routine launch does not need to decompress the archive again.
function Get-EncoderBinaryHashes {
    @{
        'engine.exe'='f8fbd8bb42f2d380b4137bc0a3aed6cb09f4b19ad7bac4ebea744fb7f829b13f'
        'avcodec-62.dll'='3d54fc3596444901ed4a0c7f6ccf72bfc6b67957dc8d2cecc6da8b98bba457bc'
        'avdevice-62.dll'='dba41e258a642c4e3102aa7f9c0dca0ff4c6180d3732c99fc7d3845e9003382c'
        'avfilter-11.dll'='f3997f1ce2b822251a21aaa6f66b8327761c9ae02156b66b822097b941087464'
        'avformat-62.dll'='c5abd086700db4e88f785d9ed331266881395d2e5d3b15cfa64fccb10c8d1343'
        'avutil-60.dll'='e97c4d60aee36d074b65bf6b4c870b396ed2afed3908607e789c4e52db9a0724'
        'swresample-6.dll'='e3c82b254944f161d49e6f98875f03ab4fc40216eff0a49e5a1272fd9d4f5f1a'
        'swscale-9.dll'='b2e9430cf5b8d03f3976eeee641735532b11899b3104df0a21bba4c023e9233d'
        'MSVCP140.dll'='639342ea9a67c0009122238ce070a8257e2e04d367d627509fec29f8442afb42'
        'VCRUNTIME140.dll'='19c293ac482fdb882cd29d2b0e6d807419efdcada04068f03e5723670895e17d'
        'VCRUNTIME140_1.dll'='a253a12e4a8e9e23ebfe0ced829f7751e4f42c60066986bf20515ced8dcc68cd'
    }
}

function Assert-EncoderLaunchFiles {
    param([string]$Directory)
    $hashes=Get-EncoderBinaryHashes
    $allowed=@($hashes.Keys)+@('LICENSE','NOTICE.md','README.md','CLAUDE.md','QUICKSTART.txt',
        'virtual-ac3-encoder.conf','hdmi-arc-surround.conf','supervisor.vbs','stop-engine.ps1')
    $items=@(Get-ChildItem -LiteralPath $Directory -Force)
    foreach ($item in $items) {
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Unexpected encoder reparse point.' }
        if ($item.PSIsContainer) {
            if ($item.Name -ne 'scripts') { throw "Unexpected encoder directory: $($item.Name)" }
        }
        elseif ($item.Name -notin $allowed) { throw "Unexpected encoder file: $($item.Name)" }
    }
    foreach ($name in $hashes.Keys) {
        $path=Join-Path $Directory $name
        if (-not (Test-Path -LiteralPath $path -PathType Leaf) -or
            (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ne $hashes[$name]) {
            throw "Missing or modified encoder binary: $name"
        }
    }
}

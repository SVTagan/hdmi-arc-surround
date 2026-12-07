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

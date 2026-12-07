# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
# Project configuration contains data, never commands or arbitrary paths.

function Assert-ProjectConfigKeys {
    param($Object,[string[]]$Keys)
    if ($null -eq $Object -or $Object -isnot [pscustomobject]) { throw 'Invalid config object.' }
    $names=@($Object.PSObject.Properties.Name)
    if ($names.Count -ne $Keys.Count -or @($names | Where-Object { $_ -cnotin $Keys }).Count) {
        throw 'Unknown or missing configuration keys.'
    }
}

function Assert-ProjectConfig {
    param($Config)
    Assert-ProjectConfigKeys $Config @('version','language','audio','runtime')
    if ($Config.version -isnot [int] -or $Config.version -ne 1 -or
        $Config.language -isnot [string] -or $Config.language -cnotin @('ru','en')) { throw 'Invalid config version or language.' }
    Assert-ProjectConfigKeys $Config.audio @('render','capture','output')
    foreach ($role in @('render','capture','output')) {
        $e=$Config.audio.$role
        Assert-ProjectConfigKeys $e @('id','name')
        if ($e.id -isnot [string] -or $e.name -isnot [string] -or $e.name.Length -gt 1024 -or
            $e.name -match '[\x00-\x1f]') { throw 'Invalid endpoint entry.' }
    }
    # Reuse the native-config ID validation; render is a render endpoint too.
    [void](New-EncoderConfigText $Config.audio.capture.id $Config.audio.output.id)
    [void](New-EncoderConfigText $Config.audio.capture.id $Config.audio.render.id)
    if ($Config.audio.render.id -eq $Config.audio.output.id) { throw 'Output cannot be the cable input.' }
    Assert-ProjectConfigKeys $Config.runtime @('start_with_windows','start_encoder','logging')
    foreach ($name in @('start_with_windows','start_encoder','logging')) {
        if ($Config.runtime.$name -isnot [bool]) { throw 'Runtime settings must be JSON booleans.' }
    }
}

function Read-ProjectConfig {
    param([string]$Root)
    $path=Join-Path $Root 'config.json'
    $file=Get-Item -LiteralPath $path -ErrorAction Stop
    if ($file.PSIsContainer -or $file.Length -gt 65536 -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'Invalid config.json file.'
    }
    $config=Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
    Assert-ProjectConfig $config
    $config
}

function New-ProjectConfig {
    param([string]$Language,$Pair,$Output,$Previous)
    $runtime=if ($Previous) { $Previous.runtime } else {
        [pscustomobject]@{start_with_windows=$false;start_encoder=$false;logging=$true}
    }
    $config=[pscustomobject][ordered]@{
        version=1;language=$Language
        audio=[pscustomobject][ordered]@{
            render=[pscustomobject]@{id=$Pair.Render.Id;name=[string]$Pair.Render.Name}
            capture=[pscustomobject]@{id=$Pair.Capture.Id;name=[string]$Pair.Capture.Name}
            output=[pscustomobject]@{id=$Output.Id;name=[string]$Output.Name}
        }
        runtime=$runtime
    }
    Assert-ProjectConfig $config
    $config
}

function Write-ProjectConfig {
    param([string]$Root,$Config)
    Assert-ProjectConfig $Config
    $target=Join-Path $Root 'config.json'
    if (Test-Path -LiteralPath $target) {
        $item=Get-Item -LiteralPath $target
        if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Invalid config target.' }
    }
    $temp=Join-Path $Root ('.config-'+[guid]::NewGuid().ToString('N'))
    $backup=$temp+'.bak'
    try {
        [IO.File]::WriteAllText($temp,($Config | ConvertTo-Json -Depth 6),[Text.UTF8Encoding]::new($false))
        if (Test-Path -LiteralPath $target) {
            [IO.File]::Replace($temp,$target,$backup)
            Remove-Item -LiteralPath $backup -ErrorAction Stop
        } else { [IO.File]::Move($temp,$target) }
    }
    finally { if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Force } }
}

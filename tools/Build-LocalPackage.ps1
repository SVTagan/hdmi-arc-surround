# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
# Local full package by default; -PublicPackage excludes the upstream encoder.
# Preparation only. No download, upload or redistribution approval.
[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$OutputPath,[switch]$PublicPackage)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'src\VbCableSetup.ps1')
. (Join-Path $root 'src\Encoder.ps1')
. (Join-Path $root 'src\LocalPackage.ps1')
$stage=$null
try {
    $output=[IO.Path]::GetFullPath($OutputPath)
    if ([IO.Path]::GetExtension($output) -ne '.zip' -or (Test-Path -LiteralPath $output)) {
        throw 'Choose a new ZIP output path.'
    }
    $parent=Assert-PlainLocalDirectory ([IO.Path]::GetDirectoryName($output))
    Assert-LocalPackageArchives $root -PublicPackage:$PublicPackage
    $stage=Join-Path $parent ('.hdmi-arc-build-'+[Guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($stage)
    $package=Join-Path $stage 'HDMI-ARC-Surround'
    [void][IO.Directory]::CreateDirectory($package)
    Copy-LocalPackageFiles $root $package -PublicPackage:$PublicPackage
    $zip=Join-Path $stage 'package.zip'
    Compress-Archive -LiteralPath $package -DestinationPath $zip -CompressionLevel Fastest -ErrorAction Stop
    if ($PublicPackage) { Assert-PublicPackageZip $zip }
    [IO.File]::Move($zip,$output)
    Get-FileHash -LiteralPath $output -Algorithm SHA256
    exit 0
}
catch { Write-Error $_; exit 1 }
finally {
    if ($stage -and (Test-Path -LiteralPath $stage)) {
        Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
    }
}

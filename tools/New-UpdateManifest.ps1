# SPDX-License-Identifier: GPL-3.0-only
# Developer/CI tool: read the real public ZIP and verify its own files against Git blobs.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$ZipPath,[Parameter(Mandatory)][string]$Commit,[Parameter(Mandatory)][string]$OutputPath)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
foreach ($name in @('LocalPackage','Encoder','VbCableSetup','UpdateManifest')) {
    . (Join-Path $root ('src\'+$name+'.ps1'))
}
if ($Commit -cnotmatch '^[0-9a-f]{40}\z') { throw 'Full commit SHA required.' }
$resolved=& git -C $root rev-parse --verify "$Commit^{commit}"
if ($LASTEXITCODE -ne 0 -or $resolved -cne $Commit) { throw 'Unknown commit.' }
if (Test-Path -LiteralPath $OutputPath) { throw 'Choose a new manifest output path.' }
Add-Type -AssemblyName System.IO.Compression,System.IO.Compression.FileSystem
Assert-PublicPackageZip $ZipPath
$tree=@{}
foreach ($line in (& git -C $root ls-tree -r --full-tree $Commit)) {
    if ($line -cmatch '^100(?:644|755) blob ([0-9a-f]{40})\t(.+)\z') { $tree[$Matches[2]]=$Matches[1] }
}
if ($LASTEXITCODE -ne 0) { throw 'Git tree unavailable.' }
# Compute SHA-256 from the exact binary blob, not decoded PowerShell text.
function Get-CommitBlobHash([string]$ObjectId,[long]$Size) {
    $info=New-Object Diagnostics.ProcessStartInfo
    $git=Get-Command git.exe -CommandType Application -ErrorAction Stop | Select-Object -First 1
    $info.FileName=$git.Path
    if (-not [IO.File]::Exists($info.FileName)) { throw 'Git executable unavailable.' }
    $info.Arguments="cat-file blob $ObjectId"
    $info.WorkingDirectory=$root
    $info.UseShellExecute=$false; $info.CreateNoWindow=$true
    $info.RedirectStandardOutput=$true; $info.RedirectStandardError=$true
    $p=[Diagnostics.Process]::Start($info)
    $memory=New-Object IO.MemoryStream
    try {
        $stderr=$p.StandardError.ReadToEndAsync()
        $buffer=New-Object byte[] 8192
        while (($n=$p.StandardOutput.BaseStream.Read($buffer,0,$buffer.Length)) -gt 0) {
            if ($memory.Length+$n -gt $Size) { throw 'Git blob length mismatch.' }
            $memory.Write($buffer,0,$n)
        }
        $p.WaitForExit()
        if ($p.ExitCode -ne 0 -or $memory.Length -ne $Size) { throw 'Git blob read failed.' }
        Get-UpdateSha256 ($memory.ToArray())
    } finally {
        if (-not $p.HasExited) { $p.Kill(); $p.WaitForExit() }
        $p.Dispose(); $memory.Dispose()
    }
}
$zip=[IO.Compression.ZipFile]::OpenRead((Get-Item -LiteralPath $ZipPath).FullName)
try {
    $entries=@{}
    foreach ($entry in $zip.Entries) { $entries[$entry.FullName.Replace('\','/')]=$entry }
    $files=@(); $version=$null; $total=0L
    foreach ($path in (Get-UpdateManagedPaths)) {
        $entry=$entries["HDMI-ARC-Surround/$path"]
        if (-not $entry -or $entry.Length -gt 2MB -or -not $tree.ContainsKey($path)) { throw "Invalid package entry: $path" }
        $total+=$entry.Length
        if ($total -gt 16MB) { throw 'Package payload exceeds limit.' }
        $stream=$entry.Open()
        $memory=New-Object IO.MemoryStream
        try {
            $buffer=New-Object byte[] 8192
            while (($n=$stream.Read($buffer,0,$buffer.Length)) -gt 0) {
                if ($memory.Length+$n -gt $entry.Length) { throw 'ZIP length mismatch.' }
                $memory.Write($buffer,0,$n)
            }
            if ($memory.Length -ne $entry.Length) { throw 'ZIP length mismatch.' }
            $bytes=$memory.ToArray()
            $sha=Get-UpdateSha256 $bytes
            if ($sha -cne (Get-CommitBlobHash $tree[$path] $entry.Length)) { throw "ZIP and Git blob differ: $path" }
            if ($path -ceq 'VERSION') { $version=[Text.Encoding]::ASCII.GetString($bytes).Trim() }
            $files+=[pscustomobject]@{path=$path;size=$entry.Length;sha256=$sha}
        } finally { $memory.Dispose(); $stream.Dispose() }
    }
    $manifest=[pscustomobject]@{schema=1;version=$version;commit=$Commit;compatibility=[pscustomobject](Get-UpdateCompatibility);files=$files}
    $text=ConvertTo-UpdateManifestText $manifest
    $bytes=[Text.UTF8Encoding]::new($false).GetBytes($text)
    [void](ConvertFrom-UpdateManifestBytes $bytes)
    $out=[IO.File]::Open([IO.Path]::GetFullPath($OutputPath),[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try { $out.Write($bytes,0,$bytes.Length) } finally { $out.Dispose() }
    [pscustomobject]@{Version=$version;Commit=$Commit;Files=$files.Count;Bytes=$total;Sha256=(Get-UpdateSha256 $bytes)}
} finally { $zip.Dispose() }

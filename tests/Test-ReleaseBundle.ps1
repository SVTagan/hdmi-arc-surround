# SPDX-License-Identifier: GPL-3.0-only
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
foreach ($name in @('LocalPackage','Encoder','VbCableSetup','UpdateManifest')) { . (Join-Path $root ('src\'+$name+'.ps1')) }
. (Join-Path $root 'tools\ReleaseBundle.ps1')
function Assert-Equal($Name,$Actual,$Expected) {
    if ($Actual -cne $Expected) { throw "$Name failed: $Actual != $Expected" }
    Write-Host "PASS $Name"
}
function Assert-Rejected($Name,[scriptblock]$Body) {
    $rejected=$false
    try { & $Body | Out-Null } catch { $rejected=$true; Write-Host ('  refusal: '+$_.Exception.Message) }
    Assert-Equal $Name $rejected $true
}
Add-Type -AssemblyName System.IO.Compression,System.IO.Compression.FileSystem
$base=Join-Path ([IO.Path]::GetTempPath()) ('hdmi-release-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($base)
try {
    $version=[IO.File]::ReadAllText((Join-Path $root 'VERSION')).Trim()
    $commit=& git -C $root rev-parse HEAD
    if ($LASTEXITCODE -ne 0) { throw 'Git unavailable.' }
    $names=@(Get-ReleaseAssetNames $version)
    $zipPath=Join-Path $base $names[0]
    $zip=[IO.Compression.ZipFile]::Open($zipPath,[IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($p in (Get-UpdateManagedPaths)) {
            [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip,(Join-Path $root $p),('HDMI-ARC-Surround/'+$p))
        }
        $e=$zip.CreateEntry('HDMI-ARC-Surround/vendor/VBCABLE_Driver_Pack46.zip')
        $s=$e.Open(); try { $s.WriteByte(0) } finally { $s.Dispose() }
    } finally { $zip.Dispose() }
    [void](& (Join-Path $root 'tools\New-UpdateManifest.ps1') -ZipPath $zipPath -Commit $commit -OutputPath (Join-Path $base $names[1]))
    $hashes=@(foreach ($name in $names[0..1]) { [pscustomobject]@{name=$name;digest=('sha256:'+(Get-FileHash -LiteralPath (Join-Path $base $name)).Hash.ToLowerInvariant())} })
    [IO.File]::WriteAllText((Join-Path $base $names[2]),(Get-ReleaseChecksumText $hashes),[Text.Encoding]::ASCII)
    $assets=@(Assert-ReleaseBundle $base $version $commit)
    Assert-Equal 'three release assets verified' $assets.Count 3
    $checksum=Join-Path $base $names[2]
    $original=[IO.File]::ReadAllBytes($checksum)
    [IO.File]::WriteAllText($checksum,'invalid')
    Assert-Rejected 'invalid checksum blocks bundle' { Assert-ReleaseBundle $base $version $commit }
    [IO.File]::WriteAllBytes($checksum,$original)
    Assert-Rejected 'wrong version blocks bundle' { Assert-ReleaseBundle $base '0.99.99' $commit }
    Assert-Rejected 'wrong commit blocks bundle' { Assert-ReleaseBundle $base $version ('f'*40) }
    [IO.File]::WriteAllText((Join-Path $base 'extra.txt'),'extra')
    Assert-Rejected 'extra asset blocks bundle' { Assert-ReleaseBundle $base $version $commit }
    Remove-Item -LiteralPath (Join-Path $base 'extra.txt')
    $remote=[pscustomobject]@{tag_name=('v'+$version);target_commitish=$commit;draft=$true;prerelease=$true;immutable=$false;published_at=$null;
        assets=@(foreach ($a in $assets) { [pscustomobject]@{name=$a.name;size=$a.size;digest=$a.digest;state='uploaded'} })}
    Assert-RemoteReleaseAssets $remote $assets ('v'+$version) $commit $true
    Write-Host 'PASS draft asset verification'
    $remote.assets[0].digest='sha256:'+('0'*64)
    Assert-Rejected 'wrong remote digest blocks publication' { Assert-RemoteReleaseAssets $remote $assets ('v'+$version) $commit $true }
    $remote.assets[0].digest=$assets[0].digest
    $remote.assets[0].state='starter'
    Assert-Rejected 'incomplete upload blocks publication' { Assert-RemoteReleaseAssets $remote $assets ('v'+$version) $commit $true }
    $remote.assets[0].state='uploaded'
    $remote.assets+=@($remote.assets[0])
    Assert-Rejected 'extra remote asset blocks publication' { Assert-RemoteReleaseAssets $remote $assets ('v'+$version) $commit $true }
    $remote.assets=@($remote.assets[0..2])
    $remote.draft=$false; $remote.published_at='2026-12-10T00:00:00Z'
    Assert-Rejected 'mutable published release rejected' { Assert-RemoteReleaseAssets $remote $assets ('v'+$version) $commit $false }
    $remote.immutable=$true
    Assert-RemoteReleaseAssets $remote $assets ('v'+$version) $commit $false
    Write-Host 'PASS immutable published release verified'
    # Exercise exact publication control flow with fake git/gh, never network.
    $script:phase='none'; $script:bad=$false; $script:edited=0
    function git { $global:LASTEXITCODE=2 }
    function Get-RemoteRelease($Repository,$Tag) {
        if ($script:phase -ceq 'none') { return }
        $remote.draft=($script:phase -ceq 'draft')
        $remote.immutable=(-not $remote.draft)
        if ($script:bad) { $remote.assets[0].digest='sha256:'+('0'*64) }
        $remote
    }
    function Invoke-ReleaseGh([string[]]$Arguments) {
        if ($Arguments[0] -ceq 'release' -and $Arguments[1] -ceq 'create') {
            Assert-Equal 'create uses draft and exact commit' (($Arguments -contains '--draft') -and ($Arguments -contains $commit)) $true
            $script:phase='draft'
        } elseif ($Arguments[0] -ceq 'release' -and $Arguments[1] -ceq 'edit') {
            Assert-Equal 'publish only after draft' $script:phase draft
            $script:edited++
            $script:phase='published'
        } elseif ($Arguments[0] -ceq 'api') {
            @{ref=('refs/tags/v'+$version);object=@{type='commit';sha=$commit}} | ConvertTo-Json -Compress
        } else { throw 'Unexpected publication command.' }
    }
    $script:bad=$true
    Assert-Rejected 'failed draft verification leaves draft unpublished' { Invoke-VerifiedReleasePublication 'SVTagan/hdmi-arc-surround' $version $commit $base 'notes.md' $assets }
    Assert-Equal 'no publish after failed verification' $script:edited 0
    Assert-Equal 'failed draft retained' $script:phase draft
    Assert-Rejected 'existing draft refuses retry' { Invoke-VerifiedReleasePublication 'SVTagan/hdmi-arc-surround' $version $commit $base 'notes.md' $assets }
    $script:phase='none'; $script:bad=$false; $remote.assets[0].digest=$assets[0].digest
    Invoke-VerifiedReleasePublication 'SVTagan/hdmi-arc-surround' $version $commit $base 'notes.md' $assets
    Assert-Equal 'exactly one publication after verification' $script:edited 1
} finally { Remove-Item -LiteralPath $base -Recurse -Force }

# The fixture intentionally sets native git's no-match exit code to 2.
# GitHub's PowerShell wrapper propagates LASTEXITCODE unless reset after success.
$global:LASTEXITCODE=0

# SPDX-License-Identifier: GPL-3.0-only
# CI-only release bundle and publication checks. No application dependency.
function Get-ReleaseAssetNames([string]$Version) {
    [void](Get-UpdateVersion $Version)
    @("HDMI-ARC-Surround-$Version-win64.zip",'update-manifest.json','SHA256SUMS.txt')
}
function Get-ReleaseBundleAssets([string]$Directory,[string]$Version) {
    $expected=@(Get-ReleaseAssetNames $Version)
    $items=@(Get-ChildItem -LiteralPath $Directory -Force -ErrorAction Stop)
    if ($items.Count -ne $expected.Count) { throw 'Unexpected release bundle contents.' }
    foreach ($name in $expected) {
        $item=Get-Item -LiteralPath (Join-Path $Directory $name) -Force -ErrorAction Stop
        if ($item.PSIsContainer -or $item.Name -cne $name -or
            ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $item.Length -lt 1) { throw 'Invalid release asset.' }
        [pscustomobject]@{name=$name;size=$item.Length;digest=('sha256:'+(Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash.ToLowerInvariant())}
    }
}
function Get-ReleaseChecksumText($Assets) {
    $lines=@(foreach ($asset in $Assets) {
        if ($asset.name -ceq 'SHA256SUMS.txt') { continue }
        "$($asset.digest.Substring(7))  $($asset.name)"
    })
    ($lines -join [char]10)+[char]10
}
function Assert-ReleaseBundle([string]$Directory,[string]$Version,[string]$Commit) {
    $assets=@(Get-ReleaseBundleAssets $Directory $Version)
    $zip=Join-Path $Directory $assets[0].name
    Assert-PublicPackageZip $zip
    $manifestPath=Join-Path $Directory 'update-manifest.json'
    if ((Get-Item -LiteralPath $manifestPath).Length -gt 128KB) { throw 'Oversized release manifest.' }
    $manifest=ConvertFrom-UpdateManifestBytes ([IO.File]::ReadAllBytes($manifestPath))
    if ($manifest.version -cne $Version -or $manifest.commit -cne $Commit) { throw 'Bundle manifest identity mismatch.' }
    $checksum=Join-Path $Directory 'SHA256SUMS.txt'
    if ((Get-Item -LiteralPath $checksum).Length -gt 1KB -or
        [IO.File]::ReadAllText($checksum) -cne (Get-ReleaseChecksumText $assets)) { throw 'Release checksum mismatch.' }
    # Reconstruct the manifest from the actual ZIP and commit again, not from
    # a cached local list, before any remote mutation.
    $temp=Join-Path ([IO.Path]::GetTempPath()) ('hdmi-release-manifest-'+[guid]::NewGuid().ToString('N')+'.json')
    try {
        $report=& (Join-Path $PSScriptRoot 'New-UpdateManifest.ps1') -ZipPath $zip -Commit $Commit -OutputPath $temp
        if ($report.Sha256 -cne $assets[1].digest.Substring(7)) { throw 'Release manifest does not describe the ZIP.' }
    } finally { if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Force } }
    $assets
}
function Assert-RemoteReleaseAssets($Release,$Expected,[string]$Tag,[string]$Commit,[bool]$Draft) {
    if ($Release.tag_name -cne $Tag -or $Release.target_commitish -cne $Commit -or
        $Release.draft -isnot [bool] -or $Release.draft -ne $Draft -or
        $Release.prerelease -isnot [bool] -or -not $Release.prerelease) { throw 'Remote release identity or state mismatch.' }
    if (-not $Draft -and ($Release.immutable -isnot [bool] -or -not $Release.immutable -or -not $Release.published_at)) {
        throw 'Published release is not confirmed immutable.'
    }
    if (@($Release.assets).Count -ne @($Expected).Count) { throw 'Remote asset count mismatch.' }
    foreach ($asset in $Expected) {
        $match=@($Release.assets | Where-Object name -CEQ $asset.name)
        if ($match.Count -ne 1 -or $match[0].state -cne 'uploaded' -or
            $match[0].size -ne $asset.size -or $match[0].digest -cne $asset.digest) {
            throw "Remote asset mismatch: $($asset.name)"
        }
    }
}
function Invoke-ReleaseGh([string[]]$Arguments) {
    $output=@(& gh @Arguments)
    if ($LASTEXITCODE -ne 0) { throw "GitHub CLI failed: $($Arguments[0]) $($Arguments[1])" }
    $output
}
function Get-RemoteRelease([string]$Repository,[string]$Tag) {
    # Listing includes drafts. Bound pagination explicitly; never infer absence
    # from a failed request or a partial list.
    $matches=@()
    for ($page=1;$page -le 5;$page++) {
        $json=(Invoke-ReleaseGh @('api',"repos/$Repository/releases?per_page=100&page=$page")) -join [char]10
        if (-not $json.TrimStart().StartsWith('[')) { throw 'Invalid release list.' }
        $items=@(ConvertFrom-Json -InputObject $json -ErrorAction Stop | Where-Object { $null -ne $_ })
        if ($items.Count -gt 100) { throw 'Invalid release page.' }
        $matches+=@($items | Where-Object tag_name -CEQ $Tag)
        if ($items.Count -lt 100) {
            if ($matches.Count -gt 1) { throw 'Ambiguous release tag.' }
            return $matches
        }
    }
    throw 'Release pagination limit reached.'
}
function Invoke-VerifiedReleasePublication {
    param([string]$Repository,[string]$Version,[string]$Commit,[string]$Directory,[string]$Notes,$Assets)
    if ($Repository -cne 'SVTagan/hdmi-arc-surround' -or $Commit -cnotmatch '^[0-9a-f]{40}\z') { throw 'Invalid publication identity.' }
    [void](Get-UpdateVersion $Version)
    $tag='v'+$Version
    if (@(Get-RemoteRelease $Repository $tag).Count) { throw 'Release or draft already exists; no overwrite.' }
    $existing=& git ls-remote --exit-code --tags origin "refs/tags/$tag"
    if ($LASTEXITCODE -eq 0) { throw 'Release tag already exists; no overwrite.' }
    if ($LASTEXITCODE -ne 2) { throw 'Unable to verify tag availability.' }
    $args=@('release','create',$tag,'--repo',$Repository,'--target',$Commit,'--title',"HDMI ARC Surround $Version",
        '--notes-file',$Notes,'--draft','--prerelease','--latest=false')
    foreach ($asset in $Assets) { $args+= (Join-Path $Directory $asset.name) }
    [void](Invoke-ReleaseGh $args)
    $draft=@(Get-RemoteRelease $Repository $tag)
    if ($draft.Count -ne 1) { throw 'Created draft not found; inspect manually.' }
    Assert-RemoteReleaseAssets $draft[0] $Assets $tag $Commit $true
    # If verification fails, leave the draft for inspection; no delete/retry.
    [void](Invoke-ReleaseGh @('release','edit',$tag,'--repo',$Repository,'--draft=false','--latest=false'))
    $published=@(Get-RemoteRelease $Repository $tag)
    if ($published.Count -ne 1) { throw 'Published release not found; inspect manually.' }
    Assert-RemoteReleaseAssets $published[0] $Assets $tag $Commit $false
    $ref=(Invoke-ReleaseGh @('api',"repos/$Repository/git/ref/tags/$tag")) -join [char]10 | ConvertFrom-Json
    if ($ref.ref -cne "refs/tags/$tag" -or $ref.object.type -cne 'commit' -or $ref.object.sha -cne $Commit) {
        throw 'Published tag does not match approved commit; inspect manually.'
    }
    Write-Host "PASS published immutable release $tag, all assets and tag verified"
}

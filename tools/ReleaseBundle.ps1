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
function New-ReleaseDraft([string]$Repository,[string]$Tag,[string]$Commit,[string]$Notes) {
    $body=[ordered]@{tag_name=$Tag;target_commitish=$Commit;name=("HDMI ARC Surround "+$Tag.Substring(1));body=[IO.File]::ReadAllText($Notes);draft=$true;prerelease=$true;make_latest='false'}
    $temp=Join-Path ([IO.Path]::GetTempPath()) ('hdmi-release-request-'+[guid]::NewGuid().ToString('N')+'.json')
    try {
        [IO.File]::WriteAllText($temp,($body | ConvertTo-Json -Depth 4 -Compress),[Text.UTF8Encoding]::new($false))
        (Invoke-ReleaseGh @('api','--method','POST',"repos/$Repository/releases",'--input',$temp)) -join [char]10 | ConvertFrom-Json -ErrorAction Stop
    } finally { if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Force } }
}
function Send-ReleaseAsset([string]$Repository,[long]$ReleaseId,[string]$Directory,$Asset) {
    # Only the fixed GitHub uploads origin receives the workflow token.
    if ($Repository -cne 'SVTagan/hdmi-arc-surround' -or -not $env:GH_TOKEN -or $ReleaseId -lt 1 -or $Asset.name -cnotmatch '^[A-Za-z0-9_.-]+\z') { throw 'Invalid release upload identity.' }
    $url="https://uploads.github.com/repos/$Repository/releases/$ReleaseId/assets?name="+[uri]::EscapeDataString($Asset.name)
    $headers=@{Authorization=('Bearer '+$env:GH_TOKEN);Accept='application/vnd.github+json';'X-GitHub-Api-Version'='2022-11-28'}
    [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
    $reply=Invoke-WebRequest -UseBasicParsing -Method Post -Uri $url -Headers $headers -ContentType 'application/octet-stream' -InFile (Join-Path $Directory $Asset.name) -MaximumRedirection 0 -TimeoutSec 90 -ErrorAction Stop
    if ([int]$reply.StatusCode -ne 201) { throw 'Release asset upload failed.' }
    $reply.Content | ConvertFrom-Json -ErrorAction Stop
}
function Wait-VerifiedRelease([string]$Repository,[long]$Id,$Assets,[string]$Tag,[string]$Commit,[bool]$Draft) {
    # GET only: bounded read-after-write retries, no repeated POST/PATCH/upload.
    for ($attempt=0;$attempt -lt 5;$attempt++) {
        try {
            $release=(Invoke-ReleaseGh @('api',"repos/$Repository/releases/$Id")) -join [char]10 | ConvertFrom-Json -ErrorAction Stop
            if ($release.id -ne $Id) { throw 'Remote release ID mismatch.' }
            Assert-RemoteReleaseAssets $release $Assets $Tag $Commit $Draft
            return $release
        } catch {
            if ($attempt -eq 4) { throw "Release $Id verification failed; inspect manually. $($_.Exception.Message)" }
            Start-Sleep -Seconds 2
        }
    }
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
    $draft=New-ReleaseDraft $Repository $tag $Commit $Notes
    if (($draft.id -isnot [int] -and $draft.id -isnot [long]) -or $draft.id -lt 1) { throw 'Draft ID unavailable; inspect manually.' }
    $id=[long]$draft.id
    Write-Host "Created draft ID $id"
    Assert-RemoteReleaseAssets $draft @() $tag $Commit $true
    foreach ($asset in $Assets) {
        $uploaded=Send-ReleaseAsset $Repository $id $Directory $asset
        if ($uploaded.name -cne $asset.name -or $uploaded.state -cne 'uploaded' -or
            $uploaded.size -ne $asset.size -or $uploaded.digest -cne $asset.digest) {
            throw "Uploaded asset mismatch: $($asset.name); draft $id retained."
        }
    }
    [void](Wait-VerifiedRelease $Repository $id $Assets $tag $Commit $true)
    # Mutate only the exact verified release ID. A failure leaves it for inspection.
    [void](Invoke-ReleaseGh @('api','--method','PATCH',"repos/$Repository/releases/$id",'-F','draft=false','-f','make_latest=false'))
    [void](Wait-VerifiedRelease $Repository $id $Assets $tag $Commit $false)
    $ref=(Invoke-ReleaseGh @('api',"repos/$Repository/git/ref/tags/$tag")) -join [char]10 | ConvertFrom-Json
    if ($ref.ref -cne "refs/tags/$tag" -or $ref.object.type -cne 'commit' -or $ref.object.sha -cne $Commit) {
        throw 'Published tag does not match approved commit; inspect manually.'
    }
    Write-Host "PASS published immutable release $tag, all assets and tag verified"
}

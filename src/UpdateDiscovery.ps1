# SPDX-License-Identifier: GPL-3.0-only
# Update protocol 1: discovery and planning only. No installation writes.

function Assert-UpdateHttpUri {
    param([uri]$Uri,[switch]$Asset,[switch]$Payload)
    $hosts=if ($Payload) { @('raw.githubusercontent.com') } elseif ($Asset) { @('github.com','release-assets.githubusercontent.com','objects.githubusercontent.com') } else { @('api.github.com') }
    if (-not $Uri.IsAbsoluteUri -or $Uri.Scheme -cne 'https' -or $Uri.Port -ne 443 -or
        $Uri.UserInfo -or $Uri.Fragment -or $Uri.Host -cnotin $hosts) { throw 'Unexpected update URL.' }
}

function Invoke-UpdateHttp {
    param([uri]$Uri,[int]$MaxBytes,[switch]$Asset,[switch]$Payload)
    if ($MaxBytes -lt 1 -or $MaxBytes -gt 4MB) { throw 'Invalid response limit.' }
    $clock=[Diagnostics.Stopwatch]::StartNew()
    for ($i=0;$i -lt 4;$i++) {
        Assert-UpdateHttpUri $Uri -Asset:$Asset -Payload:$Payload
        $request=[Net.HttpWebRequest][Net.WebRequest]::Create($Uri)
        $request.Method='GET'; $request.AllowAutoRedirect=$false
        $request.Timeout=15000; $request.ReadWriteTimeout=10000
        $request.UserAgent='HDMI-ARC-Surround/1'
        $request.UseDefaultCredentials=$false
        $request.AutomaticDecompression=[Net.DecompressionMethods]::None
        if (-not $Asset -and -not $Payload) {
            $request.Accept='application/vnd.github+json'
            $request.Headers['X-GitHub-Api-Version']='2022-11-28'
        }
        try { $response=[Net.HttpWebResponse]$request.GetResponse() }
        catch [Net.WebException] {
            $err=$_.Exception.Response
            if ($err) {
                try { throw "GitHub request failed (HTTP $([int]$err.StatusCode))." }
                finally { $err.Dispose() }
            }
            throw "GitHub request failed ($($_.Exception.Status))."
        }
        try {
            if ([int]$response.StatusCode -in @(301,302,303,307,308)) {
                if (-not $Asset -or -not $response.Headers['Location'] -or $clock.ElapsedMilliseconds -gt 30000) { throw 'Unexpected update redirect.' }
                $Uri=[uri]::new($Uri,$response.Headers['Location'])
                # Asset downloads may redirect to GitHub's CDN, never to other origins.
                if ($Uri.Host -cnotin @('release-assets.githubusercontent.com','objects.githubusercontent.com')) { throw 'Unexpected asset redirect host.' }
                continue
            }
            if ([int]$response.StatusCode -ne 200 -or $response.ContentLength -gt $MaxBytes -or
                ($response.ContentEncoding -and $response.ContentEncoding -cne 'identity')) { throw 'Invalid update response.' }
            $stream=$response.GetResponseStream()
            $memory=New-Object IO.MemoryStream
            try {
                $buffer=New-Object byte[] 8192
                while (($n=$stream.Read($buffer,0,$buffer.Length)) -gt 0) {
                    if ($memory.Length+$n -gt $MaxBytes -or $clock.ElapsedMilliseconds -gt 30000) { throw 'Update response limit exceeded.' }
                    $memory.Write($buffer,0,$n)
                }
                if ($response.ContentLength -ge 0 -and $memory.Length -ne $response.ContentLength) { throw 'Incomplete update response.' }
                return [pscustomobject]@{Bytes=$memory.ToArray()}
            } finally { $memory.Dispose(); $stream.Dispose() }
        } finally { $response.Dispose() }
    }
    throw 'Too many update redirects.'
}

function Get-UpdateApiJson {
    param([string]$Path,[switch]$Array)
    # Callers construct only fixed API paths from validated version/SHA.
    $uri=[uri]("https://api.github.com/repos/SVTagan/hdmi-arc-surround/"+$Path)
    $response=Invoke-UpdateHttp $uri 4MB
    $text=[Text.UTF8Encoding]::new($false,$true).GetString($response.Bytes).Trim()
    if (($Array -and -not $text.StartsWith('[')) -or (-not $Array -and -not $text.StartsWith('{'))) { throw 'Unexpected GitHub JSON response.' }
    $parsed=ConvertFrom-Json -InputObject $text -ErrorAction Stop
    if ($Array) {
        if ($null -ne $parsed) { foreach ($item in @($parsed)) { $item } }
    } else {
        if ($parsed -isnot [pscustomobject]) { throw 'Invalid GitHub object.' }
        $parsed
    }
}

function Get-UpdateReleaseList {
    for ($page=1;$page -le 5;$page++) {
        $items=@(Get-UpdateApiJson "releases?per_page=100&page=$page" -Array)
        if ($items.Count -gt 100) { throw 'Invalid release page.' }
        foreach ($item in $items) { $item }
        if ($items.Count -lt 100) { return }
    }
    throw 'Release pagination limit reached.'
}

function Select-UpdateRelease {
    param([AllowEmptyCollection()][object[]]$Releases,[string]$CurrentVersion)
    $current=Get-UpdateVersion $CurrentVersion
    $seen=@{}; $best=$null; $bestVersion=$current
    foreach ($r in $Releases) {
        if ($r.tag_name -isnot [string] -or $r.tag_name -cnotmatch '^v(0\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8}))\z') { continue }
        $version=Get-UpdateVersion $Matches[1]
        if ($r.draft -isnot [bool] -or $r.prerelease -isnot [bool]) { throw 'Invalid release flags.' }
        if ($r.draft) { continue }
        if (-not $r.published_at -or $seen.ContainsKey($r.tag_name)) { throw 'Ambiguous or unpublished release.' }
        $seen[$r.tag_name]=$true
        if ($version -gt $bestVersion) { $best=$r; $bestVersion=$version }
    }
    $best
}

function Resolve-UpdateTagCommit {
    param([string]$Version)
    [void](Get-UpdateVersion $Version)
    $ref=Get-UpdateApiJson "git/ref/tags/v$Version"
    if ($ref.ref -cne "refs/tags/v$Version") { throw 'Release tag identity mismatch.' }
    $object=$ref.object
    for ($i=0;$i -lt 5;$i++) {
        if ($object.sha -isnot [string] -or $object.sha -cnotmatch '^[0-9a-f]{40}\z') { throw 'Invalid tag object SHA.' }
        if ($object.type -ceq 'commit') { return $object.sha }
        if ($object.type -cne 'tag') { throw 'Release tag does not reference a commit.' }
        $tag=Get-UpdateApiJson ("git/tags/"+$object.sha)
        if ($tag.sha -cne $object.sha) { throw 'Annotated tag identity mismatch.' }
        $object=$tag.object
    }
    throw 'Release tag resolution limit reached.'
}

function Read-UpdateReleaseManifest {
    param($Release)
    if ($Release.tag_name -isnot [string] -or -not $Release.tag_name.StartsWith('v')) { throw 'Invalid release tag.' }
    $version=$Release.tag_name.Substring(1)
    [void](Get-UpdateVersion $version)
    if ($Release.draft -isnot [bool] -or $Release.draft -or -not $Release.published_at -or
        $Release.immutable -isnot [bool] -or -not $Release.immutable) { throw 'Published immutable release required.' }
    $assets=@($Release.assets | Where-Object { $_.name -ceq 'update-manifest.json' })
    if ($assets.Count -ne 1) { throw 'Release update manifest missing or ambiguous.' }
    $asset=$assets[0]
    if ($asset.state -cne 'uploaded' -or ($asset.size -isnot [int] -and $asset.size -isnot [long]) -or
        $asset.size -lt 1 -or $asset.size -gt 128KB -or $asset.digest -isnot [string] -or
        $asset.digest -cnotmatch '^sha256:[0-9a-f]{64}\z') { throw 'Invalid update asset metadata.' }
    $uri=[uri]"https://github.com/SVTagan/hdmi-arc-surround/releases/download/v$version/update-manifest.json"
    $response=Invoke-UpdateHttp $uri 128KB -Asset
    if ($response.Bytes.Length -ne $asset.size -or (Get-UpdateSha256 $response.Bytes) -cne $asset.digest.Substring(7)) { throw 'Update manifest asset digest mismatch.' }
    $manifest=ConvertFrom-UpdateManifestBytes $response.Bytes
    if ($manifest.version -cne $version -or $manifest.commit -cne (Resolve-UpdateTagCommit $version)) { throw 'Update manifest release identity mismatch.' }
    $manifest
}

function Get-UpdatePayloadUri {
    param([string]$Commit,[string]$Path)
    if ($Commit -cnotmatch '^[0-9a-f]{40}\z' -or -not (Test-UpdatePath $Path)) { throw 'Invalid payload identity.' }
    [uri]"https://raw.githubusercontent.com/SVTagan/hdmi-arc-surround/$Commit/$Path"
}

# Read only. Refuse traversal through reparse points, containers at file
# positions, inaccessible paths, or files outside the explicit update scope.
function Get-UpdateLocalItem {
    param([string]$Root,[string]$Path)
    if ($Path -cne '.installed-files' -and -not (Test-UpdatePath $Path)) { throw 'Invalid local update path.' }
    $parts=$Path.Split('/')
    $current=$Root
    for ($i=0;$i -lt $parts.Length;$i++) {
        $current=Join-Path $current $parts[$i]
        try { $item=Get-Item -LiteralPath $current -Force -ErrorAction Stop }
        catch [System.Management.Automation.ItemNotFoundException] { return }
        if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $item.Name -cne $parts[$i] -or
            ($i -lt $parts.Length-1 -and -not $item.PSIsContainer) -or
            ($i -eq $parts.Length-1 -and $item.PSIsContainer)) { throw "Unexpected local update path: $Path" }
    }
    $item
}

function Get-UpdateFilePlan {
    param([string]$Root,$Previous,$Target)
    Assert-UpdateManifest $Previous
    Assert-UpdateManifest $Target
    if ((Get-UpdateVersion $Target.version) -le (Get-UpdateVersion $Previous.version)) { throw 'Update must advance the installed version.' }
    $Root=Assert-SupportedInstallationPath $Root
    Assert-LocalInstallation $Root
    $meta=Get-UpdateLocalItem $Root '.installed-files'
    if (-not $meta -or $meta.Length -gt 64KB) { throw 'Installation file list missing or invalid.' }
    $owned=@{}
    foreach ($line in [IO.File]::ReadAllLines($meta.FullName)) {
        if (-not $line -or $owned.ContainsKey($line)) { throw 'Ambiguous installation file list.' }
        $owned[$line]=$line
    }
    $old=@{}; $new=@{}
    foreach ($f in $Previous.files) {
        $p=$f.path.Replace('/','\')
        if (-not $owned.ContainsKey($p) -or $owned[$p] -cne $p) { throw "Unconfirmed installed file: $($f.path)" }
        if ($p.Contains('\') -and -not $owned.ContainsKey($p.Split('\')[0])) { throw 'Unconfirmed installed directory.' }
        $old[$f.path]=$f
    }
    foreach ($f in $Target.files) {
        if ($old.ContainsKey($f.path) -and $old[$f.path].path -cne $f.path) { throw 'Case-only path changes are not supported.' }
        $new[$f.path]=$f
    }
    $versionItem=Get-UpdateLocalItem $Root 'VERSION'
    if (-not $versionItem -or $versionItem.Length -ne $old['VERSION'].size -or
        (Get-FileHash -LiteralPath $versionItem.FullName -Algorithm SHA256).Hash -ine $old['VERSION'].sha256) { throw 'Installed VERSION does not match the published baseline.' }
    $changes=@(); $bytes=0L
    foreach ($f in $Target.files) {
        $item=Get-UpdateLocalItem $Root $f.path
        $prior=$old[$f.path]
        $action='Keep'; $reason=''
        if ($f.path.Contains('/')) {
            $dir=$f.path.Split('/')[0]
            if (-not $owned.ContainsKey($dir) -and (Test-Path -LiteralPath (Join-Path $Root $dir))) {
                $action='Conflict'; $reason='UnownedDirectory'
            }
        }
        if ($action -ne 'Conflict') {
            if (-not $item) { $action='Add' }
            elseif (-not $prior) { $action='Conflict'; $reason='UnownedFile' }
            elseif ($item.Length -gt 2MB) { $action='Conflict'; $reason='LocalModification' }
            else {
                $hash=(Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
                if ($hash -ceq $f.sha256 -and $item.Length -eq $f.size) {}
                elseif ($hash -ceq $prior.sha256 -and $item.Length -eq $prior.size) { $action='Replace' }
                else { $action='Conflict'; $reason='LocalModification' }
            }
        }
        if ($action -in @('Add','Replace')) { $bytes+=$f.size }
        $changes+=[pscustomobject]@{Path=$f.path;Action=$action;Reason=$reason;Size=$f.size;Sha256=$f.sha256}
    }
    foreach ($f in $Previous.files) {
        if ($new.ContainsKey($f.path)) { continue }
        $item=Get-UpdateLocalItem $Root $f.path
        $reason=''
        if (-not $item) { $action='Forget' }
        elseif ($item.Length -eq $f.size -and (Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash -ieq $f.sha256) { $action='Remove' }
        else { $action='Conflict'; $reason='LocalModification' }
        $changes+=[pscustomobject]@{Path=$f.path;Action=$action;Reason=$reason;Size=0;Sha256=$f.sha256}
    }
    [pscustomobject]@{
        CurrentVersion=$Previous.version; TargetVersion=$Target.version; Commit=$Target.commit
        State=$(if (@($changes | Where-Object Action -eq 'Conflict').Count) {'Conflict'} else {'Ready'})
        Files=$changes; DownloadBytes=$bytes
    }
}

function Get-UpdateCheck {
    param([string]$Root)
    $Root=Assert-SupportedInstallationPath $Root
    Assert-LocalInstallation $Root
    $item=Get-UpdateLocalItem $Root 'VERSION'
    if (-not $item -or $item.Length -gt 32) { throw 'Installed VERSION missing or invalid.' }
    $current=[IO.File]::ReadAllText($item.FullName).Trim()
    [void](Get-UpdateVersion $current)
    $releases=@(Get-UpdateReleaseList)
    $target=Select-UpdateRelease $releases $current
    $baseline=@($releases | Where-Object { $_.tag_name -ceq "v$current" -and $_.draft -eq $false })
    if ($baseline.Count -ne 1) { throw 'Published installed-version baseline unavailable.' }
    if (-not $target) {
        # An empty/missing or legacy baseline is not evidence that we are current.
        $previous=Read-UpdateReleaseManifest $baseline[0]
        $versionFile=$previous.files | Where-Object path -CEQ 'VERSION'
        if ($item.Length -ne $versionFile.size -or
            (Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash -ine $versionFile.sha256) {
            throw 'Installed VERSION does not match the published baseline.'
        }
        return [pscustomobject]@{State='NoUpdate';CurrentVersion=$current}
    }
    $previous=Read-UpdateReleaseManifest $baseline[0]
    $manifest=Read-UpdateReleaseManifest $target
    $plan=Get-UpdateFilePlan $Root $previous $manifest
    $plan | Add-Member -NotePropertyName PreviousManifest -NotePropertyValue $previous
    $plan | Add-Member -NotePropertyName TargetManifest -NotePropertyValue $manifest
    $plan | Add-Member -NotePropertyName Prerelease -NotePropertyValue ([bool]$target.prerelease)
    $plan
}

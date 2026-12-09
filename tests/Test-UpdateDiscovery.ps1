# SPDX-License-Identifier: GPL-3.0-only
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
foreach ($name in @('LocalPackage','Encoder','VbCableSetup','UpdateManifest','UpdateDiscovery')) { . (Join-Path $root ('src\'+$name+'.ps1')) }
function Assert-Equal($Name,$Actual,$Expected) {
    if ($Actual -cne $Expected) { throw "$Name failed: $Actual != $Expected" }
    Write-Host "PASS $Name"
}
function Assert-Rejected($Name,[scriptblock]$Body) {
    $rejected=$false
    try { & $Body | Out-Null } catch { $rejected=$true }
    Assert-Equal $Name $rejected $true
}
function New-TestManifest([string]$Version,[string]$Commit,[hashtable]$Extra) {
    $content=@{}
    foreach ($path in (Get-UpdateRootFiles)) { $content[$path]='fixture' }
    $content['VERSION']=$Version+[char]10
    foreach ($key in $Extra.Keys) { $content[$key]=$Extra[$key] }
    $paths=[string[]]@($content.Keys); [Array]::Sort($paths,[StringComparer]::Ordinal)
    $files=@(foreach ($path in $paths) {
        $bytes=[Text.Encoding]::UTF8.GetBytes($content[$path])
        [pscustomobject]@{path=$path;size=$bytes.Length;sha256=(Get-UpdateSha256 $bytes)}
    })
    [pscustomobject]@{schema=1;version=$Version;commit=$Commit;compatibility=[pscustomobject](Get-UpdateCompatibility);files=$files}
}
function New-TestRelease($Manifest,[bool]$Draft=$false,[bool]$Immutable=$true) {
    $bytes=[Text.Encoding]::UTF8.GetBytes((ConvertTo-UpdateManifestText $Manifest))
    [pscustomobject]@{tag_name=('v'+$Manifest.version);draft=$Draft;immutable=$Immutable;prerelease=$true;published_at='2026-12-10T00:00:00Z';assets=@([pscustomobject]@{name='update-manifest.json';state='uploaded';size=$bytes.Length;digest=('sha256:'+(Get-UpdateSha256 $bytes))})}
}
$old=New-TestManifest '0.1.2' ('a'*40) @{'src/keep.ps1'='same';'src/change.ps1'='before';'src/remove.ps1'='old';'src/restore.ps1'='missing'}
$new=New-TestManifest '0.1.10' ('b'*40) @{'src/keep.ps1'='same';'src/change.ps1'='after';'src/new.ps1'='added';'src/restore.ps1'='missing'}
$rOld=New-TestRelease $old
$rNew=New-TestRelease $new
$rDraft=New-TestRelease (New-TestManifest '0.2.0' ('c'*40) @{}) $true
Assert-Equal 'newest numeric prerelease selected' (Select-UpdateRelease @($rNew,$rDraft,$rOld) '0.1.2').tag_name 'v0.1.10'
Assert-Equal 'no automatic downgrade' ($null -eq (Select-UpdateRelease @($rOld) '0.1.10')) $true
Assert-Rejected 'duplicate published release refused' { Select-UpdateRelease @($rNew,$rNew) '0.1.2' }
Assert-Equal 'payload pinned to SHA' (Get-UpdatePayloadUri $new.commit 'src/change.ps1').AbsoluteUri ('https://raw.githubusercontent.com/SVTagan/hdmi-arc-surround/'+$new.commit+'/src/change.ps1')
Assert-Rejected 'payload cannot use main' { Get-UpdatePayloadUri main 'src/change.ps1' }
Assert-Rejected 'payload cannot read config' { Get-UpdatePayloadUri $new.commit 'config.json' }
foreach ($url in @('http://api.github.com/','https://api.github.com:444/','https://evil.example/','https://user@api.github.com/','https://api.github.com/#fragment')) {
    Assert-Rejected "transport rejects $url" { Assert-UpdateHttpUri ([uri]$url) }
}
Assert-UpdateHttpUri ([uri]'https://release-assets.githubusercontent.com/example') -Asset
Write-Host 'PASS fixed GitHub asset CDN accepted'

# Deterministic API/asset fixtures; no real release or Internet access needed.
$script:requests=@()
$script:assetBad=$false
$script:tagBad=$false
$script:httpFail=$false
$script:annotated=$true
$script:onlyCurrent=$false
function Invoke-UpdateHttp($Uri,$MaxBytes,[switch]$Asset) {
    $script:requests+= $Uri.AbsoluteUri
    if ($script:httpFail) { throw 'GitHub request failed (HTTP 429).' }
    $path=$Uri.AbsolutePath
    if ($Asset) {
        $m=if ($path -match '/v0\.1\.2/') {$old} else {$new}
        $bytes=[Text.Encoding]::UTF8.GetBytes((ConvertTo-UpdateManifestText $m))
        if ($script:assetBad) { $bytes[0]=0 }
        return [pscustomobject]@{Bytes=$bytes}
    }
    if ($path -like '*/releases') { $items=if ($script:onlyCurrent) { @($rOld) } else { @($rOld,$rNew,$rDraft) }; $body=ConvertTo-Json -InputObject @($items) -Depth 8 -Compress }
    elseif ($path -like '*/git/ref/tags/v0.1.2') {
        $body=@{ref='refs/tags/v0.1.2';object=@{type='commit';sha=$old.commit}} | ConvertTo-Json -Depth 4 -Compress
    }
    elseif ($path -like '*/git/ref/tags/v0.1.10') {
        $obj=if ($script:tagBad) {@{type='commit';sha=('d'*40)}} elseif ($script:annotated) {@{type='tag';sha=('e'*40)}} else {@{type='commit';sha=$new.commit}}
        $body=@{ref='refs/tags/v0.1.10';object=$obj} | ConvertTo-Json -Depth 4 -Compress
    }
    elseif ($path -like ('*/git/tags/'+('e'*40))) { $body=@{sha=('e'*40);object=@{type='commit';sha=$new.commit}} | ConvertTo-Json -Depth 4 -Compress }
    else { throw "Unexpected fixture request: $path" }
    [pscustomobject]@{Bytes=[Text.Encoding]::UTF8.GetBytes($body)}
}
Assert-Equal 'release list includes prereleases' @(Get-UpdateReleaseList).Count 3
Assert-Equal 'annotated tag resolves' (Read-UpdateReleaseManifest $rNew).commit $new.commit
$script:annotated=$false
Assert-Equal 'lightweight tag resolves' (Read-UpdateReleaseManifest $rNew).commit $new.commit
$script:assetBad=$true
Assert-Rejected 'corrupt asset digest refused' { Read-UpdateReleaseManifest $rNew }
$script:assetBad=$false
$script:tagBad=$true
Assert-Rejected 'manifest commit mismatch refused' { Read-UpdateReleaseManifest $rNew }
$script:tagBad=$false
$rNew.immutable=$false
Assert-Rejected 'mutable target refused' { Read-UpdateReleaseManifest $rNew }
$rNew.immutable=$true
$asset=$rNew.assets
$rNew.assets=@()
Assert-Rejected 'no manifest refused' { Read-UpdateReleaseManifest $rNew }
$rNew.assets=$asset

$base=Join-Path ([IO.Path]::GetTempPath()) ('hdmi-plan-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory((Join-Path $base 'src'))
try {
    foreach ($p in (Get-UpdateRootFiles)) {
        $value=if ($p -ceq 'VERSION') {$old.version+[char]10} else {'fixture'}
        [IO.File]::WriteAllText((Join-Path $base $p),$value)
    }
    foreach ($row in @(@('keep','same'),@('change','before'),@('remove','old'))) {
        [IO.File]::WriteAllText((Join-Path $base ('src\'+$row[0]+'.ps1')),$row[1])
    }
    [IO.File]::WriteAllText((Join-Path $base '.hdmi-arc-install'),'HDMI-ARC-SURROUND-LOCAL-1')
    [IO.File]::WriteAllLines((Join-Path $base '.installed-files'),[string[]](@($old.files | ForEach-Object {$_.path.Replace('/','\')})+@('src','.hdmi-arc-install','.language')))
    [IO.File]::WriteAllText((Join-Path $base 'config.json'),'unchanged user data')
    $before=@(Get-ChildItem -LiteralPath $base -File -Recurse -Force | ForEach-Object {"$($_.FullName):$((Get-FileHash -LiteralPath $_.FullName).Hash)"} | Sort-Object)
    $plan=Get-UpdateCheck $base
    Assert-Equal 'read-only check ready' $plan.State Ready
    Assert-Equal 'skipped versions supported' $plan.TargetVersion '0.1.10'
    foreach ($case in @(@('src/keep.ps1','Keep'),@('src/change.ps1','Replace'),@('src/remove.ps1','Remove'),@('src/new.ps1','Add'),@('src/restore.ps1','Add'),@('VERSION','Replace'))) {
        Assert-Equal "plan $($case[0])" ($plan.Files | Where-Object Path -CEQ $case[0]).Action $case[1]
    }
    $expected=($new.files | Where-Object { $_.path -cin @('src/change.ps1','src/new.ps1','src/restore.ps1','VERSION') } | Measure-Object size -Sum).Sum
    Assert-Equal 'download bytes only changed and missing' $plan.DownloadBytes $expected
    $after=@(Get-ChildItem -LiteralPath $base -File -Recurse -Force | ForEach-Object {"$($_.FullName):$((Get-FileHash -LiteralPath $_.FullName).Hash)"} | Sort-Object)
    Assert-Equal 'no installation file writes' (($before -join '|') -ceq ($after -join '|')) $true
    $script:onlyCurrent=$true
    Assert-Equal 'verified current version reports no update' (Get-UpdateCheck $base).State NoUpdate
    [IO.File]::WriteAllText((Join-Path $base 'VERSION'),$old.version)
    Assert-Rejected 'damaged VERSION not reported as current' { Get-UpdateCheck $base }
    [IO.File]::WriteAllText((Join-Path $base 'VERSION'),($old.version+[char]10))
    $script:onlyCurrent=$false
    [IO.File]::WriteAllText((Join-Path $base 'src\change.ps1'),'local edit')
    [IO.File]::WriteAllText((Join-Path $base 'src\new.ps1'),'foreign file')
    [IO.File]::WriteAllText((Join-Path $base 'src\remove.ps1'),'local edit')
    $plan=Get-UpdateFilePlan $base $old $new
    Assert-Equal 'conflicts block plan' $plan.State Conflict
    Assert-Equal 'local modifications not silently overwritten' ($plan.Files | Where-Object Path -CEQ 'src/change.ps1').Reason LocalModification
    Assert-Equal 'foreign file not claimed' ($plan.Files | Where-Object Path -CEQ 'src/new.ps1').Reason UnownedFile
    Assert-Equal 'modified removed file not deleted' ($plan.Files | Where-Object Path -CEQ 'src/remove.ps1').Action Conflict
    $script:httpFail=$true
    Assert-Rejected 'HTTP 429 not reported as no update' { Get-UpdateCheck $base }
    $script:httpFail=$false
    Assert-Rejected 'downgrade plan refused' { Get-UpdateFilePlan $base $new $old }
    [IO.File]::WriteAllText((Join-Path $base 'VERSION'),'0.1.9')
    Assert-Rejected 'mismatched installed baseline refused' { Get-UpdateFilePlan $base $old $new }
} finally { Remove-Item -LiteralPath $base -Recurse -Force }

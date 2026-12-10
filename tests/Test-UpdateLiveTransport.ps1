# SPDX-License-Identifier: GPL-3.0-only
# Public read-only smoke test. Never publishes a release or sends a token.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
foreach ($name in @('LocalPackage','Encoder','VbCableSetup','UpdateManifest','UpdateDiscovery')) {
    . (Join-Path $root ('src\'+$name+'.ps1'))
}
$releases=@(Get-UpdateReleaseList)
$release=@($releases | Where-Object tag_name -CEQ 'v0.1.1')
if ($release.Count -ne 1 -or $release[0].draft -or -not $release[0].published_at) { throw 'Published legacy test baseline unavailable.' }
Write-Host 'PASS live public release listing'
$commit=Resolve-UpdateTagCommit '0.1.1'
if ($commit -cne 'ae4639eb7a9c584e6d6d6e0225f94c2b0ff205b4') { throw 'Legacy release tag changed.' }
Write-Host 'PASS live tag resolves to pinned commit'
$asset=@($release[0].assets | Where-Object name -CEQ 'SHA256SUMS.txt')
if ($asset.Count -ne 1 -or $asset[0].state -cne 'uploaded' -or $asset[0].digest -cnotmatch '^sha256:[0-9a-f]{64}\z') { throw 'Legacy checksum asset unavailable.' }
$reply=Invoke-UpdateHttp ([uri]'https://github.com/SVTagan/hdmi-arc-surround/releases/download/v0.1.1/SHA256SUMS.txt') 1024 -Asset
if ($reply.Bytes.Length -ne $asset[0].size -or (Get-UpdateSha256 $reply.Bytes) -cne $asset[0].digest.Substring(7)) { throw 'Live asset mismatch.' }
Write-Host 'PASS live asset CDN download and API digest'
$reply=Invoke-UpdateHttp (Get-UpdatePayloadUri $commit 'VERSION') 32 -Payload
if ([Text.Encoding]::ASCII.GetString($reply.Bytes) -cne ('0.1.1'+[char]10)) { throw 'Live raw payload mismatch.' }
Write-Host 'PASS live commit-pinned raw payload'
$refused=$false
try { Read-UpdateReleaseManifest $release[0] | Out-Null } catch { $refused=$true }
if (-not $refused) { throw 'Legacy release must not be used as update baseline.' }
Write-Host 'PASS live legacy release refused for update'

# The first real immutable updater baseline is now available.
$baseline=@($releases | Where-Object tag_name -CEQ 'v0.1.2')
if ($baseline.Count -ne 1 -or -not $baseline[0].immutable) { throw 'Published immutable baseline unavailable.' }
$m=Read-UpdateReleaseManifest $baseline[0]
if ($m.version -cne '0.1.2' -or $m.commit -cne '260b0689374e263ccff23174a72d0759df7b33b8') { throw 'Immutable baseline identity mismatch.' }
Write-Host 'PASS live immutable manifest validated'
foreach ($path in @('Recover-Update.bat','src/UpdateGuard.ps1','tools/Recover-Update.ps1')) {
    $f=$m.files | Where-Object path -CEQ $path
    $item=Get-Item -LiteralPath (Join-Path $root $path)
    if (-not $f -or $item.Length -ne $f.size -or (Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash -ine $f.sha256) { throw "Stable recovery file differs from published baseline: $path" }
    Write-Host "PASS immutable baseline recovery file unchanged: $path"
}

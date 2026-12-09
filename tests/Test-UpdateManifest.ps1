# SPDX-License-Identifier: GPL-3.0-only
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
foreach ($name in @('LocalPackage','Encoder','VbCableSetup','UpdateManifest')) { . (Join-Path $root ('src\'+$name+'.ps1')) }
function Assert-Equal($Name,$Actual,$Expected) {
    if ($Actual -cne $Expected) { throw "$Name failed: $Actual != $Expected" }
    Write-Host "PASS $Name"
}
function Assert-Rejected($Name,[scriptblock]$Body) {
    $rejected=$false
    try { & $Body | Out-Null } catch { $rejected=$true }
    Assert-Equal $Name $rejected $true
}
foreach ($path in @('VERSION','src/TrayMenu.cs','tools/Start-Local.ps1','locales/ru.json','docs/USER-GUIDE.ru.md','assets/waveform.svg')) {
    Assert-Equal "allowed $path" (Test-UpdatePath $path) $true
}
foreach ($path in @('config.json','.installed-files','vendor/VBCABLE_Driver_Pack46.zip','runtime/encoder/engine.exe','../VERSION','src/../VERSION','src/a\b.ps1','src/a.ps1:evil','src/CON.ps1','src/LPT1.ps1','src/a..ps1','SRC/a.ps1','src/a.ps1.','src/a.dll','C:/src/a.ps1','//host/a.ps1','src/sub/a.ps1','src/a%20.ps1')) {
    Assert-Equal "rejected path $path" (Test-UpdatePath $path) $false
}
Assert-Equal 'numeric version ordering' ((Get-UpdateVersion '0.1.10') -gt (Get-UpdateVersion '0.1.2')) $true
foreach ($v in @('0.01.2','0.1.2-alpha','1.0.0','0.9999999999.1','0.1.2 ')) {
    Assert-Rejected "invalid version $v" { Get-UpdateVersion $v }
}
Add-Type -AssemblyName System.IO.Compression,System.IO.Compression.FileSystem
$base=Join-Path ([IO.Path]::GetTempPath()) ('hdmi-manifest-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($base)
try {
    $zipPath=Join-Path $base 'public.zip'
    $output=Join-Path $base 'update-manifest.json'
    $zip=[IO.Compression.ZipFile]::Open($zipPath,[IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($path in (Get-UpdateManagedPaths)) {
            [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip,(Join-Path $root $path),"HDMI-ARC-Surround/$path")
        }
        $entry=$zip.CreateEntry('HDMI-ARC-Surround/vendor/VBCABLE_Driver_Pack46.zip')
        $s=$entry.Open()
        try { $s.WriteByte(0) } finally { $s.Dispose() }
    } finally { $zip.Dispose() }
    $commit=& git -C $root rev-parse HEAD
    if ($LASTEXITCODE -ne 0) { throw 'Git HEAD unavailable.' }
    $report=& (Join-Path $root 'tools\New-UpdateManifest.ps1') -ZipPath $zipPath -Commit $commit -OutputPath $output
    $bytes=[IO.File]::ReadAllBytes($output)
    $m=ConvertFrom-UpdateManifestBytes $bytes
    Assert-Equal 'real ZIP manifest matches commit' $m.commit $commit
    Assert-Equal 'manifest includes all owned files' $m.files.Count @(Get-UpdateManagedPaths).Count
    Assert-Equal 'manifest excludes vendor/runtime' @($m.files | Where-Object { $_.path -match '^(vendor|runtime)/' }).Count 0
    Assert-Equal 'manifest digest matches report' (Get-UpdateSha256 $bytes) $report.Sha256
    $text=[Text.Encoding]::UTF8.GetString($bytes)
    Assert-Rejected 'manifest duplicate JSON key refused' { ConvertFrom-UpdateManifestBytes ([Text.Encoding]::UTF8.GetBytes($text.Replace('"schema":1','"schema":1,"schema":1'))) }
    Assert-Rejected 'manifest extra whitespace refused' { ConvertFrom-UpdateManifestBytes ([Text.Encoding]::UTF8.GetBytes($text+" ")) }
    Assert-Rejected 'manifest unknown schema refused' { ConvertFrom-UpdateManifestBytes ([Text.Encoding]::UTF8.GetBytes($text.Replace('"schema":1','"schema":2'))) }
    Assert-Rejected 'manifest compatibility mismatch refused' { ConvertFrom-UpdateManifestBytes ([Text.Encoding]::UTF8.GetBytes($text.Replace('"config_schema":1','"config_schema":2'))) }
    Assert-Rejected 'manifest protected path refused' { ConvertFrom-UpdateManifestBytes ([Text.Encoding]::UTF8.GetBytes($text.Replace('"path":"VERSION"','"path":"config.json"'))) }
    Assert-Rejected 'manifest malformed UTF8 refused' { ConvertFrom-UpdateManifestBytes ([byte[]]@(255,254,0)) }
    Assert-Rejected 'manifest too large refused' { ConvertFrom-UpdateManifestBytes (New-Object byte[] (128KB+1)) }
    Assert-Rejected 'existing output cannot be overwritten' { & (Join-Path $root 'tools\New-UpdateManifest.ps1') -ZipPath $zipPath -Commit $commit -OutputPath $output }
    $zip=[IO.Compression.ZipFile]::Open($zipPath,[IO.Compression.ZipArchiveMode]::Update)
    try {
        $entry=$zip.GetEntry('HDMI-ARC-Surround/VERSION')
        $entry.Delete()
        $entry=$zip.CreateEntry('HDMI-ARC-Surround/VERSION')
        $s=$entry.Open()
        try { $s.WriteByte(0) } finally { $s.Dispose() }
    } finally { $zip.Dispose() }
    $bad=Join-Path $base 'bad.json'
    Assert-Rejected 'ZIP differing from Git refused' { & (Join-Path $root 'tools\New-UpdateManifest.ps1') -ZipPath $zipPath -Commit $commit -OutputPath $bad }
    Assert-Equal 'no manifest for invalid ZIP' (Test-Path -LiteralPath $bad) $false
} finally { Remove-Item -LiteralPath $base -Recurse -Force }

# SPDX-License-Identifier: GPL-3.0-only
# CI preparation only; requires the original, pinned Pack46 in vendor.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$OutputDirectory,[Parameter(Mandatory)][string]$Commit)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
foreach ($name in @('LocalPackage','Encoder','VbCableSetup','UpdateManifest')) { . (Join-Path $root ('src\'+$name+'.ps1')) }
. (Join-Path $PSScriptRoot 'ReleaseBundle.ps1')
$version=[IO.File]::ReadAllText((Join-Path $root 'VERSION')).Trim()
[void](Get-UpdateVersion $version)
$head=& git -C $root rev-parse HEAD
if ($LASTEXITCODE -ne 0 -or $head -cne $Commit -or $Commit -cnotmatch '^[0-9a-f]{40}\z') { throw 'Release checkout identity mismatch.' }
if (Test-Path -LiteralPath $OutputDirectory) { throw 'Choose a new release output directory.' }
[void][IO.Directory]::CreateDirectory($OutputDirectory)
$names=@(Get-ReleaseAssetNames $version)
$zip=Join-Path $OutputDirectory $names[0]
& (Join-Path $PSHOME 'powershell.exe') -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'Build-LocalPackage.ps1') -PublicPackage -OutputPath $zip
if ($LASTEXITCODE -ne 0) { throw 'Public package build failed.' }
$report=& (Join-Path $PSScriptRoot 'New-UpdateManifest.ps1') -ZipPath $zip -Commit $Commit -OutputPath (Join-Path $OutputDirectory $names[1])
$assets=@(foreach ($name in $names[0..1]) {
    [pscustomobject]@{name=$name;digest=('sha256:'+(Get-FileHash -LiteralPath (Join-Path $OutputDirectory $name) -Algorithm SHA256).Hash.ToLowerInvariant())}
})
[IO.File]::WriteAllText((Join-Path $OutputDirectory $names[2]),(Get-ReleaseChecksumText $assets),[Text.Encoding]::ASCII)
$verified=@(Assert-ReleaseBundle $OutputDirectory $version $Commit)
Write-Host "PASS verified release bundle: $($report.Files) own files, $($report.Bytes) bytes"
$verified | Format-Table name,size,digest -AutoSize | Out-Host

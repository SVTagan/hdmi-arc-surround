# SPDX-License-Identifier: GPL-3.0-only
# Update protocol 1: strict, deterministic metadata; no network or installation writes.

function Get-UpdateRootFiles {
    @('Install.bat','Configure.bat','Start.bat','Uninstall.bat','Recover-Update.bat','LICENSE','NOTICE',
        'README.md','README.en.md','THIRD_PARTY_NOTICES.md','CHANGELOG.md','VERSION')
}

function Test-UpdatePath {
    param([string]$Path)
    if ($Path -cin (Get-UpdateRootFiles)) { return $true }
    if ($Path.Length -gt 160 -or $Path -cnotmatch '^(src|tools|locales|docs|assets)/([A-Za-z0-9][A-Za-z0-9_.-]*)\z') { return $false }
    $dir=$Matches[1]; $name=$Matches[2]
    if ($name.Contains('..') -or $name.EndsWith('.') -or
        ($name.Split('.')[0] -match '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$')) { return $false }
    switch ($dir) {
        'src' { return ($name -cmatch '\.(ps1|cs)\z') }
        'tools' { return ($name -cmatch '\.ps1\z') }
        'locales' { return ($name -cmatch '\.json\z') }
        'docs' { return ($name -cmatch '\.md\z') }
        'assets' { return ($name -cmatch '\.svg\z') }
    }
    return $false
}

function Get-UpdateManagedPaths {
    $paths=@()
    foreach ($name in (Get-LocalPackageFiles)) {
        if ($name -ceq 'vendor') { continue }
        if ($name -cin @('src','tools','locales','docs','assets')) {
            foreach ($child in (Get-LocalPackageChildFiles $name -PublicPackage)) { $paths+=("$name/$child") }
        } else { $paths+=$name }
    }
    $paths=[string[]]$paths
    [Array]::Sort($paths,[StringComparer]::Ordinal)
    foreach ($path in $paths) {
        if (-not (Test-UpdatePath $path)) { throw "Invalid managed path: $path" }
        $path
    }
}

function Get-UpdateVersion {
    param([string]$Text)
    if ($Text -cnotmatch '^0\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\z') { throw 'Unsupported update version.' }
    [version]$Text
}

function Get-UpdateSha256 {
    param([AllowEmptyCollection()][byte[]]$Bytes)
    $sha=[Security.Cryptography.SHA256]::Create()
    try { [BitConverter]::ToString($sha.ComputeHash($Bytes)).Replace('-','').ToLowerInvariant() }
    finally { $sha.Dispose() }
}

function Get-UpdateCompatibility {
    $encoder=Get-EncoderPackageSpec
    [ordered]@{
        platform='win-x64'; config_schema=1; updater_protocol=1
        vb_cable='Pack46'; vb_cable_sha256=(Get-VbCableArchiveSha256)
        encoder=$encoder.Version; encoder_sha256=$encoder.Sha256.ToLowerInvariant()
    }
}

function Assert-UpdateKeys {
    param($Object,[string[]]$Keys)
    if ($null -eq $Object -or $Object -isnot [pscustomobject]) { throw 'Invalid manifest object.' }
    $names=@($Object.PSObject.Properties.Name)
    if ($names.Count -ne $Keys.Count -or @($names | Where-Object { $_ -cnotin $Keys }).Count) {
        throw 'Unknown or missing manifest keys.'
    }
}

function Assert-UpdateManifest {
    param($Manifest)
    Assert-UpdateKeys $Manifest @('schema','version','commit','compatibility','files')
    if ($Manifest.schema -isnot [int] -or $Manifest.schema -ne 1 -or
        $Manifest.version -isnot [string] -or $Manifest.commit -isnot [string] -or
        $Manifest.commit -cnotmatch '^[0-9a-f]{40}\z') { throw 'Invalid manifest schema or identity.' }
    [void](Get-UpdateVersion $Manifest.version)
    $compat=Get-UpdateCompatibility
    Assert-UpdateKeys $Manifest.compatibility @($compat.Keys)
    foreach ($key in $compat.Keys) {
        $value=$Manifest.compatibility.$key
        if ($null -eq $value -or $value.GetType() -ne $compat[$key].GetType() -or $value -cne $compat[$key]) {
            throw "Incompatible update: $key"
        }
    }
    if ($Manifest.files -isnot [array] -or $Manifest.files.Count -lt 1 -or $Manifest.files.Count -gt 256) { throw 'Invalid manifest file count.' }
    $seen=@{}; $previous=$null; $total=0L
    foreach ($file in $Manifest.files) {
        Assert-UpdateKeys $file @('path','size','sha256')
        if ($file.path -isnot [string] -or -not (Test-UpdatePath $file.path) -or
            ($file.size -isnot [int] -and $file.size -isnot [long]) -or $file.size -lt 0 -or $file.size -gt 2MB -or
            $file.sha256 -isnot [string] -or $file.sha256 -cnotmatch '^[0-9a-f]{64}\z') { throw 'Invalid manifest file entry.' }
        if ($seen.ContainsKey($file.path) -or ($null -ne $previous -and [StringComparer]::Ordinal.Compare($previous,$file.path) -ge 0)) { throw 'Duplicate or unsorted manifest path.' }
        $seen[$file.path]=$file; $previous=$file.path
        $total+=$file.size
        if ($total -gt 16MB) { throw 'Manifest payload exceeds limit.' }
    }
    foreach ($path in (Get-UpdateRootFiles)) {
        if (-not $seen.ContainsKey($path)) { throw "Missing required manifest file: $path" }
    }
    $versionBytes=[Text.Encoding]::ASCII.GetBytes($Manifest.version+[char]10)
    if ($seen['VERSION'].size -ne $versionBytes.Length -or $seen['VERSION'].sha256 -cne (Get-UpdateSha256 $versionBytes)) { throw 'VERSION content mismatch.' }
}

function ConvertTo-UpdateManifestText {
    param($Manifest)
    Assert-UpdateManifest $Manifest
    $compat=[ordered]@{}
    foreach ($key in (Get-UpdateCompatibility).Keys) { $compat[$key]=$Manifest.compatibility.$key }
    $files=@(foreach ($f in $Manifest.files) { [ordered]@{path=$f.path;size=$f.size;sha256=$f.sha256} })
    [ordered]@{schema=1;version=$Manifest.version;commit=$Manifest.commit;compatibility=$compat;files=$files} |
        ConvertTo-Json -Depth 6 -Compress
}

function ConvertFrom-UpdateManifestBytes {
    param([AllowEmptyCollection()][byte[]]$Bytes)
    if (-not $Bytes -or $Bytes.Length -gt 128KB) { throw 'Invalid manifest length.' }
    $text=[Text.UTF8Encoding]::new($false,$true).GetString($Bytes)
    $manifest=ConvertFrom-Json -InputObject $text -ErrorAction Stop
    # Canonical compact JSON, UTF-8 without BOM/newline. Reconstructing the
    # exact schema rejects duplicate keys, alternate escapes and trailing data.
    if ((ConvertTo-UpdateManifestText $manifest) -cne $text) { throw 'Noncanonical manifest.' }
    $manifest
}

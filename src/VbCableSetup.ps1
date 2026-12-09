# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan

# Stage 1 only: the exact original package. No downloading. Silent flags are scoped to pinned Pack46.
function Get-VbCableArchiveSha256 {
    'bc44e8974191a5a2427d6c979e2dab08dbb09925f3f435dfa2f0ba3e45b6eb90'
}

function Assert-VbCableArchive {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw 'Pack46 archive not found.'
    }
    $hash = (Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash
    if ($hash -ne (Get-VbCableArchiveSha256)) {
        throw 'Pack46 SHA-256 mismatch.'
    }
}

function Test-VbCableSigner {
    param([string]$FileName, [string]$Status, [string]$Signer)
    if ($Status -ne 'Valid') { return $false }
    $vendor = 'BUREL VINCENT Entrepreneur individuel'
    $microsoft = 'Microsoft Windows Hardware Compatibility Publisher'
    switch ($FileName) {
        'VBCABLE_Setup_x64.exe' { return ($Signer -eq $vendor) }
        'vbaudio_cable64_win10.sys' { return ($Signer -eq $vendor -or $Signer -eq $microsoft) }
        'vbaudio_cable64_win10.cat' { return ($Signer -eq $microsoft) }
        default { return $false }
    }
}

function Assert-VbCableExtractedPackage {
    param([Parameter(Mandatory)][string]$Directory)
    foreach ($name in @('VBCABLE_Setup_x64.exe', 'vbaudio_cable64_win10.sys',
            'vbaudio_cable64_win10.cat')) {
        $path = Join-Path $Directory $name
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
            throw "Missing package file: $name"
        }
        $signature = Get-AuthenticodeSignature -LiteralPath $path -ErrorAction Stop
        $signer = if ($signature.SignerCertificate) {
            $signature.SignerCertificate.GetNameInfo(
                [System.Security.Cryptography.X509Certificates.X509NameType]::SimpleName, $false)
        } else { '' }
        if (-not (Test-VbCableSigner -FileName $name -Status ([string]$signature.Status) -Signer $signer)) {
            throw "Unexpected signature: $name ($($signature.Status), $signer)"
        }
    }
}

function Test-VbCableAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-VbCableSetupLanguage {
    param([string]$Language = 'auto', $GeoId = $null)
    if ($Language -in @('ru','en')) { return $Language }
    if ($GeoId -in @(29,137,203)) { return 'ru' }
    return 'en'
}

# Recheck all levels before offering the vendor installer; failure is never absence.
function Get-VbCableSetupDecision {
    param([switch]$IncludeDriverStore, $WarningMessages)
    $present = Get-VbCableMediaAssessment -Inventory @(Get-VbCableMediaInventory)
    if ($WarningMessages) {
        if ($present.Warnings -contains 'NonHealthyMatchingMedia') { Write-Warning $WarningMessages.WarnNonHealthy }
        if ($present.Warnings -contains 'IncompleteMediaInventory') { Write-Warning $WarningMessages.WarnIncomplete }
    }
    if ($present.State -ne 'NotPresent') {
        return Get-VbCableInstallAssessment -PresentMedia $present
    }
    if (-not $IncludeDriverStore) { return 'NeedInventory' }
    $registered = Get-VbCableMediaAssessment -Inventory @(Get-VbCableMediaInventory -IncludeNonPresent)
    $store = Get-VbCablePackageAssessment -Inventory @(Get-VbCablePackageInventory)
    return Get-VbCableInstallAssessment -PresentMedia $present -RegisteredMedia $registered -DriverStore $store
}

function Invoke-VbCableVendorSetup {
    param([Parameter(Mandatory)][string]$Directory, [ValidateSet('Silent','Gui')][string]$Mode = 'Silent')
    $path = Join-Path $Directory 'VBCABLE_Setup_x64.exe'
    if (-not (Test-VbCableAdministrator)) { throw 'Administrator rights required for Setup.' }
    Assert-VbCableExtractedPackage -Directory $Directory
    $start = @{ FilePath=$path; WorkingDirectory=$Directory; Wait=$true; PassThru=$true; ErrorAction='Stop' }
    if ($Mode -eq 'Silent') { $start.ArgumentList = @('-i','-h') }
    $process = Start-Process @start
    return $process.ExitCode
}


# Fresh installation only: stricter than the existing-driver skip path.
function Test-VbCableFreshInstallation {
    param($Present, $Registered, $Store)
    foreach ($media in @($Present, $Registered)) {
        if ($media.State -ne 'ReadyForEndpointCheck' -or
            $media.MatchingCount -ne 1 -or $media.HealthyCount -ne 1 -or
            $media.UnidentifiedCount -ne 0 -or @($media.Warnings).Count -ne 0 -or
            @($media.Devices).Count -ne 1 -or $media.Devices[0].Version -ne '3.5.2.0') { return $false }
    }
    return ($Present.Devices[0].InstanceId -eq $Registered.Devices[0].InstanceId -and
        $Store.State -eq 'Present' -and $Store.PackageCount -eq 1 -and
        $Store.UncertainCount -eq 0 -and @($Store.Packages).Count -eq 1 -and
        $Store.Packages[0].Version -eq '3.5.2.0')
}

# Fixed worker result codes, no writable result file or arbitrary command channel.
# 0 skip, 2 blocked, 20 staging/copy, 21 extract, 22 signatures,
# 23 vendor error, 24 vendor closed / state uncertain, 25 detected (restart),
# 26 preflight/worker error, 27 verified-only, 28 missing archive, 29 hash check.
# +1000 cleanup warning.
function Get-VbCableWorkerResult {
    param([int]$Code)
    $cleanup = ($Code -ge 1000 -and $Code -le 1029)
    if ($cleanup) { $Code -= 1000 }
    $key = 'WorkerFailed'; $exitCode = 1; $hash = $false; $signatures = $false
    switch ($Code) {
        0 { $key='Skip'; $exitCode=0 }
        2 { $key='Blocked'; $exitCode=2 }
        20 { $key='ArchiveCopyFailed' }
        28 { $key='ArchiveMissing' }
        29 { $key='ArchiveHashFailed' }
        21 { $key='ExtractFailed'; $hash=$true }
        22 { $key='SignatureFailed'; $hash=$true }
        23 { $key='SetupFailed'; $hash=$true; $signatures=$true }
        24 { $key='SetupUncertain'; $exitCode=2; $hash=$true; $signatures=$true }
        25 { $key='InstalledPendingRestart'; $exitCode=4; $hash=$true; $signatures=$true }
        26 { $key='WorkerFailed' }
        27 { $key='VerifiedOnly'; $exitCode=0; $hash=$true; $signatures=$true }
    }
    $inspect = $Code -in @(2,23,24,26) -or $key -eq 'WorkerFailed'
    [pscustomobject]@{ Key=$key; ExitCode=$exitCode; Hash=$hash; Signatures=$signatures; Cleanup=$cleanup; Inspect=$inspect }
}

function New-VbCableStage {
    param([switch]$Elevated)
    $name = 'hdmi-arc-vbcable-' + [guid]::NewGuid().ToString('N')
    if (-not $Elevated) {
        $path = Join-Path ([IO.Path]::GetTempPath()) $name
        [void](New-Item -Path $path -ItemType Directory -ErrorAction Stop)
        return $path
    }
    # Create a protected directory atomically on .NET Framework (Windows PS 5.1).
    # Never extract elevated executable files into the ordinary user's writable temp.
    $path = Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) $name
    $acl = New-Object Security.AccessControl.DirectorySecurity
    $acl.SetAccessRuleProtection($true, $false)
    foreach ($sidText in @('S-1-5-18','S-1-5-32-544')) {
        $sid = New-Object Security.Principal.SecurityIdentifier($sidText)
        $rule = New-Object Security.AccessControl.FileSystemAccessRule(
            $sid, 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow')
        $acl.AddAccessRule($rule)
    }
    [void][IO.Directory]::CreateDirectory($path, $acl)
    return $path
}

function Invoke-VbCableSetupWork {
    param([string]$Archive, [ValidateSet('Silent','Gui')][string]$Mode='Silent',
          [switch]$VerifyPackageOnly)
    $stage = $null; $code = 26
    try {
        if (-not $VerifyPackageOnly) {
            if (-not (Test-VbCableAdministrator)) { throw 'Administrator rights required.' }
            $decision = Get-VbCableSetupDecision -IncludeDriverStore
            if ($decision -eq 'SkipToEndpointCheck') { return 0 }
            if ($decision -ne 'OfferSetup') { return 2 }
        }
        $code = 20
        if (-not (Test-Path -LiteralPath $Archive -PathType Leaf -ErrorAction Stop)) { return 28 }
        $stage = New-VbCableStage -Elevated:(-not $VerifyPackageOnly)
        $copy = Join-Path $stage 'VBCABLE_Driver_Pack46.zip'
        Copy-Item -LiteralPath $Archive -Destination $copy -ErrorAction Stop
        $code = 29
        Assert-VbCableArchive -Path $copy
        $code = 21
        $extracted = Join-Path $stage 'package'
        Expand-Archive -LiteralPath $copy -DestinationPath $extracted -ErrorAction Stop
        $code = 22
        Assert-VbCableExtractedPackage -Directory $extracted
        if ($VerifyPackageOnly) { $code = 27 }
        else {
            # Recheck after package preparation; consent never overrides inventory.
            $code = 26
            $decision = Get-VbCableSetupDecision -IncludeDriverStore
            if ($decision -eq 'SkipToEndpointCheck') { $code = 0 }
            elseif ($decision -ne 'OfferSetup') { $code = 2 }
            else {
                $code = 23
                $vendorCode = Invoke-VbCableVendorSetup -Directory $extracted -Mode $Mode
                if ($vendorCode -eq 0) {
                    $code = 24
                    $present = Get-VbCableMediaAssessment -Inventory @(Get-VbCableMediaInventory)
                    $registered = Get-VbCableMediaAssessment -Inventory @(Get-VbCableMediaInventory -IncludeNonPresent)
                    $store = Get-VbCablePackageAssessment -Inventory @(Get-VbCablePackageInventory)
                    if (Test-VbCableFreshInstallation $present $registered $store) { $code = 25 }
                }
                else { Write-Verbose "Vendor exit code: $vendorCode" }
            }
        }
    }
    catch { Write-Verbose $_.Exception.Message }
    finally {
        if ($stage -and (Test-Path -LiteralPath $stage -PathType Container)) {
            try { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction Stop }
            catch { Write-Verbose $_.Exception.Message; $code += 1000 }
        }
    }
    return $code
}

function Get-VbCableElevationArguments {
    param([string]$ScriptPath, [ValidateSet('ru','en')][string]$Language,
          [ValidateSet('Silent','Gui')][string]$Mode)
    return ('-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}" -Language {1} -Mode {2} -ElevatedWorker' -f $ScriptPath,$Language,$Mode)
}

function Write-VbCableStatus {
    param([ValidateSet('OK','INFO','WARN','ERROR')][string]$Level, [string]$Message)
    $colors = @{ OK='Green'; WARN='Yellow'; ERROR='Red' }
    if ($colors.ContainsKey($Level)) { Write-Host "[$Level] $Message" -ForegroundColor $colors[$Level] }
    else { Write-Host "[$Level] $Message" }
}


# Only the known standard cable, not other VB-Audio products or ambiguous
# device sets. Use the vendor GUI, never an unverified silent removal flag.
function Get-VbCableRemovalDecision {
    param($Present,$Registered,$Store)
    if ($Present.State -eq 'NotPresent' -and $Registered.State -eq 'NotPresent' -and $Store.State -eq 'NotPresent') {
        return 'Absent'
    }
    if (Test-VbCableFreshInstallation $Present $Registered $Store) { return 'OfferRemove' }
    'Blocked'
}

# Worker exit codes 10000..1009999 encode a previously confirmed published INF.
# This is only an identity hint for post-reboot inspection, not removal authority.
function Get-VbCableRemovalRestartCode {
    param([string]$PublishedName)
    if ($PublishedName -cmatch '^oem(0|[1-9][0-9]{0,5})\.inf$') {
        return (10000+[int]$Matches[1])
    }
    return 4
}

function Get-VbCableRemovalPublishedName {
    param([int]$Code)
    if ($Code -ge 10000 -and $Code -le 1009999) {
        return ('oem{0}.inf' -f ($Code-10000))
    }
    return $null
}

# Literal token replacement: PowerShell examples in the report contain braces.
function Write-VbCableCleanupReport {
    param([string]$Path,$Messages,[int]$WorkerCode)
    if ($WorkerCode -ne 4 -and -not (Get-VbCableRemovalPublishedName $WorkerCode)) {
        throw 'Invalid removal restart code.'
    }
    $name=Get-VbCableRemovalPublishedName $WorkerCode
    if (-not $name) { $name=[string]$Messages.RemoveInfUnknown }
    $template=[string]$Messages.RemoveCleanupReport
    $token='@@PUBLISHED_INF@@'
    if (-not $name -or ([regex]::Matches($template,[regex]::Escape($token))).Count -ne 1) {
        throw 'Invalid cleanup report template.'
    }
    $body=$template.Replace($token,$name)
    $file=[IO.File]::Open($Path,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try {
        $writer=New-Object IO.StreamWriter($file,[Text.Encoding]::UTF8)
        try { $writer.WriteLine($body) } finally { $writer.Dispose() }
    }
    finally { $file.Dispose() }
}

function Get-VbCableRemovalInventory {
    $present=Get-VbCableMediaAssessment -Inventory @(Get-VbCableMediaInventory)
    $registered=Get-VbCableMediaAssessment -Inventory @(Get-VbCableMediaInventory -IncludeNonPresent)
    $store=Get-VbCablePackageAssessment -Inventory @(Get-VbCablePackageInventory)
    Get-VbCableRemovalDecision $present $registered $store
}

function Invoke-VbCableRemovalWork {
    param([string]$Archive)
    $stage=$null
    try {
        if (-not (Test-VbCableAdministrator)) { return 1 }
        $decision=Get-VbCableRemovalInventory
        if ($decision -eq 'Absent') { return 0 }
        if ($decision -ne 'OfferRemove') { return 2 }
        $stage=New-VbCableStage -Elevated
        $copy=Join-Path $stage 'VBCABLE_Driver_Pack46.zip'
        Copy-Item -LiteralPath $Archive -Destination $copy -ErrorAction Stop
        Assert-VbCableArchive $copy
        $extracted=Join-Path $stage 'package'
        Expand-Archive -LiteralPath $copy -DestinationPath $extracted
        Assert-VbCableExtractedPackage $extracted
        $present=Get-VbCableMediaAssessment -Inventory @(Get-VbCableMediaInventory)
        $registered=Get-VbCableMediaAssessment -Inventory @(Get-VbCableMediaInventory -IncludeNonPresent)
        $store=Get-VbCablePackageAssessment -Inventory @(Get-VbCablePackageInventory)
        if ((Get-VbCableRemovalDecision $present $registered $store) -ne 'OfferRemove') { return 2 }
        $publishedName=[string]$store.Packages[0].Driver
        $code=Invoke-VbCableVendorSetup -Directory $extracted -Mode Gui
        if ($code -ne 0) { return 2 }
        # The GUI has no reliable uninstall completion exit code. Check for
        # disappearance of the present MEDIA; final inventory is after reboot.
        $present=Get-VbCableMediaAssessment -Inventory @(Get-VbCableMediaInventory)
        if ($present.State -eq 'NotPresent') { return (Get-VbCableRemovalRestartCode $publishedName.ToLowerInvariant()) }
        return 2
    }
    catch { return 1 }
    finally {
        if ($stage -and (Test-Path -LiteralPath $stage)) {
            Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

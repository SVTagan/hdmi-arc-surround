# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan

# Stage 1 only: the exact original package. No downloading or silent flags.
function Assert-VbCableArchive {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw 'Pack46 archive not found.'
    }
    $hash = (Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash
    if ($hash -ne 'bc44e8974191a5a2427d6c979e2dab08dbb09925f3f435dfa2f0ba3e45b6eb90') {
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
    param([Parameter(Mandatory)][string]$Directory)
    $path = Join-Path $Directory 'VBCABLE_Setup_x64.exe'
    if (-not (Test-VbCableAdministrator)) { throw 'Administrator rights required for Setup.' }
    Assert-VbCableExtractedPackage -Directory $Directory
    # Vendor GUI; no undocumented arguments. Wait for its process tree.
    $process = Start-Process -FilePath $path -WorkingDirectory $Directory -Wait -PassThru -ErrorAction Stop
    return $process.ExitCode
}

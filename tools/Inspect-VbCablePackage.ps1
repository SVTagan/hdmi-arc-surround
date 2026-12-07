# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
# Read-only diagnostic for development. Run from elevated Windows PowerShell.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\src\VbCable.ps1')
. (Join-Path $PSScriptRoot '..\src\VbCablePackage.ps1')
try {
    $present = Get-VbCableMediaAssessment -Inventory @(Get-VbCableMediaInventory)
    $registered = Get-VbCableMediaAssessment -Inventory @(Get-VbCableMediaInventory -IncludeNonPresent)
    $store = Get-VbCablePackageAssessment -Inventory @(Get-VbCablePackageInventory)
    [pscustomobject]@{
        PresentMedia = $present
        RegisteredMedia = $registered
        DriverStore = $store
        Decision = Get-VbCableInstallAssessment -PresentMedia $present -RegisteredMedia $registered -DriverStore $store
    } | ConvertTo-Json -Depth 8
}
catch {
    [pscustomobject]@{ State = 'Unknown'; Error = $_.Exception.Message } | ConvertTo-Json
    exit 1
}

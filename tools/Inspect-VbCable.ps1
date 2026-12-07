# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
# Read-only development diagnostic. Not the installer.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\src\VbCable.ps1')
try {
    $inventory = @(Get-VbCableMediaInventory)
    Get-VbCableMediaAssessment -Inventory $inventory | ConvertTo-Json -Depth 6
}
catch {
    [pscustomobject]@{
        State = 'Unknown'
        Error = $_.Exception.Message
    } | ConvertTo-Json -Depth 3
    exit 1
}

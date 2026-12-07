# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
# Development-stage read-only diagnostic; no admin or encoder required.
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\src\VbCable.ps1')
. (Join-Path $PSScriptRoot '..\src\AudioEndpoints.ps1')

try {
    $rows = @(Get-AudioEndpointInventory)
    [pscustomobject]@{
        State = 'Enumerated'
        EndpointCount = $rows.Count
        Endpoints = $rows
    } | ConvertTo-Json -Depth 6
    exit 0
}
catch {
    [pscustomobject]@{ State='Unknown'; Error=$_.Exception.Message; Endpoints=@() } |
        ConvertTo-Json -Depth 4
    exit 1
}

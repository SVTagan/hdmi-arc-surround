# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
# Development-stage read-only diagnostic; no admin or encoder required.
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\src\VbCable.ps1')
. (Join-Path $PSScriptRoot '..\src\AudioEndpoints.ps1')

try {
    if (-not [Environment]::Is64BitProcess -or
        $env:PROCESSOR_ARCHITECTURE -ne 'AMD64' -or
        $PSVersionTable.PSEdition -ne 'Desktop' -or
        $PSVersionTable.PSVersion.Major -ne 5) { throw 'Use x64 Windows PowerShell 5.1.' }
    if (-not ('HdmiArcSurround.CoreAudio' -as [type])) {
        Add-Type -Path (Join-Path $PSScriptRoot '..\src\CoreAudio.cs') -ErrorAction Stop
    }
    $core = @([HdmiArcSurround.CoreAudio]::Enumerate())
    $pnp = @(Get-AudioEndpointPnpInventory)
    $media = @(Get-VbCableMediaInventory)
    $rows = @(Join-AudioEndpointInventory -Core $core -Pnp $pnp -CableMedia $media)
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

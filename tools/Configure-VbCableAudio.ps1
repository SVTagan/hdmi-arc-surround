# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
# Development-stage unified configuration. Default: read-only.
[CmdletBinding(SupportsShouldProcess=$true)]
param([switch]$Apply,[ValidateSet('auto','ru','en')][string]$Language='auto')
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\src\VbCable.ps1')
. (Join-Path $PSScriptRoot '..\src\VbCableSetup.ps1')
. (Join-Path $PSScriptRoot '..\src\AudioEndpoints.ps1')
. (Join-Path $PSScriptRoot '..\src\AudioFormatAssessment.ps1')
. (Join-Path $PSScriptRoot '..\src\AudioConfiguration.ps1')
$geo=$null
if ($Language -eq 'auto') { try { $geo=(Get-WinHomeLocation -ErrorAction Stop).GeoId } catch {} }
$Language=Get-VbCableSetupLanguage -Language $Language -GeoId $geo
$msg=Get-Content -LiteralPath (Join-Path $PSScriptRoot "..\locales\$Language.json") -Raw -Encoding UTF8 | ConvertFrom-Json
try {
    $pair=Get-VbConfigurationSnapshot
    Add-Type -Path (Join-Path $PSScriptRoot '..\src\CaptureFormatPolicy.cs') -ErrorAction Stop
    $plan=Get-VbFormatPlan $pair
    Write-Host ('[INFO] Render: {0}; Capture: {1}' -f (Get-VbFormatState $pair.Render Render),(Get-VbFormatState $pair.Capture Capture))
    if ($plan.State -eq 'Ready') { Write-VbCableStatus OK $msg.FormatReady; exit 0 }
    if ($plan.State -ne 'Pending') { Write-VbCableStatus WARN $msg.FormatManual; exit 2 }
    Write-Host ('[INFO] {0}: {1}' -f $msg.FormatPlan,($plan.Steps -join ', '))
    if (-not $Apply) { exit 0 }
    Write-VbCableStatus WARN $msg.FormatWarning
    if ((Read-Host $msg.FormatConsent) -ne 'y') { Write-VbCableStatus INFO $msg.Declined; exit 3 }
    if (-not $PSCmdlet.ShouldProcess('CABLE Input / CABLE Output','Configure 5.1')) { exit 3 }
    $result=Invoke-VbFormatConfiguration -InitialPair $pair
    $result | ConvertTo-Json -Depth 4
    if ($result.State -eq 'Ready') { Write-VbCableStatus OK $msg.FormatReady; exit 0 }
    Write-VbCableStatus WARN $msg.FormatManual
    exit 2
}
catch {
    Write-VbCableStatus ERROR ($msg.Error -f $_.Exception.Message)
    Write-VbCableStatus WARN $msg.FormatManual
    exit 1
}

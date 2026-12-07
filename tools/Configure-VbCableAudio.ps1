# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
# Development-stage unified configuration. Default: read-only.
[CmdletBinding(SupportsShouldProcess=$true)]
param([switch]$Apply,[switch]$ManualFallback,[switch]$CheckCaptureAccess,[string]$RenderId,[string]$CaptureId,
      [ValidateSet('auto','ru','en')][string]$Language='auto')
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
    $pair=Get-VbConfigurationSnapshot -RenderId $RenderId -CaptureId $CaptureId
    Add-Type -Path (Join-Path $PSScriptRoot '..\src\CaptureFormatPolicy.cs') -ErrorAction Stop
    $plan=Get-VbFormatPlan $pair
    Write-Host ('[INFO] Render: {0}; Capture: {1}' -f (Get-VbFormatState $pair.Render Render),(Get-VbFormatState $pair.Capture Capture))
    if ($plan.State -eq 'Pending') {
        Write-Host ('[INFO] {0}: {1}' -f $msg.FormatPlan,($plan.Steps -join ', '))
        if ($Apply) {
            Write-VbCableStatus WARN $msg.FormatWarning
            if ((Read-Host $msg.FormatConsent) -ne 'y') { Write-VbCableStatus INFO $msg.Declined; exit 3 }
            if (-not $PSCmdlet.ShouldProcess('CABLE Input / CABLE Output','Configure 5.1')) { exit 3 }
            $result=Invoke-VbFormatConfiguration -InitialPair $pair
            $result | ConvertTo-Json -Depth 4
            if ($result.State -eq 'Ready') {
                $fresh=Get-VbConfigurationSnapshot -RenderId $pair.Render.Id -CaptureId $pair.Capture.Id
                if (-not (Test-VbSameConfigurationIdentity $pair $fresh)) { throw 'Endpoint identity changed.' }
                $pair=$fresh
                $plan=Get-VbFormatPlan $pair
            }
            else { $plan=[pscustomobject]@{State='NeedsManual'} }
        }
        elseif (-not $ManualFallback -and -not $CheckCaptureAccess) { exit 0 }
    }
    if ($plan.State -ne 'Ready') {
        Write-VbCableStatus WARN ($msg.FormatManualSelected -f $pair.Render.Name,$pair.Capture.Name)
        if (-not $ManualFallback) { exit 2 }
        if ((Read-Host $msg.FormatOpenSound) -ne 'y') { exit 3 }
        if (-not $PSCmdlet.ShouldProcess('Windows Sound settings','Open manual configuration')) { exit 3 }
        Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\control.exe') -ArgumentList 'mmsys.cpl'
        if ((Read-Host $msg.FormatRecheck) -ne 'y') { exit 3 }
        $fresh=Get-VbConfigurationSnapshot -RenderId $pair.Render.Id -CaptureId $pair.Capture.Id
        if (-not (Test-VbSameConfigurationIdentity $pair $fresh)) { throw 'Endpoint identity changed.' }
        $pair=$fresh
        if ((Get-VbFormatPlan $pair).State -ne 'Ready') { Write-VbCableStatus WARN $msg.FormatManual; exit 2 }
    }
    Write-VbCableStatus OK $msg.FormatReady
    if (-not $CheckCaptureAccess) { exit 0 }
    Write-VbCableStatus INFO $msg.CaptureProbeNotice
    if ((Read-Host $msg.CaptureProbeConsent) -ne 'y') { exit 3 }
    if (-not $PSCmdlet.ShouldProcess($pair.Capture.Name,'Initialize capture client without starting')) { exit 3 }
    $access=Invoke-VbCaptureAccessProbe $pair
    $access | ConvertTo-Json -Depth 3
    if ($access.State -eq 'AccessDenied') {
        Write-VbCableStatus WARN $msg.CaptureDenied
        if ((Read-Host $msg.CaptureOpenPrivacy) -ne 'y') { exit 2 }
        if (-not $PSCmdlet.ShouldProcess('Windows microphone privacy settings','Open settings')) { exit 3 }
        Start-Process 'ms-settings:privacy-microphone'
        if ((Read-Host $msg.FormatRecheck) -ne 'y') { exit 3 }
        $access=Invoke-VbCaptureAccessProbe $pair
        $access | ConvertTo-Json -Depth 3
    }
    if ($access.State -eq 'Allowed') { Write-VbCableStatus OK $msg.CaptureProbeOK; exit 0 }
    if ($access.State -eq 'AccessDenied') { Write-VbCableStatus WARN $msg.CaptureDenied }
    else { Write-VbCableStatus WARN $msg.CaptureProbeUnknown }
    exit 2
}
catch {
    Write-VbCableStatus ERROR ($msg.Error -f $_.Exception.Message)
    exit 1
}

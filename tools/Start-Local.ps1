# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
[CmdletBinding()]
param([ValidateSet('auto','ru','en')][string]$Language='auto')
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'src\VbCableSetup.ps1')
. (Join-Path $root 'src\Encoder.ps1')
. (Join-Path $root 'src\LocalPackage.ps1')
$Language=Get-LocalLanguage $root $Language
$msg=Get-Content -LiteralPath (Join-Path $root "locales\$Language.json") -Raw -Encoding UTF8 | ConvertFrom-Json

. (Join-Path $root 'src\VbCable.ps1')
. (Join-Path $root 'src\AudioEndpoints.ps1')
. (Join-Path $root 'src\AudioFormatAssessment.ps1')
. (Join-Path $root 'src\AudioConfiguration.ps1')
try {
    if (Test-VbCableAdministrator) { throw $msg.LocalNotAdmin }
    Assert-LocalInstallation $root
    if (Test-Path -LiteralPath (Join-Path $root '.restart-pending')) { throw $msg.LocalRestart }
    if (@(Get-Process -Name engine -ErrorAction SilentlyContinue).Count) { throw $msg.EncoderAlreadyRunning }
    $dir=Join-Path $root 'runtime\encoder'
    [void](Assert-PlainLocalDirectory $dir)
    $archive=Join-Path $root ('vendor\'+(Get-EncoderPackageSpec).Name)
    Write-VbCableStatus INFO $msg.StartCheckingFiles
    Assert-InstalledEncoderFiles $archive $dir
    $saved=Read-InstalledEncoderConfig (Join-Path $dir 'hdmi-arc-surround.conf')
    Write-VbCableStatus INFO $msg.StartCheckingAudio
    $inventory=@(Get-AudioEndpointInventory)
    $pair=Get-VbConfigurationSnapshot -Inventory $inventory
    Add-Type -Path (Join-Path $root 'src\CaptureFormatPolicy.cs')
    if ((Get-VbFormatPlan $pair).State -ne 'Ready' -or $pair.Capture.Id -cne $saved.CaptureId) { throw $msg.StartReconfigure }
    $outputs=@($inventory | Where-Object { $_.Id -ceq $saved.OutputId })
    if ($outputs.Count -ne 1 -or -not (Test-EncoderOutputStillValid $outputs[0] $outputs)) { throw $msg.StartReconfigure }
    Write-VbCableStatus INFO (Get-EncoderSignalPath $pair $outputs[0] $msg.EncoderSignalPath)
    Write-VbCableStatus INFO $msg.StartNotice
    if (@(Get-Process -Name engine -ErrorAction SilentlyContinue).Count) { throw $msg.EncoderAlreadyRunning }
    Push-Location -LiteralPath $dir
    try {
        $ErrorActionPreference='Continue'
        & (Join-Path $dir 'engine.exe') --config hdmi-arc-surround.conf
        $code=$LASTEXITCODE
    }
    finally { Pop-Location; $ErrorActionPreference='Stop' }
    if ($code -ne 0) { Write-VbCableStatus WARN $msg.StartReconfigure; [void](Read-Host $msg.RemoveClose); exit $code }
    exit 0
}
catch { Write-VbCableStatus ERROR ($msg.Error -f $_.Exception.Message); [void](Read-Host $msg.RemoveClose); exit 1 }

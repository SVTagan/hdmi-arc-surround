# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
# Controlled finite foreground playback trial; not a runtime supervisor.
[CmdletBinding()]
param([string]$ArchivePath,[switch]$Installed,[string]$RenderId,[string]$CaptureId,[string]$OutputId,[ValidateRange(10,120)][int]$DurationSeconds=60,
      [ValidateSet('auto','ru','en')][string]$Language='auto')
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\src\VbCable.ps1')
. (Join-Path $PSScriptRoot '..\src\VbCableSetup.ps1')
. (Join-Path $PSScriptRoot '..\src\AudioEndpoints.ps1')
. (Join-Path $PSScriptRoot '..\src\EndpointSelection.ps1')
. (Join-Path $PSScriptRoot '..\src\AudioFormatAssessment.ps1')
. (Join-Path $PSScriptRoot '..\src\AudioConfiguration.ps1')
. (Join-Path $PSScriptRoot '..\src\Encoder.ps1')
$geo=$null
if ($Language -eq 'auto') { try { $geo=(Get-WinHomeLocation -ErrorAction Stop).GeoId } catch {} }
$Language=Get-VbCableSetupLanguage -Language $Language -GeoId $geo
$msg=Get-Content -LiteralPath (Join-Path $PSScriptRoot "..\locales\$Language.json") -Raw -Encoding UTF8 | ConvertFrom-Json
try {
    if (-not $ArchivePath) { $ArchivePath=Join-Path $PSScriptRoot ('..\vendor\'+(Get-EncoderPackageSpec).Name) }
    $archive=Test-EncoderArchive $ArchivePath
    $pair=Get-VbConfigurationSnapshot -RenderId $RenderId -CaptureId $CaptureId
    Add-Type -Path (Join-Path $PSScriptRoot '..\src\CaptureFormatPolicy.cs') -ErrorAction Stop
    if ((Get-VbFormatPlan $pair).State -ne 'Ready') { throw $msg.FormatManual }
    $outputs=@(Get-EncoderTrialSelection $pair @(Get-AudioEndpointInventory))
    if ($OutputId) {
        $matches=@($outputs | Where-Object Id -CEQ $OutputId)
        if ($matches.Count -ne 1) { throw $msg.EncoderChanged }
        $output=$matches[0]
    }
    elseif ($outputs.Count -eq 1) { $output=$outputs[0] }
    else {
        for ($i=0;$i -lt $outputs.Count;$i++) { Write-Host ('  {0}. {1} [{2}]' -f ($i+1),$outputs[$i].Name,$outputs[$i].Id) }
        while ($true) {
            $i=Get-EndpointChoiceIndex -Answer (Read-Host $msg.EndpointOutputPrompt) -Count $outputs.Count
            if ($i -eq -1) { exit 3 }
            if ($i -ge 0) { $output=$outputs[$i]; break }
            Write-VbCableStatus WARN $msg.EndpointInvalidChoice
        }
    }
    if (@(Get-Process -Name engine -ErrorAction SilentlyContinue).Count) { throw $msg.EncoderAlreadyRunning }
    $config=New-EncoderConfigText $pair.Capture.Id $output.Id
    Write-VbCableStatus INFO (Get-EncoderSignalPath $pair $output $msg.EncoderSignalPath)
    Write-VbCableStatus INFO ($msg.EncoderSpeakerCheck -f $pair.Render.Name)
    Write-VbCableStatus INFO ($msg.EncoderTrialNotice -f $DurationSeconds,$pair.Render.Name)
    if ((Read-Host $msg.EncoderTrialConsent) -ne 'y') { exit 3 }
    if ($Installed) {
        $trial=New-EncoderInstalledDirectory -ArchivePath $archive -RuntimeRoot (Join-Path $PSScriptRoot '..\runtime') -ConfigText $config
    }
    else {
        $trial=New-EncoderTrialDirectory -ArchivePath $archive -RuntimeRoot (Join-Path $PSScriptRoot '..\runtime') -ConfigText $config
    }
    Write-Host ('[INFO] '+$trial.Config)
    $fresh=Get-VbConfigurationSnapshot -RenderId $pair.Render.Id -CaptureId $pair.Capture.Id
    if (-not (Test-VbSameConfigurationIdentity $pair $fresh) -or
        (Get-VbFormatPlan $fresh).State -ne 'Ready' -or
        -not (Test-EncoderOutputStillValid $output @(Get-AudioEndpointInventory)) -or
        @(Get-Process -Name engine -ErrorAction SilentlyContinue).Count) { throw $msg.EncoderChanged }
    Push-Location -LiteralPath $trial.Directory
    try {
        # Relative ASCII config argument avoids upstream narrow argv/path decoding.
        $version=& $trial.Exe --version
        if ($LASTEXITCODE -ne 0 -or ($version -join ' ').Trim() -ne 'virtual-ac3-encoder 0.1.5') {
            throw 'Unexpected encoder version.'
        }
        $started=$false; $denied=$false
        $old=$ErrorActionPreference
        try {
            $ErrorActionPreference='Continue'
            & $trial.Exe --config hdmi-arc-surround.conf --duration $DurationSeconds 2>&1 | ForEach-Object {
                $line=[string]$_
                Write-Host $line
                if ($line -match '^Running for [0-9]+ s \(or Ctrl\+C\)\.\.\.$') { $started=$true }
                if ($line -match '(?i)\[WasapiCapture\].*0x80070005') { $denied=$true }
            }
            $code=$LASTEXITCODE
        }
        finally { $ErrorActionPreference=$old }
    }
    finally { Pop-Location }
    $state=Get-EncoderRunAssessment $code $started $denied
    [pscustomobject]@{State=$state;ExitCode=$code;Started=$started;Config=$trial.Config} | ConvertTo-Json -Depth 3
    if ($state -eq 'Completed') { Write-VbCableStatus OK $msg.EncoderCompleted; exit 0 }
    if ($state -eq 'AccessDenied') {
        Write-VbCableStatus WARN $msg.CaptureDenied
        if ((Read-Host $msg.CaptureOpenPrivacy) -eq 'y') { Start-Process 'ms-settings:privacy-microphone' }
    }
    else { Write-VbCableStatus WARN $msg.EncoderFailed }
    exit 2
}
catch { Write-VbCableStatus ERROR ($msg.Error -f $_.Exception.Message); exit 1 }

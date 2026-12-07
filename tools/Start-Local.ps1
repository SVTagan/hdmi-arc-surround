# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
[CmdletBinding()]
param([ValidateSet('auto','ru','en')][string]$Language='auto')
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'src\VbCableSetup.ps1')
. (Join-Path $root 'src\Encoder.ps1')
. (Join-Path $root 'src\LocalPackage.ps1')
. (Join-Path $root 'src\ProjectConfig.ps1')
. (Join-Path $root 'src\VbCable.ps1')
. (Join-Path $root 'src\AudioEndpoints.ps1')
. (Join-Path $root 'src\AudioFormatAssessment.ps1')
. (Join-Path $root 'src\AudioConfiguration.ps1')
. (Join-Path $root 'src\TraySupport.ps1')
Add-Type -AssemblyName System.Windows.Forms,System.Drawing
$lock=$null
$script:owned=$null
$script:icon=$null
$script:timer=$null
$script:confirmed=$false
$script:keepLog=$true
$script:startedAt=$null
$script:log=Join-Path $root 'runtime\encoder.log'
$script:msg=$null

function Show-TrayError($Message) {
    [void][Windows.Forms.MessageBox]::Show([string]$Message,'HDMI ARC Surround',
        [Windows.Forms.MessageBoxButtons]::OK,[Windows.Forms.MessageBoxIcon]::Warning)
}
function Update-TrayMenu {
    $running=$script:owned -and $script:owned.Running
    $state=Get-TrayProcessState $running $script:confirmed
    $status.Text=$script:msg.("Tray"+$state)
    $script:icon.Text='HDMI ARC Surround: '+$status.Text
    $script:icon.Icon=if ($state -eq 'Running') {[Drawing.SystemIcons]::Information} else {[Drawing.SystemIcons]::Application}
    $startItem.Enabled=-not $running
    $stopItem.Enabled=[bool]$running
}
function Close-OwnedEncoder {
    if ($script:owned) {
        $script:owned.Dispose()
        $script:owned=$null
    }
    $script:confirmed=$false
    if (-not $script:keepLog -and (Test-Path -LiteralPath $script:log -PathType Leaf)) {
        Remove-Item -LiteralPath $script:log -ErrorAction Stop
    }
}
function Stop-TrayEncoder {
    if (-not $script:owned) { return $true }
    if ($script:owned.Running -and -not $script:owned.StopGracefully(3000)) {
        $answer=[Windows.Forms.MessageBox]::Show($script:msg.TrayForceStop,'HDMI ARC Surround',
            [Windows.Forms.MessageBoxButtons]::YesNo,[Windows.Forms.MessageBoxIcon]::Warning)
        if ($answer -ne [Windows.Forms.DialogResult]::Yes -or -not $script:owned.ForceStop(3000)) {
            return $false
        }
    }
    Close-OwnedEncoder
    Update-TrayMenu
    return $true
}
function Start-TrayEncoder {
    if ($script:owned -and $script:owned.Running) { return }
    try {
        Close-OwnedEncoder
        $config=Read-ProjectConfig $root
        $script:keepLog=$config.runtime.logging
        $plan=Get-EncoderLaunchPlan $root $config
        if (Test-Path -LiteralPath $script:log) {
            $item=Get-Item -LiteralPath $script:log
            if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                throw 'Invalid encoder log path.'
            }
        }
        [IO.File]::WriteAllText($script:log,'',[Text.Encoding]::ASCII)
        if (@(Get-Process -Name engine -ErrorAction SilentlyContinue).Count) { throw $script:msg.EncoderAlreadyRunning }
        $script:owned=[HdmiArcSurround.OwnedEncoder]::Start($plan.Directory)
        $script:startedAt=[DateTime]::UtcNow
        $script:confirmed=$false
        Update-TrayMenu
    } catch { Show-TrayError ($script:msg.StartReconfigure+" "+$_.Exception.Message); Update-TrayMenu }
}
function Set-TrayPreference {
    param([string]$Name)
    try {
        $c=Read-ProjectConfig $root
        $old=$c.runtime.$Name
        $new=-not $old
        if ($Name -eq 'start_with_windows') { Set-LocalStartup $root $new }
        $c.runtime.$Name=$new
        try { Write-ProjectConfig $root $c }
        catch {
            if ($Name -eq 'start_with_windows') { Set-LocalStartup $root $old }
            throw
        }
        $autoItem.Checked=$c.runtime.start_with_windows
        $engineItem.Checked=$c.runtime.start_encoder
    } catch { Show-TrayError $_.Exception.Message }
}
try {
    $lock=Enter-LocalAppLock
    if (-not $lock) { exit 0 }
    if (Test-VbCableAdministrator) { throw 'Start the application without administrator rights.' }
    Assert-LocalInstallation $root
    $config=Read-ProjectConfig $root
    $Language=if ($Language -eq 'auto') { $config.language } else { $Language }
    $script:msg=Get-Content -LiteralPath (Join-Path $root "locales\$Language.json") -Raw -Encoding UTF8 | ConvertFrom-Json
    Add-Type -Path (Join-Path $root 'src\OwnedEncoder.cs')
    try { Set-LocalStartup $root $config.runtime.start_with_windows } catch { Show-TrayError $_.Exception.Message }
    $menu=New-Object Windows.Forms.ContextMenuStrip
    $status=$menu.Items.Add($script:msg.TrayStopped); $status.Enabled=$false
    [void]$menu.Items.Add((New-Object Windows.Forms.ToolStripSeparator))
    $startItem=$menu.Items.Add($script:msg.TrayStart)
    $stopItem=$menu.Items.Add($script:msg.TrayStop)
    [void]$menu.Items.Add((New-Object Windows.Forms.ToolStripSeparator))
    $autoItem=$menu.Items.Add($script:msg.TrayAuto)
    $autoItem.Checked=$config.runtime.start_with_windows
    $engineItem=$menu.Items.Add($script:msg.TrayAutoEncoder)
    $engineItem.Checked=$config.runtime.start_encoder
    $settingsItem=$menu.Items.Add($script:msg.TraySettings)
    $logItem=$menu.Items.Add($script:msg.TrayLog)
    [void]$menu.Items.Add((New-Object Windows.Forms.ToolStripSeparator))
    $exitItem=$menu.Items.Add($script:msg.TrayExit)
    $startItem.Add_Click({ Start-TrayEncoder })
    $stopItem.Add_Click({ try { [void](Stop-TrayEncoder) } catch { Show-TrayError $_.Exception.Message } })
    $autoItem.Add_Click({ Set-TrayPreference 'start_with_windows' })
    $engineItem.Add_Click({ Set-TrayPreference 'start_encoder' })
    $settingsItem.Add_Click({
        try { Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\notepad.exe') -ArgumentList ('"{0}"' -f (Join-Path $root 'config.json')) }
        catch { Show-TrayError $_.Exception.Message }
    })
    $logItem.Add_Click({
        try {
            if (-not (Test-Path -LiteralPath $script:log -PathType Leaf)) { Show-TrayError $script:msg.TrayNoLog }
            else { Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\notepad.exe') -ArgumentList ('"{0}"' -f $script:log) }
        } catch { Show-TrayError $_.Exception.Message }
    })
    $exitItem.Add_Click({
        try {
            if (Stop-TrayEncoder) { [Windows.Forms.Application]::ExitThread() }
        } catch { Show-TrayError $_.Exception.Message }
    })
    $script:icon=New-Object Windows.Forms.NotifyIcon
    $script:icon.ContextMenuStrip=$menu
    $script:icon.Icon=[Drawing.SystemIcons]::Application
    $script:icon.Visible=$true
    Update-TrayMenu
    # Observe only the owned child; no device/process-list polling or recovery.
    $script:timer=New-Object Windows.Forms.Timer
    $script:timer.Interval=500
    $script:timer.Add_Tick({
        if (-not $script:owned) { return }
        try {
            if (-not $script:owned.Running) {
                $code=$script:owned.ExitCode
                Close-OwnedEncoder
                Update-TrayMenu
                $script:icon.ShowBalloonTip(3000,'HDMI ARC Surround',($script:msg.TrayExited -f $code),[Windows.Forms.ToolTipIcon]::Warning)
            } elseif (-not $script:confirmed) {
                $lines=@(Get-Content -LiteralPath $script:log -TotalCount 200 -ErrorAction SilentlyContinue)
                if ($lines -contains 'Running. Press Ctrl+C to stop.') {
                    $script:confirmed=$true
                    Update-TrayMenu
                } elseif (([DateTime]::UtcNow-$script:startedAt).TotalSeconds -gt 15) {
                    # An alive process is not proof of initialized audio.
                    $status.Text=$script:msg.TrayUnverified
                    $script:icon.Text='HDMI ARC Surround: '+$status.Text
                }
            }
        } catch { $script:timer.Stop(); Show-TrayError $_.Exception.Message }
    })
    $script:timer.Start()
    if ($config.runtime.start_encoder) { Start-TrayEncoder }
    [Windows.Forms.Application]::Run()
} catch { Show-TrayError $_.Exception.Message; exit 1 }
finally {
    if ($script:timer) { $script:timer.Stop(); $script:timer.Dispose() }
    if ($script:icon) { $script:icon.Visible=$false; $script:icon.Dispose() }
    try { Close-OwnedEncoder } catch {}
    Exit-LocalAppLock $lock
}

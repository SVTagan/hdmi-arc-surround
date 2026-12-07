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
$script:preflight=$null
$script:pending=$null
$script:icons=@{}
$script:progress=$null
$script:progressLabel=$null

function Show-TrayError($Message) {
    [void][Windows.Forms.MessageBox]::Show([string]$Message,'HDMI ARC Surround',
        [Windows.Forms.MessageBoxButtons]::OK,[Windows.Forms.MessageBoxIcon]::Warning)
}
function Update-TrayMenu {
    $running=$script:owned -and $script:owned.Running
    $busy=$null -ne $script:preflight
    $state=if ($busy) {'Starting'} else {Get-TrayProcessState $running $script:confirmed}
    $status.Text=$script:msg.("Tray"+$state)
    $script:icon.Text='HDMI ARC Surround: '+$status.Text
    $script:icon.Icon=$script:icons[$state]
    $startItem.Enabled=-not ($running -or $busy)
    $stopItem.Enabled=[bool]$running
    $exitItem.Enabled=-not $busy
    $autoItem.Enabled=-not $busy
    $engineItem.Enabled=-not $busy
    $settingsItem.Enabled=-not $busy
    $logItem.Enabled=-not $busy
    if ($script:progress) {
        if ($state -eq 'Starting') {
            $script:progressLabel.Text=$status.Text
            if (-not $script:progress.Visible) { $script:progress.Show() }
        } else { $script:progress.Hide() }
    }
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
function Complete-TrayPreflight {
    $worker=$script:preflight
    if (-not $worker -or -not $script:pending.IsCompleted) { return }
    try {
        $result=@($worker.EndInvoke($script:pending))
        if ($worker.HadErrors -or $result.Count -ne 1) {
            throw ('Encoder checks failed: '+($worker.Streams.Error -join '; '))
        }
        $plan=$result[0].Plan
        $script:keepLog=$result[0].Logging
        if (Test-Path -LiteralPath $script:log) {
            $item=Get-Item -LiteralPath $script:log
            if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                throw 'Invalid encoder log path.'
            }
        }
        [IO.File]::WriteAllText($script:log,'',[Text.Encoding]::ASCII)
        if (@(Get-Process -Name engine -ErrorAction SilentlyContinue).Count) { throw $script:msg.EncoderAlreadyRunning }
        $script:owned=[HdmiArcSurround.OwnedEncoder]::Start([string]$plan.Directory)
        $script:startedAt=[DateTime]::UtcNow
        $script:confirmed=$false
    } catch { Show-TrayError ($script:msg.StartReconfigure+" "+$_.Exception.Message) }
    finally {
        $worker.Dispose()
        $script:preflight=$null
        $script:pending=$null
        Update-TrayMenu
    }
}
function Start-TrayEncoder {
    if ($script:preflight -or ($script:owned -and $script:owned.Running)) { return }
    try {
        Close-OwnedEncoder
        # A separate PowerShell runspace performs the expensive file/endpoint
        # checks. It never owns the UI, starts a process, or updates controls.
        $script:preflight=[PowerShell]::Create()
        [void]$script:preflight.AddScript(({
            param([string]$Root)
            $ErrorActionPreference='Stop'
            foreach ($name in @('VbCableSetup','Encoder','LocalPackage','ProjectConfig','VbCable',
                    'AudioEndpoints','AudioFormatAssessment','AudioConfiguration','TraySupport')) {
                . (Join-Path $Root ('src\'+$name+'.ps1'))
            }
            $config=Read-ProjectConfig $Root
            [pscustomobject]@{Plan=(Get-EncoderLaunchPlan $Root $config);Logging=$config.runtime.logging}
        }).ToString()).AddArgument($root)
        $script:pending=$script:preflight.BeginInvoke()
        Update-TrayMenu
    } catch {
        if ($script:preflight) { $script:preflight.Dispose(); $script:preflight=$null }
        $script:pending=$null
        Update-TrayMenu
        Show-TrayError ($script:msg.StartReconfigure+" "+$_.Exception.Message)
    }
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
    Add-Type -Path (Join-Path $root 'src\TrayIcons.cs') -ReferencedAssemblies System.Drawing
    foreach ($state in @('Stopped','Starting','Running')) { $script:icons[$state]=[HdmiArcSurround.TrayIcons]::Create($state) }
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
    $script:icon.Icon=$script:icons['Stopped']
    $script:icon.Add_MouseClick({
        param($sender,$eventArgs)
        if ($eventArgs.Button -eq [Windows.Forms.MouseButtons]::Left) {
            $menu.Show([Windows.Forms.Cursor]::Position)
        }
    })
    $script:icon.Visible=$true
    $script:progress=New-Object Windows.Forms.Form
    $script:progress.Text='HDMI ARC Surround'
    $script:progress.ClientSize=New-Object Drawing.Size(340,76)
    $script:progress.FormBorderStyle=[Windows.Forms.FormBorderStyle]::FixedToolWindow
    $script:progress.ControlBox=$false
    $script:progress.ShowInTaskbar=$false
    $script:progress.StartPosition=[Windows.Forms.FormStartPosition]::CenterScreen
    $script:progress.TopMost=$true
    $script:progressLabel=New-Object Windows.Forms.Label
    $script:progressLabel.SetBounds(14,12,312,24)
    $script:progress.Controls.Add($script:progressLabel)
    $bar=New-Object Windows.Forms.ProgressBar
    $bar.Style=[Windows.Forms.ProgressBarStyle]::Marquee
    $bar.MarqueeAnimationSpeed=30
    $bar.SetBounds(14,40,312,18)
    $script:progress.Controls.Add($bar)
    Update-TrayMenu
    # Observe only the owned child; no device/process-list polling or recovery.
    $script:timer=New-Object Windows.Forms.Timer
    $script:timer.Interval=500
    $script:timer.Add_Tick({
        try {
            if ($script:preflight) { Complete-TrayPreflight; return }
            if (-not $script:owned) { return }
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
                    $script:progress.Hide()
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
    if ($script:preflight) { try { $script:preflight.Stop(); $script:preflight.Dispose() } catch {} }
    if ($script:progress) { $script:progress.Dispose() }
    if ($script:icon) { $script:icon.Visible=$false; $script:icon.Dispose() }
    foreach ($image in $script:icons.Values) { $image.Dispose() }
    try { Close-OwnedEncoder } catch {}
    Exit-LocalAppLock $lock
}

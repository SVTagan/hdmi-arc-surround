# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
[CmdletBinding()]
param([ValidateSet('auto','ru','en')][string]$Language='auto')
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'src\UpdateGuard.ps1')
$entryLock=$null
try {
    $entryLock=Enter-UpdateLock
    if (-not $entryLock) { exit 0 }
    Assert-NoPendingUpdate $root
. (Join-Path $root 'src\VbCableSetup.ps1')
. (Join-Path $root 'src\Encoder.ps1')
. (Join-Path $root 'src\LocalPackage.ps1')
. (Join-Path $root 'src\ProjectConfig.ps1')
. (Join-Path $root 'src\VbCable.ps1')
. (Join-Path $root 'src\AudioEndpoints.ps1')
. (Join-Path $root 'src\AudioFormatAssessment.ps1')
. (Join-Path $root 'src\AudioConfiguration.ps1')
. (Join-Path $root 'src\TraySupport.ps1')
. (Join-Path $root 'src\UpdateUi.ps1')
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
$script:showingError=$false
$script:updateWorker=$null
$script:updatePending=$null
$script:updatePhase=$null
$script:updateHandoff=$false
$script:icons=@{}
$script:animation=$null
$script:frame=0
$script:displayState='Stopped'
$script:themeDark=$null
$script:iconSize=0

function Show-TrayError($Message) {
    if ($script:showingError) { return }
    $script:showingError=$true
    try {
        [void][Windows.Forms.MessageBox]::Show([string]$Message,'HDMI ARC Surround',
            [Windows.Forms.MessageBoxButtons]::OK,[Windows.Forms.MessageBoxIcon]::Warning)
    } finally { $script:showingError=$false }
}
function Refresh-TrayIcons {
    $dark=[HdmiArcSurround.TrayMenu]::DarkShell
    $size=[HdmiArcSurround.TrayIcons]::Size
    if ($script:icons.Count -and $script:themeDark -eq $dark -and $script:iconSize -eq $size) { return }
    $old=$script:icons
    $fresh=@{}
    foreach ($state in @('Stopped','Running','Unverified')) {
        $fresh[$state]=[HdmiArcSurround.TrayIcons]::Create($state,$size,-1,$dark)
    }
    for ($i=0;$i -lt [HdmiArcSurround.TrayIcons]::FrameCount;$i++) {
        $fresh["Starting$i"]=[HdmiArcSurround.TrayIcons]::Create('Starting',$size,$i,$dark)
    }
    $script:icons=$fresh
    $script:themeDark=$dark
    $script:iconSize=$size
    if ($script:icon) {
        $key=if ($script:displayState -eq 'Starting') {"Starting$($script:frame)"} else {$script:displayState}
        $script:icon.Icon=$fresh[$key]
    }
    foreach ($image in $old.Values) { $image.Dispose() }
}
function Set-TrayDisplayState {
    param([string]$State)
    $script:displayState=$State
    Refresh-TrayIcons
    $status.Text=$script:msg.("Tray"+$State)
    $script:icon.Text='HDMI ARC Surround: '+$status.Text
    if ($State -eq 'Starting') {
        $script:icon.Icon=$script:icons["Starting$($script:frame)"]
        if ($script:animation) { $script:animation.Start() }
    } else {
        if ($script:animation) { $script:animation.Stop() }
        $script:frame=0
        $script:icon.Icon=$script:icons[$State]
    }
}
function Update-TrayMenu {
    $running=$script:owned -and $script:owned.Running
    $starting=$null -ne $script:preflight
    $updating=[bool]$script:updatePhase
    $busy=$starting -or $updating
    $state=if ($starting) {'Starting'} else {Get-TrayProcessState $running $script:confirmed}
    Set-TrayDisplayState $state
    $startItem.Enabled=-not ($running -or $busy)
    $stopItem.Enabled=[bool]$running -and -not $updating
    $exitItem.Enabled=-not $busy
    $autoItem.Enabled=-not $busy
    $engineItem.Enabled=-not $busy
    $settingsItem.Enabled=-not $busy
    $logItem.Enabled=-not $busy
    $updateItem.Enabled=-not $busy
    $updateItem.Text=switch ($script:updatePhase) {
        'Checking' { $script:msg.TrayUpdateChecking }
        'Downloading' { $script:msg.TrayUpdateDownloading }
        default { $script:msg.TrayUpdate }
    }

}
function Close-OwnedEncoder {
    if ($script:owned) {
        $script:owned.Dispose()
        $script:owned=$null
    }
    $script:confirmed=$false
    if (-not $script:keepLog -and (Test-Path -LiteralPath $script:log -PathType Leaf)) {
        try { Remove-Item -LiteralPath $script:log -ErrorAction Stop }
        catch { Show-TrayError $_.Exception.Message }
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
    $pending=$script:pending
    if (-not $worker -or -not $pending -or -not $pending.IsCompleted) { return }
    # Claim the completed operation before any code that can pump UI messages.
    $script:preflight=$null
    $script:pending=$null
    $failure=$null
    try {
        $result=@($worker.EndInvoke($pending))
        # A caught terminating error can set HadErrors even when the error
        # stream is empty. A single explicit failure is never a launch plan.
        if ($result.Count -eq 1 -and $result[0].ErrorMessage -is [string] -and
            $result[0].ErrorMessage -and $null -eq $result[0].Plan) {
            $failure=Get-TrayStartErrorMessage $script:msg $result[0].ErrorMessage
            return
        }
        if ($worker.HadErrors -or $result.Count -ne 1 -or
            -not $result[0].Plan -or $result[0].ErrorMessage -or
            $result[0].Logging -isnot [bool]) {
            $detail=($worker.Streams.Error -join '; ')
            if (-not $detail) {
                $detail="Invalid preflight result (count=$($result.Count), HadErrors=$($worker.HadErrors), state=$($worker.InvocationStateInfo.State))."
            }
            throw ('Encoder checks failed: '+$detail)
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
    } catch { $failure=Get-TrayStartErrorMessage $script:msg $_.Exception.Message }
    finally {
        # Restore UI state before displaying a modal warning (nested message loop).
        $worker.Dispose()
        Update-TrayMenu
        if ($failure) { Show-TrayError $failure }
    }
}
function Start-TrayEncoder {
    if ($script:showingError -or $script:preflight -or $script:updatePhase -or ($script:owned -and $script:owned.Running)) { return }
    try {
        Close-OwnedEncoder
        # A separate PowerShell runspace performs the expensive file/endpoint
        # checks. It never owns the UI, starts a process, or updates controls.
        $script:preflight=[PowerShell]::Create()
        [void]$script:preflight.AddScript(({
            param([string]$Root)
            $ErrorActionPreference='Stop'
            try {
                foreach ($name in @('VbCableSetup','Encoder','LocalPackage','ProjectConfig','VbCable',
                        'AudioEndpoints','AudioFormatAssessment','AudioConfiguration','TraySupport')) {
                    . (Join-Path $Root ('src\'+$name+'.ps1'))
                }
                $config=Read-ProjectConfig $Root
                [pscustomobject]@{Plan=(Get-EncoderLaunchPlan $Root $config);Logging=$config.runtime.logging;ErrorMessage=$null}
            } catch {
                # Return the original message, not the EndInvoke exception wrapper.
                [pscustomobject]@{Plan=$null;Logging=$false;ErrorMessage=$_.Exception.Message}
            }
        }).ToString()).AddArgument($root)
        $script:pending=$script:preflight.BeginInvoke()
        # A previous observation failure may have stopped this timer.
        if ($script:timer) { $script:timer.Start() }
        Update-TrayMenu
    } catch {
        if ($script:preflight) { $script:preflight.Dispose(); $script:preflight=$null }
        $script:pending=$null
        Update-TrayMenu
        Show-TrayError (Get-TrayStartErrorMessage $script:msg $_.Exception.Message)
    }
}

function Show-TrayUpdateInfo([string]$Message) {
    [void][Windows.Forms.MessageBox]::Show($Message,'HDMI ARC Surround',
        [Windows.Forms.MessageBoxButtons]::OK,[Windows.Forms.MessageBoxIcon]::Information)
}
function Confirm-TrayUpdate($Plan) {
    [Windows.Forms.MessageBox]::Show((Get-UpdateDialogText $script:msg $Plan),'HDMI ARC Surround',
        [Windows.Forms.MessageBoxButtons]::YesNo,[Windows.Forms.MessageBoxIcon]::Question,
        [Windows.Forms.MessageBoxDefaultButton]::Button2) -eq [Windows.Forms.DialogResult]::Yes
}
function Stop-TrayForUpdate {
    # Never force-stop for an update. The user can retry after stopping manually.
    if ($script:owned -and $script:owned.Running -and -not $script:owned.StopGracefully(3000)) { return $false }
    # Preserve the log during update shutdown even if the user's logging
    # preference is disabled. The preference itself is not changed.
    $script:keepLog=$true
    Close-OwnedEncoder
    return $true
}
function Start-TrayUpdateWorker {
    param([ValidateSet('Checking','Downloading')][string]$Phase,$Plan)
    $script:updatePhase=$Phase
    $worker=[PowerShell]::Create()
    try {
        [void]$worker.AddScript(({
            param([string]$Root,[string]$Phase,$Plan)
            $ErrorActionPreference='Stop'
            try {
                foreach ($name in @('LocalPackage','Encoder','VbCableSetup','ProjectConfig','UpdateManifest','UpdateDiscovery','UpdateTransaction')) {
                    . (Join-Path $Root ('src\'+$name+'.ps1'))
                }
                $value=if ($Phase -ceq 'Checking') {
                    $check=Get-UpdateCheck $Root
                    if ($check.State -ceq 'Ready') {
                        Assert-UpdateTransactionManifests $check.PreviousManifest $check.TargetManifest
                    }
                    $check
                } else { Get-PreparedUpdate $Plan }
                [pscustomobject]@{Value=$value;ErrorMessage=$null}
            } catch { [pscustomobject]@{Value=$null;ErrorMessage=$_.Exception.Message} }
        }).ToString()).AddArgument($root).AddArgument($Phase).AddArgument($Plan)
        $script:updatePending=$worker.BeginInvoke()
        $script:updateWorker=$worker
        if ($script:timer) { $script:timer.Start() }
        Update-TrayMenu
    } catch {
        $script:updateWorker=$null; $script:updatePending=$null
        $worker.Dispose()
        throw
    }
}
function Start-TrayUpdate {
    if ($script:showingError -or $script:preflight -or $script:updatePhase) { return }
    try { Start-TrayUpdateWorker 'Checking' $null }
    catch {
        $script:updatePhase=$null
        Update-TrayMenu
        Show-TrayError ($script:msg.TrayUpdateCheckFailed -f (Get-UpdateErrorText $script:msg $_.Exception.Message))
    }
}
function Exit-TrayForUpdate { [Windows.Forms.Application]::ExitThread() }
function Complete-TrayUpdate {
    $worker=$script:updateWorker; $pending=$script:updatePending
    if (-not $worker -or -not $pending -or -not $pending.IsCompleted) { return }
    $phase=$script:updatePhase
    # Claim completion before any modal dialog pumps the WinForms timer.
    $script:updateWorker=$null; $script:updatePending=$null
    $failure=$null
    $key=if ($phase -ceq 'Checking') {'TrayUpdateCheckFailed'} else {'TrayUpdateDownloadFailed'}
    try {
        try {
            $result=@($worker.EndInvoke($pending))
            if ($result.Count -eq 1 -and $result[0].ErrorMessage -is [string] -and
                $result[0].ErrorMessage -and $null -eq $result[0].Value) { throw $result[0].ErrorMessage }
            if ($worker.HadErrors -or $result.Count -ne 1 -or -not $result[0].Value -or $result[0].ErrorMessage) {
                $detail=($worker.Streams.Error -join '; ')
                if (-not $detail) { $detail='Invalid update worker result.' }
                throw $detail
            }
            $value=$result[0].Value
        } finally { $worker.Dispose() }
        if ($phase -ceq 'Checking') {
            switch -CaseSensitive ($value.State) {
                'NoUpdate' { Show-TrayUpdateInfo ($script:msg.TrayUpdateNoUpdate -f $value.CurrentVersion) }
                'Conflict' { Show-TrayError (Get-UpdateConflictText $script:msg $value) }
                'Ready' {
                    if (Confirm-TrayUpdate $value) {
                        $key='TrayUpdateDownloadFailed'
                        Start-TrayUpdateWorker 'Downloading' $value
                    }
                }
                default { throw 'Unexpected update plan state.' }
            }
        } else {
            if ($phase -cne 'Downloading' -or -not $value.Previous -or -not $value.Target -or $value.Payloads -isnot [hashtable]) {
                throw 'Invalid prepared update.'
            }
            # Import the validation/serialization dependencies only for the
            # handoff, not during normal tray startup.
            . (Join-Path $root 'src\UpdateManifest.ps1')
            . (Join-Path $root 'src\UpdateTransaction.ps1')
            if (-not (Stop-TrayForUpdate)) { Show-TrayError $script:msg.TrayUpdateStopFailed; return }
            $key='TrayUpdateHandoffFailed'
            Start-UpdateHandoff $root $Language $value
            $script:updateHandoff=$true
            Exit-TrayForUpdate
        }
    } catch { $failure=$script:msg.$key -f (Get-UpdateErrorText $script:msg $_.Exception.Message) }
    finally {
        if (-not $script:updateWorker -and -not $script:updateHandoff) {
            $script:updatePhase=$null
            Update-TrayMenu
        }
        if ($failure) { Show-TrayError $failure }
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
    [void](Assert-SupportedInstallationPath $root $script:msg.LocalAsciiPath)
    Add-Type -Path (Join-Path $root 'src\OwnedEncoder.cs')
    Add-Type -Path (Join-Path $root 'src\TrayIcons.cs') -ReferencedAssemblies System.Drawing
    Add-Type -Path (Join-Path $root 'src\TrayMenu.cs') -ReferencedAssemblies System.Drawing,System.Windows.Forms
    Refresh-TrayIcons
    try { Set-LocalStartup $root $config.runtime.start_with_windows } catch { Show-TrayError $_.Exception.Message }
    $menu=New-Object HdmiArcSurround.TrayMenu
    $menu.AddHeader((Get-TrayVersionHeader $root),$script:msg.TrayStopped)
    $status=$menu.Items[1]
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
    $updateItem=$menu.Items.Add($script:msg.TrayUpdate)
    [void]$menu.Items.Add((New-Object Windows.Forms.ToolStripSeparator))
    $exitItem=$menu.Items.Add($script:msg.TrayExit)
    $menu.SetGlyph($startItem,'Play')
    $menu.SetGlyph($stopItem,'Stop')
    $menu.SetGlyph($autoItem,'Toggle')
    $menu.SetGlyph($engineItem,'Toggle')
    $menu.SetGlyph($settingsItem,'Settings')
    $menu.SetGlyph($logItem,'Log')
    $menu.SetGlyph($updateItem,'Update')
    $menu.SetGlyph($exitItem,'Exit')
    $menu.Add_Opening({ Refresh-TrayIcons })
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
    $updateItem.Add_Click({ Start-TrayUpdate })
    $exitItem.Add_Click({
        try {
            if (Stop-TrayEncoder) { [Windows.Forms.Application]::ExitThread() }
        } catch { Show-TrayError $_.Exception.Message }
    })
    $script:icon=New-Object Windows.Forms.NotifyIcon
    $script:icon.ContextMenuStrip=$menu
    $script:icon.Icon=$script:icons['Stopped']
    $script:icon.Visible=$true
    $script:animation=New-Object Windows.Forms.Timer
    $script:animation.Interval=150
    $script:animation.Add_Tick({
        if ($script:displayState -ne 'Starting') { $script:animation.Stop(); return }
        $script:frame=($script:frame+1)%[HdmiArcSurround.TrayIcons]::FrameCount
        $script:icon.Icon=$script:icons["Starting$($script:frame)"]
    })
    Update-TrayMenu
    # Observe only the owned child; no device/process-list polling or recovery.
    $script:timer=New-Object Windows.Forms.Timer
    $script:timer.Interval=500
    $script:timer.Add_Tick({
        try {
            if ($script:preflight) { Complete-TrayPreflight; return }
            if ($script:updateWorker) { Complete-TrayUpdate }
            if ($script:updateHandoff) { return }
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
                    if ($script:displayState -ne 'Unverified') { Set-TrayDisplayState 'Unverified' }
                }
            }
        } catch { $script:timer.Stop(); Set-TrayDisplayState 'Unverified'; Show-TrayError $_.Exception.Message }
    })
    $script:timer.Start()
    if ($config.runtime.start_encoder) { Start-TrayEncoder }
    [Windows.Forms.Application]::Run()
} catch { Show-TrayError $_.Exception.Message; exit 1 }
finally {
    if ($script:timer) { $script:timer.Stop(); $script:timer.Dispose() }
    if ($script:preflight) { try { $script:preflight.Stop(); $script:preflight.Dispose() } catch {} }
    if ($script:updateWorker) { try { $script:updateWorker.Stop(); $script:updateWorker.Dispose() } catch {} }
    if ($script:animation) { $script:animation.Stop(); $script:animation.Dispose() }
    if ($script:icon) { $script:icon.Visible=$false; $script:icon.Dispose() }
    foreach ($image in $script:icons.Values) { $image.Dispose() }
    if ($menu) { $menu.Dispose() }
    try { Close-OwnedEncoder } catch {}
    Exit-LocalAppLock $lock
}
} catch {
    Add-Type -AssemblyName System.Windows.Forms
    [void][Windows.Forms.MessageBox]::Show($_.Exception.Message,'HDMI ARC Surround')
    exit 1
} finally { Exit-UpdateLock $entryLock }

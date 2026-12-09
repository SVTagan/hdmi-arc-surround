# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan

# Shared user-session lock: do not configure, remove, or start a second tray
# while any of these operations owns the application.
function Enter-LocalAppLock {
    $mutex=New-Object Threading.Mutex($false,'Local\HDMI-ARC-Surround-v1')
    try {
        try { $acquired=$mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $acquired=$true }
        if ($acquired) { return $mutex }
        $mutex.Dispose()
    } catch { $mutex.Dispose(); throw }
}
function Exit-LocalAppLock {
    param($Lock)
    if ($Lock) { $Lock.ReleaseMutex(); $Lock.Dispose() }
}

function Get-LocalLauncherPath {
    param([string]$Root)
    Join-Path $Root 'HDMI ARC Surround.exe'
}

function Build-LocalTrayLauncher {
    param([string]$Root)
    $target=Get-LocalLauncherPath $Root
    if (Test-Path -LiteralPath $target) {
        $item=Get-Item -LiteralPath $target
        if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw 'Invalid tray launcher path.'
        }
    }
    # The framework compiler is part of the installed Windows .NET Framework.
    $compiler=Join-Path ([Runtime.InteropServices.RuntimeEnvironment]::GetRuntimeDirectory()) 'csc.exe'
    $source=Join-Path $Root 'src\TrayLauncher.cs'
    $temp=Join-Path $Root ('.launcher-'+[guid]::NewGuid().ToString('N')+'.exe')
    $backup=$temp+'.bak'
    try {
        & $compiler /nologo /target:winexe /platform:x64 /optimize+ /reference:System.Windows.Forms.dll "/out:$temp" $source
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $temp -PathType Leaf)) { throw 'Tray launcher compilation failed.' }
        if (Test-Path -LiteralPath $target) {
            [IO.File]::Replace($temp,$target,$backup)
            Remove-Item -LiteralPath $backup -ErrorAction Stop
        } else { [IO.File]::Move($temp,$target) }
    } finally { if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Force } }
}

function Test-LocalStartupIdentity {
    param($Shortcut,[string]$Root,[string]$PowerShellPath)
    if ($Shortcut.WorkingDirectory -ine $Root) { return $false }
    if ($Shortcut.TargetPath -ieq (Get-LocalLauncherPath $Root) -and -not $Shortcut.Arguments) { return $true }
    # Recognize the previous version so it can be migrated or removed.
    $old='-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "{0}"' -f (Join-Path $Root 'tools\Start-Local.ps1')
    $Shortcut.TargetPath -ieq $PowerShellPath -and $Shortcut.Arguments -ceq $old
}
function Set-LocalStartup {
    param([string]$Root,[bool]$Enabled)
    $folder=[Environment]::GetFolderPath('Startup')
    if (-not $folder -or -not (Test-Path -LiteralPath $folder -PathType Container)) { throw 'Startup folder unavailable.' }
    $path=Join-Path $folder 'HDMI ARC Surround.lnk'
    $ps=Join-Path $PSHOME 'powershell.exe'
    if (-not $Enabled -and -not (Test-Path -LiteralPath $path)) { return }
    $shell=New-Object -ComObject WScript.Shell
    $shortcut=$null
    try {
        if (Test-Path -LiteralPath $path) {
            $shortcut=$shell.CreateShortcut($path)
            if (-not (Test-LocalStartupIdentity $shortcut $Root $ps)) {
                if ($Enabled) { throw 'Startup shortcut belongs to another installation.' }
                return
            }
            if (-not $Enabled) { Remove-Item -LiteralPath $path -ErrorAction Stop; return }
            if ($shortcut.TargetPath -ieq (Get-LocalLauncherPath $Root)) { return }
        }
        $launcher=Get-LocalLauncherPath $Root
        if (-not (Test-Path -LiteralPath $launcher -PathType Leaf)) { throw 'Run Configure.bat to create the tray launcher.' }
        if (-not $shortcut) { $shortcut=$shell.CreateShortcut($path) }
        $shortcut.TargetPath=$launcher
        $shortcut.Arguments=''
        $shortcut.WorkingDirectory=$Root
        $shortcut.WindowStyle=1
        $shortcut.Description='HDMI ARC Surround'
        $shortcut.Save()
    } finally {
        if ($shortcut) { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($shortcut) }
        [void][Runtime.InteropServices.Marshal]::ReleaseComObject($shell)
    }
}

# Keep the existing output validity gate; classify the reason for a refusal.
function Get-SavedOutputState {
    param([string]$Id,[AllowEmptyCollection()][object[]]$Inventory=@())
    $outputs=@($Inventory | Where-Object Id -CEQ $Id)
    if ($outputs.Count -ne 1) { return 'TrayHdmiUnavailable' }
    $e=$outputs[0]
    if ($e.State -ne 1 -or $e.Flow -ne 'Render' -or $e.VbCable -ne 'Other' -or
        $e.ActivationHResult -ne '0x00000000') { return 'TrayHdmiUnavailable' }
    if ($e.Ac3At48k.State -eq 'Unsupported') { return 'TrayAc3Unsupported' }
    if (-not (Test-EncoderOutputStillValid $e $Inventory)) { return 'TrayAc3Unknown' }
    'Ready'
}

function Get-TrayStartErrorMessage {
    param($Messages,[string]$Reason)
    if ($Reason -cin @('TrayHdmiUnavailable','TrayAc3Unsupported','TrayAc3Unknown')) {
        return [string]$Messages.$Reason
    }
    $Messages.StartReconfigure+' '+$Reason
}

function Get-EncoderLaunchPlan {
    param([string]$Root,$Config)
    Assert-LocalInstallation $Root
    if (Test-Path -LiteralPath (Join-Path $Root '.restart-pending')) { throw 'Restart Windows and run Configure.bat.' }
    if (@(Get-Process -Name engine -ErrorAction SilentlyContinue).Count) { throw 'An encoder process is already running.' }
    $dir=Join-Path $Root 'runtime\encoder'
    [void](Assert-PlainLocalDirectory $dir)
    Assert-EncoderLaunchFiles $dir
    $inventory=@(Get-AudioEndpointInventory)
    $pair=Get-VbConfigurationSnapshot -Inventory $inventory -RenderId $Config.audio.render.id -CaptureId $Config.audio.capture.id
    if (-not ('HdmiArcSurround.CaptureFormatPolicy' -as [type])) {
        Add-Type -Path (Join-Path $Root 'src\CaptureFormatPolicy.cs')
    }
    if ((Get-VbFormatPlan $pair).State -ne 'Ready') { throw 'Audio formats are not ready; run Configure.bat.' }
    $outputState=Get-SavedOutputState $Config.audio.output.id $inventory
    if ($outputState -ne 'Ready') { throw $outputState }
    $outputs=@($inventory | Where-Object Id -CEQ $Config.audio.output.id)
    $native=New-EncoderConfigText $pair.Capture.Id $outputs[0].Id
    $path=Join-Path $dir 'hdmi-arc-surround.conf'
    if (-not (Test-Path -LiteralPath $path -PathType Leaf) -or [IO.File]::ReadAllText($path) -cne $native) {
        $temp=Join-Path $dir ('.config-'+[guid]::NewGuid().ToString('N'))
        $backup=$temp+'.bak'
        try {
            [IO.File]::WriteAllText($temp,$native,[Text.Encoding]::ASCII)
            if (Test-Path -LiteralPath $path) {
                [IO.File]::Replace($temp,$path,$backup)
                Remove-Item -LiteralPath $backup -ErrorAction Stop
            } else { [IO.File]::Move($temp,$path) }
        } finally { if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Force } }
    }
    [pscustomobject]@{Directory=$dir;Pair=$pair;Output=$outputs[0]}
}

function Get-TrayProcessState {
    param([bool]$Running,[bool]$StartupConfirmed)
    if (-not $Running) { return 'Stopped' }
    if ($StartupConfirmed) { return 'Running' }
    'Starting'
}

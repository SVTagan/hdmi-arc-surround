# SPDX-License-Identifier: GPL-3.0-only
# Short-lived tray handoff process. The parent owns the tray lock until exit.
[CmdletBinding()]
param([Parameter(Mandatory)][int]$ParentId,[Parameter(Mandatory)][long]$ParentTicks,
    [ValidateSet('ru','en')][string]$Language='en')
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$parent=$null; $lock=$null; $acknowledged=$false; $msg=$null; $result=$null; $failure=$null
try {
    $parent=[Diagnostics.Process]::GetProcessById($ParentId)
    # Force a handle to the exact process, before acknowledging receipt.
    $null=$parent.Handle
    if ($ParentId -eq $PID -or $parent.StartTime.ToUniversalTime().Ticks -ne $ParentTicks -or
        $parent.SessionId -ne [Diagnostics.Process]::GetCurrentProcess().SessionId) { throw 'Invalid tray process identity.' }
    $reader=[Console]::In
    $buffer=New-Object char[] 8192
    $builder=New-Object Text.StringBuilder
    while (($n=$reader.Read($buffer,0,$buffer.Length)) -gt 0) {
        if ($builder.Length+$n -gt 24MB) { throw 'Update handoff exceeds limit.' }
        [void]$builder.Append($buffer,0,$n)
    }
    if (-not $builder.Length) { throw 'Empty update handoff.' }
    [Console]::Out.WriteLine('HDMI-UPDATE-READY-1')
    [Console]::Out.Flush()
    $acknowledged=$true
    if (-not $parent.WaitForExit(30000)) { throw 'Tray process did not exit; update cancelled.' }
    . (Join-Path $root 'src\UpdateGuard.ps1')
    $lock=Enter-UpdateLock
    if (-not $lock) { throw 'Another application operation is active; update cancelled.' }
    Assert-NoPendingUpdate $root
    # Keep the original localized strings in memory; the locale files themselves
    # may be replaced or restored during the transaction.
    $msg=Get-Content -LiteralPath (Join-Path $root "locales\$Language.json") -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($name in @('LocalPackage','Encoder','VbCableSetup','ProjectConfig','UpdateManifest','UpdateDiscovery','UpdateTransaction','UpdateUi')) {
        . (Join-Path $root ('src\'+$name+'.ps1'))
    }
    $prepared=ConvertFrom-UpdateHandoff $builder.ToString()
    $result=Invoke-PreparedUpdate $root $prepared
    if ($result.State -cne 'Updated') { throw 'Unexpected update result.' }
} catch { $failure=$_.Exception.Message }
finally {
    if ($lock) { Exit-UpdateLock $lock }
    if ($parent) { $parent.Dispose() }
}
# Before acknowledgement the caller reports transfer failure; never show a
# second warning from the child. After acknowledgement the child owns feedback.
if (-not $acknowledged) { exit 1 }
Add-Type -AssemblyName System.Windows.Forms
function Show-UpdateResult([string]$Text,[Windows.Forms.MessageBoxIcon]$Icon) {
    [void][Windows.Forms.MessageBox]::Show($Text,'HDMI ARC Surround',[Windows.Forms.MessageBoxButtons]::OK,$Icon)
}
if (-not $msg) {
    # Early handoff failures must not import mutable files outside the lock.
    $fallback=if ($Language -ceq 'ru') { 'Не удалось применить обновление. Запустите приложение обычным способом.' } else { 'Unable to apply the update. Start the application normally.' }
    Show-UpdateResult ($fallback+[Environment]::NewLine+$failure) Warning
    exit 1
}
if ($failure) {
    $detail=if (Get-Command Get-UpdateErrorText -ErrorAction SilentlyContinue) { Get-UpdateErrorText $msg $failure } else { $failure }
    $key=if (Test-Path -LiteralPath (Join-Path $root '.update-transaction')) {'TrayUpdateRecoveryRequired'} else {'TrayUpdateApplyFailed'}
    Show-UpdateResult ($msg.$key -f $detail) Warning
    exit 1
}
if ($result.CleanupWarning) {
    Show-UpdateResult ($msg.TrayUpdateCleanupWarning -f (Get-UpdateErrorText $msg $result.CleanupWarning)) Warning
}
Show-UpdateResult ($msg.TrayUpdateApplied -f $result.Version) Information
try {
    Start-Process -FilePath (Join-Path $root 'HDMI ARC Surround.exe') -WorkingDirectory $root -ErrorAction Stop
} catch { Show-UpdateResult ($msg.TrayUpdateRestartFailed -f (Get-UpdateErrorText $msg $_.Exception.Message)) Warning; exit 1 }
exit 0

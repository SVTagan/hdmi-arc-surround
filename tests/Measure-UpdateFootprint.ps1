# SPDX-License-Identifier: GPL-3.0-only
# Informational measurement only: no tray, audio devices, network or drivers.
# Do not impose a CI RAM/timing threshold on shared virtual machines.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$start=[IO.File]::ReadAllText((Join-Path $root 'tools\Start-Local.ps1'))
$boundary=$start.IndexOf('Add-Type -AssemblyName System.Windows.Forms,System.Drawing')
if ($boundary -lt 0) { throw 'Tray import boundary missing.' }
$prefix=$start.Substring(0,$boundary)
if ($prefix -match 'src\\Update(Manifest|Discovery|Transaction)\.ps1') { throw 'Network/update transaction modules loaded eagerly.' }
Write-Host 'PASS ordinary tray startup does not import network and transaction modules'
foreach ($name in @('VbCableSetup','Encoder','LocalPackage','ProjectConfig','VbCable','AudioEndpoints','AudioFormatAssessment','AudioConfiguration','TraySupport')) {
    . (Join-Path $root ('src\'+$name+'.ps1'))
}
$process=[Diagnostics.Process]::GetCurrentProcess()
try {
    [GC]::Collect(); [GC]::WaitForPendingFinalizers(); [GC]::Collect()
    $process.Refresh()
    $beforePrivate=$process.PrivateMemorySize64
    $beforeWorking=$process.WorkingSet64
    $clock=[Diagnostics.Stopwatch]::StartNew()
    . (Join-Path $root 'src\UpdateGuard.ps1')
    . (Join-Path $root 'src\UpdateUi.ps1')
    $clock.Stop()
    $milliseconds=$clock.Elapsed.TotalMilliseconds
    [GC]::Collect(); [GC]::WaitForPendingFinalizers(); [GC]::Collect()
    $process.Refresh()
    Write-Host ('METRIC import_ms={0:F2}; private_before={1}; private_after={2}; working_before={3}; working_after={4}' -f $milliseconds,$beforePrivate,$process.PrivateMemorySize64,$beforeWorking,$process.WorkingSet64)
} finally { $process.Dispose() }

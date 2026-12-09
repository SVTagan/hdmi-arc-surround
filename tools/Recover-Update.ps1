# SPDX-License-Identifier: GPL-3.0-only
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'src\UpdateGuard.ps1')
$lock=$null
try {
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    if ((New-Object Security.Principal.WindowsPrincipal($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Run recovery without administrator rights.' }
    $lock=Enter-UpdateLock
    if (-not $lock) { throw 'Close HDMI ARC Surround before recovery.' }
    $result=Repair-UpdateTransaction $root
    Write-Host "Recovery: $result"
    exit 0
} catch { Write-Error $_; exit 1 }
finally { Exit-UpdateLock $lock }

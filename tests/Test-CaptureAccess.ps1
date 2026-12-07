# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
$ErrorActionPreference='Stop'
Add-Type -Path (Join-Path $PSScriptRoot '..\src\CoreAudio.cs')
function Assert-Equal($Name,$Actual,$Expected) {
    if ($Actual -ne $Expected) { throw "$Name failed: $Actual != $Expected" }
    Write-Host "PASS $Name"
}
Assert-Equal 'capture S_OK' ([HdmiArcSurround.CoreAudio]::ClassifyCaptureAccess(0)) Allowed
Assert-Equal 'capture access denied' ([HdmiArcSurround.CoreAudio]::ClassifyCaptureAccess(-2147024891)) AccessDenied
Assert-Equal 'capture unsupported not privacy denial' ([HdmiArcSurround.CoreAudio]::ClassifyCaptureAccess(-2004287480)) Unknown
Assert-Equal 'capture positive status not success' ([HdmiArcSurround.CoreAudio]::ClassifyCaptureAccess(1)) Unknown
$bad=$false
try { [void][HdmiArcSurround.CoreAudio]::TestCaptureAccess('{0.0.0.00000000}.{00000000-0000-0000-0000-000000000000}') } catch { $bad=$true }
Assert-Equal 'render ID rejected before COM' $bad $true
$tokens=$null;$errors=$null
[void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot '..\tools\Configure-VbCableAudio.ps1'),[ref]$tokens,[ref]$errors)
Assert-Equal 'configuration and capture script syntax' @($errors).Count 0

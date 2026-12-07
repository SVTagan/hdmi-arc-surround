# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\src\LocalPackage.ps1')
function Assert-Equal($Name,$Actual,$Expected) {
    if ($Actual -ne $Expected) { throw "$Name failed: $Actual != $Expected" }
    Write-Host "PASS $Name"
}
Assert-Equal 'no pending boot' (Get-LocalResumeState '' '200') Continue
Assert-Equal 'same boot blocked' (Get-LocalResumeState '200' '200') RestartRequired
Assert-Equal 'new boot resumes' (Get-LocalResumeState '200' '300') Continue
Assert-Equal 'older boot unknown' (Get-LocalResumeState '200' '100') Unknown
Assert-Equal 'invalid marker unknown' (Get-LocalResumeState 'x' '300') Unknown
Assert-Equal 'driver success' (Get-LocalPhaseState 0 -DriverPhase) Continue
Assert-Equal 'driver reboot boundary' (Get-LocalPhaseState 4 -DriverPhase) RestartRequired
Assert-Equal 'driver failure stops' (Get-LocalPhaseState 2 -DriverPhase) Stop
Assert-Equal 'audio refusal stops' (Get-LocalPhaseState 3) Stop
Assert-Equal 'non-driver 4 stops' (Get-LocalPhaseState 4) Stop
Assert-Equal 'runtime not copied' ('runtime' -notin (Get-LocalPackageFiles)) $true
Assert-Equal 'vendor included' ('vendor' -in (Get-LocalPackageFiles)) $true
foreach ($name in @('Install-Local.ps1','Configure-Local.ps1','Build-LocalPackage.ps1','Test-Encoder.ps1')) {
    $tokens=$null;$errors=$null
    [void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot "..\tools\$name"),[ref]$tokens,[ref]$errors)
    Assert-Equal "$name syntax" @($errors).Count 0
}

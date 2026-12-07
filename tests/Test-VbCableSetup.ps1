# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 SVTagan
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\src\VbCableSetup.ps1')

function Assert-Equal {
    param([string]$Name, $Actual, $Expected)
    if ($Actual -ne $Expected) { throw "$Name failed: $Actual != $Expected" }
    Write-Host "PASS $Name"
}
$vendor = 'BUREL VINCENT Entrepreneur individuel'
$ms = 'Microsoft Windows Hardware Compatibility Publisher'
Assert-Equal 'valid setup signer' (Test-VbCableSigner 'VBCABLE_Setup_x64.exe' 'Valid' $vendor) $true
Assert-Equal 'wrong setup signer' (Test-VbCableSigner 'VBCABLE_Setup_x64.exe' 'Valid' $ms) $false
Assert-Equal 'invalid setup signature' (Test-VbCableSigner 'VBCABLE_Setup_x64.exe' 'HashMismatch' $vendor) $false
Assert-Equal 'SYS vendor embedded' (Test-VbCableSigner 'vbaudio_cable64_win10.sys' 'Valid' $vendor) $true
Assert-Equal 'SYS Microsoft catalog' (Test-VbCableSigner 'vbaudio_cable64_win10.sys' 'Valid' $ms) $true
Assert-Equal 'CAT Microsoft' (Test-VbCableSigner 'vbaudio_cable64_win10.cat' 'Valid' $ms) $true
Assert-Equal 'CAT wrong signer' (Test-VbCableSigner 'vbaudio_cable64_win10.cat' 'Valid' $vendor) $false
Assert-Equal 'unknown file' (Test-VbCableSigner 'other.exe' 'Valid' $vendor) $false
Assert-Equal 'Russia' (Get-VbCableSetupLanguage auto 203) 'ru'
Assert-Equal 'Belarus' (Get-VbCableSetupLanguage auto 29) 'ru'
Assert-Equal 'Kazakhstan' (Get-VbCableSetupLanguage auto 137) 'ru'
Assert-Equal 'other region' (Get-VbCableSetupLanguage auto 244) 'en'
Assert-Equal 'missing region' (Get-VbCableSetupLanguage auto) 'en'
Assert-Equal 'manual override' (Get-VbCableSetupLanguage en 203) 'en'

$temp = Join-Path ([IO.Path]::GetTempPath()) ('vbcable-test-' + [guid]::NewGuid().ToString('N'))
try {
    $rejected = $false
    try { Assert-VbCableArchive -Path $temp } catch { $rejected = $true }
    Assert-Equal 'missing archive rejected' $rejected $true
    Set-Content -LiteralPath $temp -Value 'not Pack46'
    $rejected = $false
    try { Assert-VbCableArchive -Path $temp } catch { $rejected = $true }
    Assert-Equal 'wrong hash rejected' $rejected $true
}
finally { if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Force } }

$en = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\locales\en.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$ru = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\locales\ru.json') -Raw -Encoding UTF8 | ConvertFrom-Json
Assert-Equal 'locale key parity' (($en.PSObject.Properties.Name | Sort-Object) -join ',') (($ru.PSObject.Properties.Name | Sort-Object) -join ',')

# Stub Windows inventory: no actual driver setup or UAC in CI.
$script:storeCalls = 0
$script:mediaState = 'ReadyForEndpointCheck'
function Get-VbCableMediaInventory { param([switch]$IncludeNonPresent) }
function Get-VbCableMediaAssessment { param($Inventory) @{ State=$script:mediaState } }
function Get-VbCablePackageInventory { $script:storeCalls++; 'fixture' }
function Get-VbCablePackageAssessment { param($Inventory) @{ State='NotPresent' } }
. (Join-Path $PSScriptRoot '..\src\VbCablePackage.ps1')
# Dot-sourcing defines the real functions; override only inventory and assessment for this fixture.
function Get-VbCablePackageInventory { $script:storeCalls++; 'fixture' }
function Get-VbCablePackageAssessment { param($Inventory) @{ State='NotPresent' } }
Assert-Equal 'existing driver skips DISM' (Get-VbCableSetupDecision -IncludeDriverStore) 'SkipToEndpointCheck'
Assert-Equal 'DISM not invoked' $script:storeCalls 0
$script:mediaState = 'NotPresent'
Assert-Equal 'missing requires inventory' (Get-VbCableSetupDecision) 'NeedInventory'
Assert-Equal 'no elevation path does not query DISM' $script:storeCalls 0
Assert-Equal 'confirmed absence offers setup' (Get-VbCableSetupDecision -IncludeDriverStore) 'OfferSetup'
Assert-Equal 'DISM queried once' $script:storeCalls 1


# Pure result protocol and elevation arguments; no real UAC or Setup.
foreach ($fixture in @(
    @{Code=0;Key='Skip';Exit=0}, @{Code=2;Key='Blocked';Exit=2},
    @{Code=20;Key='ArchiveCopyFailed';Exit=1}, @{Code=28;Key='ArchiveMissing';Exit=1}, @{Code=29;Key='ArchiveHashFailed';Exit=1}, @{Code=21;Key='ExtractFailed';Exit=1},
    @{Code=22;Key='SignatureFailed';Exit=1}, @{Code=23;Key='SetupFailed';Exit=1},
    @{Code=24;Key='SetupUncertain';Exit=2}, @{Code=25;Key='InstalledPendingRestart';Exit=4},
    @{Code=26;Key='WorkerFailed';Exit=1}, @{Code=27;Key='VerifiedOnly';Exit=0},
    @{Code=99;Key='WorkerFailed';Exit=1}, @{Code=1025;Key='InstalledPendingRestart';Exit=4}
)) {
    $r = Get-VbCableWorkerResult $fixture.Code
    Assert-Equal "worker $($fixture.Code) message" $r.Key $fixture.Key
    Assert-Equal "worker $($fixture.Code) exit" $r.ExitCode $fixture.Exit
    Assert-Equal "worker $($fixture.Code) locale exists" ($null -ne $ru.PSObject.Properties[$r.Key] -and $null -ne $en.PSObject.Properties[$r.Key]) $true
}
Assert-Equal 'cleanup warning' (Get-VbCableWorkerResult 1025).Cleanup $true
Assert-Equal 'signature failure not verified' (Get-VbCableWorkerResult 22).Signatures $false
Assert-Equal 'archive failure not verified' (Get-VbCableWorkerResult 20).Hash $false
Assert-Equal 'setup success verified' (Get-VbCableWorkerResult 25).Signatures $true
Assert-Equal 'absolute quoted worker arguments' (Get-VbCableElevationArguments 'D:\Folder with spaces\Install-VbCable.ps1' ru Silent) '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "D:\Folder with spaces\Install-VbCable.ps1" -Language ru -Mode Silent -ElevatedWorker'

$dev = @{InstanceId='ROOT\MEDIA\0000';Version='3.5.2.0'}
$m = @{State='ReadyForEndpointCheck';MatchingCount=1;HealthyCount=1;UnidentifiedCount=0;Warnings=@();Devices=@($dev)}
$s = @{State='Present';PackageCount=1;UncertainCount=0;Packages=@(@{Version='3.5.2.0'})}
Assert-Equal 'fresh installation accepted' (Test-VbCableFreshInstallation $m $m $s) $true
$m.MatchingCount=2
Assert-Equal 'duplicate fresh device rejected' (Test-VbCableFreshInstallation $m $m $s) $false
$m.MatchingCount=1
$s.UncertainCount=1
Assert-Equal 'uncertain fresh package rejected' (Test-VbCableFreshInstallation $m $m $s) $false
$s.UncertainCount=0
$dev.Version='3.5.1.0'
Assert-Equal 'unexpected fresh driver version rejected' (Test-VbCableFreshInstallation $m $m $s) $false
$dev.Version='3.5.2.0'
$m.Warnings=@('IncompleteMediaInventory')
Assert-Equal 'fresh media warning rejected' (Test-VbCableFreshInstallation $m $m $s) $false

$absent=[pscustomobject]@{State='NotPresent'}
$unknown=[pscustomobject]@{State='Unknown'}
Assert-Equal 'remove absent cable' (Get-VbCableRemovalDecision $absent $absent $absent) 'Absent'
Assert-Equal 'remove unknown cable blocked' (Get-VbCableRemovalDecision $unknown $absent $absent) 'Blocked'

Assert-Equal 'restart encodes confirmed INF' (Get-VbCableRemovalRestartCode 'oem28.inf') 10028
Assert-Equal 'restart decodes INF' (Get-VbCableRemovalPublishedName 10028) 'oem28.inf'
Assert-Equal 'unknown INF uses generic restart' (Get-VbCableRemovalRestartCode 'other.inf') 4
Assert-Equal 'out of range INF uses generic restart' (Get-VbCableRemovalRestartCode 'oem1000000.inf') 4
Assert-Equal 'ordinary restart no INF' (Get-VbCableRemovalPublishedName 4) $null
Assert-Equal 'error no INF' (Get-VbCableRemovalPublishedName 2) $null

# Real localized report generation and disk round-trip, without UAC.
$reportDir=Join-Path ([IO.Path]::GetTempPath()) ('hdmi-report-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($reportDir)
try {
    foreach ($lang in @('ru','en')) {
        $messages=Get-Content -LiteralPath (Join-Path $PSScriptRoot "..\locales\$lang.json") -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($code in @(10028,4)) {
            $path=Join-Path $reportDir "$lang-$code.txt"
            Write-VbCableCleanupReport -Path $path -Messages $messages -WorkerCode $code
            $body=[IO.File]::ReadAllText($path)
            $name=if ($code -eq 4) { $messages.RemoveInfUnknown } else { 'oem28.inf' }
            $expected=$messages.RemoveCleanupReport.Replace('@@PUBLISHED_INF@@',$name)+[Environment]::NewLine
            Assert-Equal "$lang $code report preserved verbatim" $body $expected
            Assert-Equal "$lang $code report script braces preserved" ($body.Contains('Where-Object { $_.ProviderName') -and $body.Contains('ForEach-Object { $d=$_;')) $true
            Assert-Equal "$lang $code report token resolved" ($body.Contains('@@PUBLISHED_INF@@')) $false
            $refused=$false
            try { Write-VbCableCleanupReport -Path $path -Messages $messages -WorkerCode $code } catch { $refused=$true }
            Assert-Equal "$lang $code report refuses overwrite" $refused $true
        }
    }
    $path=Join-Path $reportDir 'invalid.txt'
    $refused=$false
    try { Write-VbCableCleanupReport -Path $path -Messages $en -WorkerCode 2 } catch { $refused=$true }
    Assert-Equal 'report refuses non-restart result' $refused $true
    Assert-Equal 'invalid report not created' (Test-Path -LiteralPath $path) $false
} finally { Remove-Item -LiteralPath $reportDir -Recurse -Force }

# Mock vendor invocation, including the GUI fallback with no silent arguments.
function Test-VbCableAdministrator { $true }
function Assert-VbCableExtractedPackage { param($Directory) }
function Start-Process {
    param($FilePath,$WorkingDirectory,[switch]$Wait,[switch]$PassThru,$ErrorAction,$ArgumentList)
    $script:vendorArgs = @($ArgumentList | Where-Object { $_ })
    [pscustomobject]@{ExitCode=0}
}
Assert-Equal 'silent vendor return' (Invoke-VbCableVendorSetup -Directory $PSScriptRoot) 0
Assert-Equal 'silent vendor arguments' ($script:vendorArgs -join ' ') '-i -h'
Assert-Equal 'GUI vendor return' (Invoke-VbCableVendorSetup -Directory $PSScriptRoot -Mode Gui) 0
Assert-Equal 'GUI has no silent arguments' $script:vendorArgs.Count 0


# Exercise worker orchestration with in-memory fixtures; no setup, admin, DISM or reboot.
$script:decisions = @('OfferSetup','OfferSetup')
$script:decisionIndex = 0
$script:launches = 0
$script:cleanupCalls = 0
$script:failAt = ''
$script:vendorExit = 0
$script:fresh = $true
function Get-VbCableSetupDecision {
    param([switch]$IncludeDriverStore)
    $d = $script:decisions[$script:decisionIndex]
    $script:decisionIndex++
    return $d
}
function New-VbCableStage { param([switch]$Elevated) 'C:\fixture-stage' }
function Copy-Item { param($LiteralPath,$Destination,$ErrorAction) if ($script:failAt -eq 'copy') { throw 'fixture copy' } }
function Assert-VbCableArchive { param($Path) if ($script:failAt -eq 'hash') { throw 'fixture hash' } }
function Expand-Archive { param($LiteralPath,$DestinationPath,$ErrorAction) if ($script:failAt -eq 'extract') { throw 'fixture extract' } }
function Assert-VbCableExtractedPackage { param($Directory) if ($script:failAt -eq 'signature') { throw 'fixture signature' } }
function Invoke-VbCableVendorSetup { param($Directory,$Mode) $script:launches++; return $script:vendorExit }
function Test-VbCableFreshInstallation { param($Present,$Registered,$Store) return $script:fresh }
function Test-Path { param($LiteralPath,$PathType,$ErrorAction) return (-not ($script:failAt -eq 'missing' -and $PathType -eq 'Leaf')) }
function Remove-Item {
    param($LiteralPath,[switch]$Recurse,[switch]$Force,$ErrorAction)
    $script:cleanupCalls++
    if ($script:failAt -eq 'cleanup') { throw 'fixture cleanup' }
}
function Reset-WorkerFixture {
    $script:decisions=@('OfferSetup','OfferSetup')
    $script:decisionIndex=0; $script:launches=0; $script:cleanupCalls=0
    $script:failAt=''; $script:vendorExit=0; $script:fresh=$true
}
Reset-WorkerFixture
Assert-Equal 'worker silent verified detected' (Invoke-VbCableSetupWork -Archive 'fixture.zip') 25
Assert-Equal 'worker launches exactly once' $script:launches 1
Assert-Equal 'worker repeats preflight' $script:decisionIndex 2
Assert-Equal 'worker cleans stage' $script:cleanupCalls 1
Reset-WorkerFixture
$script:decisions=@('ExistingInstallationNeedsAttention')
Assert-Equal 'worker staged package blocks' (Invoke-VbCableSetupWork -Archive 'fixture.zip') 2
Assert-Equal 'blocked worker no launch' $script:launches 0
Reset-WorkerFixture
$script:decisions=@('OfferSetup','NeedsAttention')
Assert-Equal 'changed inventory blocks' (Invoke-VbCableSetupWork -Archive 'fixture.zip') 2
Assert-Equal 'changed inventory no launch' $script:launches 0
foreach ($case in @(@{Stage='copy';Code=20},@{Stage='hash';Code=29},@{Stage='extract';Code=21},@{Stage='signature';Code=22})) {
    Reset-WorkerFixture
    $script:failAt=$case.Stage
    Assert-Equal "worker $($case.Stage) failure" (Invoke-VbCableSetupWork -Archive 'fixture.zip') $case.Code
    Assert-Equal "worker $($case.Stage) no launch" $script:launches 0
    Assert-Equal "worker $($case.Stage) cleanup" $script:cleanupCalls 1
}
Reset-WorkerFixture
$script:vendorExit=7
Assert-Equal 'vendor nonzero failure' (Invoke-VbCableSetupWork -Archive 'fixture.zip') 23
Assert-Equal 'vendor failure no fallback' $script:launches 1
Reset-WorkerFixture
$script:fresh=$false
Assert-Equal 'zero without confirmed state uncertain' (Invoke-VbCableSetupWork -Archive 'fixture.zip') 24
Assert-Equal 'uncertain state no fallback' $script:launches 1
Reset-WorkerFixture
Assert-Equal 'verify-only worker' (Invoke-VbCableSetupWork -Archive 'fixture.zip' -VerifyPackageOnly) 27
Assert-Equal 'verify-only no inventory' $script:decisionIndex 0
Assert-Equal 'verify-only no launch' $script:launches 0
Reset-WorkerFixture
$script:failAt='cleanup'
Assert-Equal 'cleanup warning preserves detected state' (Invoke-VbCableSetupWork -Archive 'fixture.zip') 1025

Reset-WorkerFixture
$script:failAt='missing'
Assert-Equal 'missing source archive distinct result' (Invoke-VbCableSetupWork -Archive 'fixture.zip' -VerifyPackageOnly) 28
Assert-Equal 'missing source no cleanup required' $script:cleanupCalls 0
Assert-Equal 'missing source no setup' $script:launches 0
foreach ($code in @(20,21,22,28,29,1029)) {
    Assert-Equal "package failure $code no driver inspection hint" (Get-VbCableWorkerResult $code).Inspect $false
}
foreach ($code in @(2,23,24,26)) {
    Assert-Equal "driver state $code inspection hint" (Get-VbCableWorkerResult $code).Inspect $true
}
Assert-Equal 'hash failure not verified' (Get-VbCableWorkerResult 29).Hash $false
Assert-Equal 'hash failure cleanup warning retained' (Get-VbCableWorkerResult 1029).Cleanup $true



Reset-WorkerFixture
function Get-VbCableRemovalInventory { 'Absent' }
Assert-Equal 'already absent removal returns success' (Invoke-VbCableRemovalWork -Archive 'fixture.zip') 0
Assert-Equal 'already absent removal no vendor launch' $script:launches 0
Assert-Equal 'already absent removal no stage cleanup' $script:cleanupCalls 0

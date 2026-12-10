# SPDX-License-Identifier: GPL-3.0-only
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'src\UpdateUi.ps1')
function Assert-Equal($Name,$Actual,$Expected) {
    if ($Actual -cne $Expected) { throw "$Name failed: $Actual != $Expected" }
    Write-Host "PASS $Name"
}
$tokens=$null; $errors=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'tools\Start-Local.ps1'),[ref]$tokens,[ref]$errors)
Assert-Equal 'tray update source syntax' @($errors).Count 0
foreach ($name in @('Start-TrayUpdate','Complete-TrayUpdate','Stop-TrayForUpdate')) {
    $fn=$ast.Find({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true)
    if (-not $fn) { throw "Missing $name" }
    . ([scriptblock]::Create($fn.Extent.Text))
}
$plan=[pscustomobject]@{State='Ready';CurrentVersion='0.1.2';TargetVersion='0.1.4';Prerelease=$true;DownloadBytes=1537;
    Files=@([pscustomobject]@{Path='src/a.ps1';Action='Replace'},[pscustomobject]@{Path='src/b.ps1';Action='Add'},
    [pscustomobject]@{Path='src/c.ps1';Action='Remove'},[pscustomobject]@{Path='VERSION';Action='Replace'})}
$keys=@()
foreach ($lang in @('ru','en')) {
    $m=Get-Content -LiteralPath (Join-Path $root "locales\$lang.json") -Raw -Encoding UTF8 | ConvertFrom-Json
    $names=@($m.PSObject.Properties.Name | Where-Object { $_ -like 'TrayUpdate*' } | Sort-Object)
    if ($lang -eq 'ru') { $keys=$names } else { Assert-Equal 'update locale keys equal' ($names -join '|') ($keys -join '|') }
    foreach ($name in $names) { Assert-Equal "$lang $name nonempty" (-not [string]::IsNullOrWhiteSpace($m.$name)) $true }
    foreach ($case in @(
        @('GitHub request failed (HTTP 429).','TrayUpdateReasonRate'),
        @('GitHub request failed (HTTP 404).','TrayUpdateReasonMissing'),
        @('GitHub request failed (Timeout).','TrayUpdateReasonNetwork'),
        @('Published immutable release required.','TrayUpdateReasonBaseline'),
        @('Incompatible update: config_schema','TrayUpdateReasonCompatibility'),
        @('Installed VERSION does not match the published baseline.','TrayUpdateReasonLocal'),
        @('Update manifest asset digest mismatch.','TrayUpdateReasonIntegrity'),
        @('Another application operation is active; update cancelled.','TrayUpdateReasonBusy'),
        @('Complete pending Windows restart before updating.','TrayUpdateReasonReboot'),
        @('Run the updater without administrator rights.','TrayUpdateReasonAdmin'),
        @('unrecognized diagnostic','TrayUpdateReasonUnknown')
    )) {
        $diagnostic=Get-UpdateErrorText $m $case[0]
        Assert-Equal "$lang diagnostic $($case[1])" ($diagnostic.Contains($m.($case[1])) -and $diagnostic.Contains($case[0])) $true
    }
    $conflict=[pscustomobject]@{Files=@([pscustomobject]@{Path='src/edit.ps1';Action='Conflict';Reason='LocalModification'},[pscustomobject]@{Path='src/foreign.ps1';Action='Conflict';Reason='UnownedFile'},[pscustomobject]@{Path='assets/foreign.svg';Action='Conflict';Reason='UnownedDirectory'})}
    $diagnostic=Get-UpdateConflictText $m $conflict
    Assert-Equal "$lang distinct conflict reasons" ($diagnostic.Contains($m.TrayUpdateConflictModified) -and $diagnostic.Contains($m.TrayUpdateConflictForeignFile) -and $diagnostic.Contains($m.TrayUpdateConflictForeignDirectory)) $true
    Assert-Equal "$lang close wording" $m.TrayExit $(if ($lang -ceq 'ru') {'Остановить и закрыть'} else {'Stop and close'})
    $text=Get-UpdateDialogText $m $plan
    Assert-Equal "$lang confirmation shows version and prerelease" ($text.Contains('0.1.2') -and $text.Contains('0.1.4') -and $text.Contains($m.TrayUpdatePrerelease)) $true
    Assert-Equal "$lang confirmation shows payload KiB" ($text -match '2 (KiB|КиБ)') $true
    $conflicts=[pscustomobject]@{Files=@(1..10 | ForEach-Object {[pscustomobject]@{Path="src/$_";Action='Conflict'}})}
    $text=Get-UpdateConflictText $m $conflicts
    Assert-Equal "$lang conflict list bounded" ($text.Contains('src/8') -and -not $text.Contains('src/9') -and $text.Contains(($m.TrayUpdateMore -f 2))) $true
}
Assert-Equal 'header reads installed version' (Get-TrayVersionHeader $root) ('HDMI ARC Surround '+[IO.File]::ReadAllText((Join-Path $root 'VERSION')).Trim())
$temp=Join-Path ([IO.Path]::GetTempPath()) ('hdmi-header-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($temp)
try {
    Assert-Equal 'missing version does not block header' (Get-TrayVersionHeader $temp) 'HDMI ARC Surround'
    [IO.File]::WriteAllText((Join-Path $temp 'VERSION'),'invalid version')
    Assert-Equal 'invalid version does not block header' (Get-TrayVersionHeader $temp) 'HDMI ARC Surround'
} finally { Remove-Item -LiteralPath $temp -Recurse -Force }
$script:msg=$m
$script:updateWorker=$null; $script:updatePending=$null; $script:updatePhase=$null
$script:updateHandoff=$false; $script:showingError=$false; $script:preflight=$null
$script:messages=@(); $script:started=@(); $script:confirm=$false; $script:stopped=$true; $script:sent=0; $script:exited=0
$Language='en'
function Update-TrayMenu {}
function Show-TrayError($Message) {
    $script:messages+=@($Message)
    # Simulate modal timer reentry; completion must already be claimed.
    Complete-TrayUpdate
}
function Show-TrayUpdateInfo($Message) { Show-TrayError $Message }
function Confirm-TrayUpdate($Plan) { Complete-TrayUpdate; $script:confirm }
function Start-TrayUpdateWorker($Phase,$Plan) { $script:updatePhase=$Phase; $script:started+=@($Phase) }
function Stop-TrayForUpdate { $script:stopped }
function Start-UpdateHandoff($Root,$Language,$Prepared) { $script:sent++ }
function Exit-TrayForUpdate { $script:exited++ }
function Invoke-UpdateFixture([string]$Phase,[string]$Code) {
    $script:updatePhase=$Phase
    $worker=[PowerShell]::Create()
    [void]$worker.AddScript($Code)
    $script:updateWorker=$worker
    $script:updatePending=$worker.BeginInvoke()
    if (-not $script:updatePending.AsyncWaitHandle.WaitOne(15000)) { $worker.Dispose(); throw 'Update worker timeout.' }
    Complete-TrayUpdate
    Assert-Equal "$Phase completion claimed" ($null -eq $script:updateWorker -and $null -eq $script:updatePending) $true
}
Start-TrayUpdate
Start-TrayUpdate
Assert-Equal 'only one check can start' $script:started.Count 1
$script:updatePhase=$null
Invoke-UpdateFixture Checking '[pscustomobject]@{Value=[pscustomobject]@{State="NoUpdate";CurrentVersion="0.1.2"};ErrorMessage=$null}'
Assert-Equal 'one no-update dialog despite reentry' $script:messages.Count 1
Assert-Equal 'no-update dialog returns to idle' ($null -eq $script:updatePhase) $true
Invoke-UpdateFixture Checking 'try { throw "HTTP 429" } catch { [pscustomobject]@{Value=$null;ErrorMessage=$_.Exception.Message} }'
Assert-Equal 'caught error displayed once' $script:messages.Count 2
Assert-Equal 'caught error retains detail' ($script:messages[-1] -match 'HTTP 429') $true
Invoke-UpdateFixture Checking '[pscustomobject]@{Value=[pscustomobject]@{State="Conflict";Files=@([pscustomobject]@{Path="src/edit.ps1";Action="Conflict"})};ErrorMessage=$null}'
Assert-Equal 'conflict reports path' ($script:messages[-1] -match 'src/edit.ps1') $true
Invoke-UpdateFixture Checking '[pscustomobject]@{Value=[pscustomobject]@{State="Ready"};ErrorMessage=$null}'
Assert-Equal 'declined confirmation no download' $script:started.Count 1
Assert-Equal 'decline restores idle' ($null -eq $script:updatePhase) $true
$script:confirm=$true
Invoke-UpdateFixture Checking '[pscustomobject]@{Value=[pscustomobject]@{State="Ready"};ErrorMessage=$null}'
Assert-Equal 'confirmed update starts download' $script:started[-1] Downloading
# The mock has no actual worker, so manually deliver each completion.
Invoke-UpdateFixture Downloading 'throw "download failed"'
Assert-Equal 'download failure does not hand off' $script:sent 0
Assert-Equal 'download failure localized' ($script:messages[-1] -match 'Unable to prepare') $true
$script:stopped=$false
$preparedCode='[pscustomobject]@{Value=[pscustomobject]@{Previous=1;Target=2;Payloads=@{}};ErrorMessage=$null}'
Invoke-UpdateFixture Downloading $preparedCode
Assert-Equal 'graceful stop refusal does not hand off' $script:sent 0
Assert-Equal 'stop refusal retains tray' $script:exited 0
$script:stopped=$true
Invoke-UpdateFixture Downloading $preparedCode
Assert-Equal 'prepared update handed off once' $script:sent 1
Assert-Equal 'tray exits only after handoff' $script:exited 1
Assert-Equal 'handoff state retained' $script:updateHandoff $true
$source=[IO.File]::ReadAllText((Join-Path $root 'tools\Start-Local.ps1'))
Assert-Equal 'update entry is explicit click' ($source -match '\$updateItem\.Add_Click\(\{ Start-TrayUpdate \}\)') $true
Assert-Equal 'no scheduled update check' ([regex]::Matches($source,'Start-TrayUpdate \}').Count) 1
$tokens=$null; $errors=$null
[void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'tools\Apply-Update.ps1'),[ref]$tokens,[ref]$errors)
Assert-Equal 'apply helper syntax' @($errors).Count 0

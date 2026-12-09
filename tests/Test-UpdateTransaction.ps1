# SPDX-License-Identifier: GPL-3.0-only
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
foreach ($name in @('LocalPackage','Encoder','VbCableSetup','ProjectConfig','UpdateManifest','UpdateDiscovery','UpdateGuard','UpdateTransaction','UpdateUi')) {
    . (Join-Path $root ('src\'+$name+'.ps1'))
}
function Assert-Equal($Name,$Actual,$Expected) {
    if ($Actual -cne $Expected) { throw "$Name failed: $Actual != $Expected" }
    Write-Host "PASS $Name"
}
function Assert-Rejected($Name,[scriptblock]$Body) {
    $rejected=$false
    try { & $Body | Out-Null } catch { $rejected=$true; Write-Host ('  refusal: '+$_.Exception.Message) }
    Assert-Equal $Name $rejected $true
}
# Only the hardware/admin/archive preconditions are mocked. Actual local files,
# lock, journal, replacement, compiler and recovery operations are exercised.
function Test-VbCableAdministrator { $false }
function Assert-LocalPackageArchives([string]$Root) {}
$base=Join-Path ([IO.Path]::GetTempPath()) ('hdmi-transaction-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($base)
try {
    $oldContents=@{}; $newContents=@{}
    foreach ($path in (Get-UpdateManagedPaths)) {
        $oldContents[$path]=[IO.File]::ReadAllBytes((Join-Path $root $path))
        $newContents[$path]=$oldContents[$path]
    }
    $oldContents['VERSION']=[Text.Encoding]::ASCII.GetBytes('0.1.2'+[char]10)
    $newContents['VERSION']=[Text.Encoding]::ASCII.GetBytes('0.1.4'+[char]10)
    $newContents['locales/en.json']=[Text.Encoding]::UTF8.GetBytes('{"fixture":"updated"}')
    $newContents['src/UpdateTransaction.ps1']=[Text.Encoding]::ASCII.GetBytes('# fixture self-update')
    $newContents['src/added.ps1']=[byte[]]@()
    $oldContents['src/obsolete.ps1']=[Text.Encoding]::ASCII.GetBytes('# obsolete')
    $oldContents['src/missing.ps1']=[Text.Encoding]::ASCII.GetBytes('# restore me')
    $newContents['src/missing.ps1']=$oldContents['src/missing.ps1']
    # Real compilable launcher, changed source exercises local compiler.
    $newContents['src/TrayLauncher.cs']=[Text.Encoding]::UTF8.GetBytes(([Text.Encoding]::UTF8.GetString($oldContents['src/TrayLauncher.cs']))+[Environment]::NewLine+'// updated fixture')
    function New-TestManifest($Map,[string]$Version,[string]$Commit) {
        $paths=[string[]]@($Map.Keys); [Array]::Sort($paths,[StringComparer]::Ordinal)
        $files=@(foreach ($p in $paths) {
            [pscustomobject]@{path=$p;size=$Map[$p].Length;sha256=(Get-UpdateSha256 $Map[$p])}
        })
        [pscustomobject]@{schema=1;version=$Version;commit=$Commit;compatibility=[pscustomobject](Get-UpdateCompatibility);files=$files}
    }
    $old=New-TestManifest $oldContents '0.1.2' ('a'*40)
    $new=New-TestManifest $newContents '0.1.4' ('b'*40)
    function New-Fixture([string]$Name) {
        $dir=Join-Path $base $Name
        foreach ($sub in @('src','tools','locales','docs','assets','vendor','runtime','runtime\encoder')) {
            [void][IO.Directory]::CreateDirectory((Join-Path $dir $sub))
        }
        foreach ($p in $oldContents.Keys) {
            if ($p -ceq 'src/missing.ps1') { continue }
            [IO.File]::WriteAllBytes((Join-Path $dir $p),$oldContents[$p])
        }
        [IO.File]::WriteAllText((Join-Path $dir '.hdmi-arc-install'),'HDMI-ARC-SURROUND-LOCAL-1')
        [IO.File]::WriteAllText((Join-Path $dir '.language'),'ru')
        [IO.File]::WriteAllLines((Join-Path $dir '.installed-files'),[string[]](Get-UpdateOwnershipLines $old),[Text.Encoding]::UTF8)
        $pair=[pscustomobject]@{Render=[pscustomobject]@{Id='{0.0.0.00000000}.{11111111-1111-1111-1111-111111111111}';Name='Cable input'};Capture=[pscustomobject]@{Id='{0.0.1.00000000}.{22222222-2222-2222-2222-222222222222}';Name='Cable output'}}
        $output=[pscustomobject]@{Id='{0.0.0.00000000}.{33333333-3333-3333-3333-333333333333}';Name='HDMI'}
        $config=New-ProjectConfig ru $pair $output $null
        $config.runtime.start_with_windows=$true
        Write-ProjectConfig $dir $config
        foreach ($p in @('vendor/VBCABLE_Driver_Pack46.zip',('vendor/'+(Get-EncoderPackageSpec).Name),'runtime/encoder/fixture.dll','runtime/encoder.log','HDMI ARC Surround.exe')) {
            [IO.File]::WriteAllText((Join-Path $dir $p),'protected fixture')
        }
        $dir
    }
    function Get-TestSnapshot([string]$Dir) {
        @(Get-ChildItem -LiteralPath $Dir -Recurse -Force -File | ForEach-Object {
            $_.FullName.Substring($Dir.Length)+':'+(Get-FileHash -LiteralPath $_.FullName).Hash
        } | Sort-Object) -join '|'
    }
    function Get-TestPlan([string]$Dir) {
        $plan=Get-UpdateFilePlan $Dir $old $new
        $plan | Add-Member -NotePropertyName PreviousManifest -NotePropertyValue $old
        $plan | Add-Member -NotePropertyName TargetManifest -NotePropertyValue $new
        $plan
    }
    $script:downloaded=@()
    $script:badPayload=$false
    function Invoke-UpdateHttp($Uri,$MaxBytes,[switch]$Payload) {
        if (-not $Payload -or $Uri.Host -cne 'raw.githubusercontent.com') { throw 'Unexpected network request.' }
        $p=$Uri.AbsolutePath.Substring(('/SVTagan/hdmi-arc-surround/'+$new.commit+'/').Length)
        $script:downloaded+=$p
        $bytes=$newContents[$p]
        if ($script:badPayload) { $bytes=[byte[]]@(1,2,3) }
        [pscustomobject]@{Bytes=$bytes}
    }
    $dir=New-Fixture 'success'
    $before=Get-TestSnapshot $dir
    $plan=Get-TestPlan $dir
    Assert-Equal 'transaction plan ready' $plan.State Ready
    $prepared=Get-PreparedUpdate $plan

    # Round-trip the actual prepared payload through the bounded data-only
    # handoff encoding, including an empty file.
    $wire=ConvertTo-UpdateHandoff $prepared
    $decoded=ConvertFrom-UpdateHandoff $wire
    Assert-Equal 'handoff previous identity' $decoded.Previous.commit $prepared.Previous.commit
    Assert-Equal 'handoff target identity' $decoded.Target.commit $prepared.Target.commit
    Assert-Equal 'handoff plan signature' $decoded.Signature $prepared.Signature
    Assert-Equal 'handoff count' $decoded.Payloads.Count $prepared.Payloads.Count
    foreach ($p in $prepared.Payloads.Keys) {
        Assert-Equal "handoff exact bytes $p" (Get-UpdateSha256 $decoded.Payloads[$p]) (Get-UpdateSha256 $prepared.Payloads[$p])
    }
    $wireObject=ConvertFrom-Json $wire
    $wireObject.payloads[0].data='AAAA'
    Assert-Rejected 'tampered handoff payload refused' { ConvertFrom-UpdateHandoff ($wireObject | ConvertTo-Json -Depth 6 -Compress) }
    $wireObject=ConvertFrom-Json $wire
    $wireObject.payloads+=@($wireObject.payloads[0])
    Assert-Rejected 'duplicate handoff payload refused' { ConvertFrom-UpdateHandoff ($wireObject | ConvertTo-Json -Depth 6 -Compress) }
    $wireObject=ConvertFrom-Json $wire
    $wireObject.payloads[0].path='config.json'
    Assert-Rejected 'protected handoff path refused' { ConvertFrom-UpdateHandoff ($wireObject | ConvertTo-Json -Depth 6 -Compress) }

    # Use the actual sender and receiver prefix in separate PowerShell
    # processes. Only the receiver tail is substituted: no GUI or device
    # changes in CI. The receiver must wait for the exact parent to exit.
    $handoffRoot=Join-Path $base 'handoff space'
    [void][IO.Directory]::CreateDirectory((Join-Path $handoffRoot 'tools'))
    $wirePath=Join-Path $handoffRoot 'wire.json'
    [IO.File]::WriteAllText($wirePath,$wire)
    $source=[IO.File]::ReadAllText((Join-Path $root 'tools\Apply-Update.ps1'))
    $anchor="    . (Join-Path "+'$root'+" 'src\UpdateGuard.ps1')"
    $at=$source.IndexOf($anchor,[StringComparison]::Ordinal)
    if ($at -lt 0) { throw 'Receiver prefix not found.' }
    $receiver=$source.Substring(0,$at)+@'
    $source=$env:HDMI_HANDOFF_TEST_SOURCE
    foreach ($name in @('LocalPackage','Encoder','VbCableSetup','UpdateManifest','UpdateGuard','UpdateTransaction','UpdateUi')) {
        . (Join-Path $source ('src\'+$name+'.ps1'))
    }
    $lock=Enter-UpdateLock
    if (-not $lock) { throw 'Receiver could not acquire shared lock.' }
    $received=ConvertFrom-UpdateHandoff $builder.ToString()
    [IO.File]::WriteAllText((Join-Path $root 'received.json'),(ConvertTo-UpdateHandoff $received))
} catch {
    [IO.File]::WriteAllText((Join-Path $root 'receiver-error'),$_.Exception.Message)
    exit 1
} finally {
    if ($lock) { Exit-UpdateLock $lock }
    if ($parent) { $parent.Dispose() }
}
'@
    [IO.File]::WriteAllText((Join-Path $handoffRoot 'tools\Apply-Update.ps1'),$receiver)
    $sender=Join-Path $handoffRoot 'sender.ps1'
    $senderSource=@'
param([string]$Root,[string]$Source)
$ErrorActionPreference='Stop'
$env:HDMI_HANDOFF_TEST_SOURCE=$Source
foreach ($name in @('LocalPackage','Encoder','VbCableSetup','UpdateManifest','UpdateGuard','UpdateTransaction','UpdateUi')) {
    . (Join-Path $Source ('src\'+$name+'.ps1'))
}
$lock=Enter-UpdateLock
if (-not $lock) { throw 'Sender lock unavailable.' }
try {
    $prepared=ConvertFrom-UpdateHandoff ([IO.File]::ReadAllText((Join-Path $Root 'wire.json')))
    Start-UpdateHandoff $Root en $prepared
    [IO.File]::WriteAllText((Join-Path $Root 'sender-ready'),'ready')
    Start-Sleep -Milliseconds 1200
} finally { Exit-UpdateLock $lock }
'@
    [IO.File]::WriteAllText($sender,$senderSource)
    $info=New-Object Diagnostics.ProcessStartInfo
    $info.FileName=Join-Path $PSHOME 'powershell.exe'
    $info.Arguments=('-NoProfile -ExecutionPolicy Bypass -File "{0}" -Root "{1}" -Source "{2}"' -f $sender,$handoffRoot,$root)
    $info.UseShellExecute=$false; $info.CreateNoWindow=$true
    $info.RedirectStandardError=$true
    $p=[Diagnostics.Process]::Start($info)
    try {
        $stderr=$p.StandardError.ReadToEndAsync()
        $clock=[Diagnostics.Stopwatch]::StartNew()
        $ready=Join-Path $handoffRoot 'sender-ready'
        $receivedPath=Join-Path $handoffRoot 'received.json'
        while (-not (Test-Path -LiteralPath $ready)) {
            if ($p.HasExited -or $clock.ElapsedMilliseconds -gt 30000) { throw ('Sender failed: '+$stderr.Result) }
            Start-Sleep -Milliseconds 25
        }
        Assert-Equal 'real sender acknowledged before exit' $p.HasExited $false
        Assert-Equal 'receiver waits before applying' (Test-Path -LiteralPath $receivedPath) $false
        if (-not $p.WaitForExit(10000) -or $p.ExitCode -ne 0) { throw 'Sender did not exit cleanly.' }
        $clock.Restart()
        while (-not (Test-Path -LiteralPath $receivedPath)) {
            $errorPath=Join-Path $handoffRoot 'receiver-error'
            if (Test-Path -LiteralPath $errorPath) { throw ([IO.File]::ReadAllText($errorPath)) }
            if ($clock.ElapsedMilliseconds -gt 15000) { throw 'Receiver timeout.' }
            Start-Sleep -Milliseconds 50
        }
        $received=ConvertFrom-UpdateHandoff ([IO.File]::ReadAllText($receivedPath))
        Assert-Equal 'real receiver target after parent exit' $received.Target.commit $prepared.Target.commit
        Assert-Equal 'real receiver signature after parent exit' $received.Signature $prepared.Signature
        foreach ($key in $prepared.Payloads.Keys) {
            Assert-Equal "real pipe payload $key" (Get-UpdateSha256 $received.Payloads[$key]) (Get-UpdateSha256 $prepared.Payloads[$key])
        }
    } finally { if (-not $p.HasExited) { $p.Kill(); $p.WaitForExit() }; $p.Dispose() }

    Assert-Equal 'prepare writes nothing' (Get-TestSnapshot $dir) $before
    Assert-Equal 'only changed and missing payloads fetched' (($script:downloaded | Sort-Object) -join '|') ((@($plan.Files | Where-Object Action -in @('Add','Replace') | ForEach-Object Path) | Sort-Object) -join '|')
    $script:badPayload=$true
    Assert-Rejected 'damaged download rejected before writes' { Get-PreparedUpdate $plan }
    $script:badPayload=$false
    Assert-Equal 'bad download leaves installation intact' (Get-TestSnapshot $dir) $before
    $protected=Get-UpdateProtectedState $dir
    $vendorBefore=(Get-FileHash -LiteralPath (Join-Path $dir ('vendor\'+(Get-EncoderPackageSpec).Name))).Hash
    $runtimeBefore=(Get-FileHash -LiteralPath (Join-Path $dir 'runtime\encoder.log')).Hash
    $result=Invoke-PreparedUpdate $dir $prepared
    Assert-Equal 'transaction committed' $result.State Updated
    Assert-Equal 'config language marker unchanged' (Get-UpdateProtectedState $dir) $protected
    Assert-Equal 'vendor unchanged' (Get-FileHash -LiteralPath (Join-Path $dir ('vendor\'+(Get-EncoderPackageSpec).Name))).Hash $vendorBefore
    Assert-Equal 'log unchanged' (Get-FileHash -LiteralPath (Join-Path $dir 'runtime\encoder.log')).Hash $runtimeBefore
    Assert-Equal 'obsolete file removed' (Test-Path -LiteralPath (Join-Path $dir 'src\obsolete.ps1')) $false
    Assert-Equal 'empty file added' (Get-Item -LiteralPath (Join-Path $dir 'src\added.ps1')).Length 0
    Assert-Equal 'missing file restored' (Get-RecoveryHash (Join-Path $dir 'src\missing.ps1')) (Get-UpdateSha256 $newContents['src/missing.ps1'])
    Assert-Equal 'updater can replace own non-recovery module' (Get-RecoveryHash (Join-Path $dir 'src\UpdateTransaction.ps1')) (Get-UpdateSha256 $newContents['src/UpdateTransaction.ps1'])
    Assert-Equal 'compiled launcher replaced' ([BitConverter]::ToUInt16([IO.File]::ReadAllBytes((Join-Path $dir 'HDMI ARC Surround.exe')),0)) 0x5a4d
    Assert-UpdatedFiles $dir $old $new
    Write-Host 'PASS all target files and ownership verified'
    Assert-Equal 'commit workspace removed' (Test-Path -LiteralPath (Get-UpdateWorkspace $dir)) $false

    # Inject failure AFTER each actual file mutation, including metadata/version.
    $originalApply=(Get-Command Invoke-UpdateJournalEntry).ScriptBlock
    $script:faultAfter=-1
    $script:mutations=0
    function Invoke-UpdateJournalEntry([string]$Root,[string]$Workspace,$Entry,[int]$Index) {
        & $originalApply $Root $Workspace $Entry $Index
        $script:mutations++
        if ($Index -eq $script:faultAfter) { throw 'injected post-mutation fault' }
    }
    $dir=New-Fixture 'measure'
    $prepared=Get-PreparedUpdate (Get-TestPlan $dir)
    $script:mutations=0
    [void](Invoke-PreparedUpdate $dir $prepared)
    $count=$script:mutations
    Assert-Equal 'test exercises multiple mutation boundaries' ($count -ge 7) $true
    for ($i=0;$i -lt $count;$i++) {
        $dir=New-Fixture ("fault-$i")
        $before=Get-TestSnapshot $dir
        $prepared=Get-PreparedUpdate (Get-TestPlan $dir)
        $script:faultAfter=$i
        Assert-Rejected "failure after mutation $i" { Invoke-PreparedUpdate $dir $prepared }
        Assert-Equal "rollback exact snapshot $i" (Get-TestSnapshot $dir) $before
        Assert-Equal "rollback workspace removed $i" (Test-Path -LiteralPath (Get-UpdateWorkspace $dir)) $false
    }
    $script:faultAfter=-1

    # Simulate termination (no normal exception handler) by constructing the
    # durable journal and applying a prefix of changes, then invoke recovery.
    $dir=New-Fixture 'interrupted'
    $before=Get-TestSnapshot $dir
    $workspace=Get-UpdateWorkspace $dir
    [void][IO.Directory]::CreateDirectory($workspace)
    $entries=New-Object 'Collections.Generic.List[object]'
    Add-UpdateJournalEntry $dir $workspace $entries 'locales/en.json' $newContents['locales/en.json']
    Add-UpdateJournalEntry $dir $workspace $entries 'src/obsolete.ps1' $null -Remove
    Add-UpdateJournalEntry $dir $workspace $entries 'src/added.ps1' ([byte[]]@())
    $j=[ordered]@{schema=1;entries=@($entries.ToArray())} | ConvertTo-Json -Depth 5 -Compress
    Write-UpdateDurableFile (Join-Path $workspace 'journal.json') ([Text.Encoding]::UTF8.GetBytes($j))
    for ($i=0;$i -lt $entries.Count;$i++) { & $originalApply $dir $workspace $entries[$i] $i }
    Assert-Rejected 'startup blocked during interrupted update' { Assert-NoPendingUpdate $dir }
    $backup=Get-UpdateSlot $workspace old 0
    $saved=[IO.File]::ReadAllBytes($backup)
    [IO.File]::WriteAllText($backup,'damaged')
    Assert-Rejected 'corrupt backup blocks recovery' { Repair-UpdateTransaction $dir }
    Assert-Equal 'failed recovery retains workspace' (Test-Path -LiteralPath $workspace) $true
    [IO.File]::WriteAllBytes($backup,$saved)
    Assert-Equal 'recovery succeeds without network' (Repair-UpdateTransaction $dir) rollback
    Assert-Equal 'interrupted rollback exact snapshot' (Get-TestSnapshot $dir) $before
    Assert-NoPendingUpdate $dir
    Write-Host 'PASS entry unblocked after recovery'

    $dir=New-Fixture 'prejournal'
    $before=Get-TestSnapshot $dir
    $workspace=Get-UpdateWorkspace $dir
    [void][IO.Directory]::CreateDirectory($workspace)
    Write-UpdateDurableFile (Join-Path $workspace 'journal.tmp') ([byte[]]@(1,2,3))
    Assert-Equal 'interruption before journal cleaned' (Repair-UpdateTransaction $dir) Cleaned
    Assert-Equal 'pre-journal snapshot unchanged' (Get-TestSnapshot $dir) $before
    $dir=New-Fixture 'stale'
    $prepared=Get-PreparedUpdate (Get-TestPlan $dir)
    [IO.File]::WriteAllText((Join-Path $dir 'locales\en.json'),'local change')
    $before=Get-TestSnapshot $dir
    Assert-Rejected 'stale plan refused' { Invoke-PreparedUpdate $dir $prepared }
    Assert-Equal 'stale plan leaves files intact' (Get-TestSnapshot $dir) $before
    $dir=New-Fixture 'readonly'
    $prepared=Get-PreparedUpdate (Get-TestPlan $dir)
    $readOnly=Get-Item -LiteralPath (Join-Path $dir 'locales\en.json')
    $readOnly.IsReadOnly=$true
    try {
        $before=Get-TestSnapshot $dir
        Assert-Rejected 'read-only target refused' { Invoke-PreparedUpdate $dir $prepared }
        Assert-Equal 'read-only failure leaves files intact' (Get-TestSnapshot $dir) $before
    } finally { $readOnly.IsReadOnly=$false }
    $changedFixed=ConvertFrom-Json (ConvertTo-UpdateManifestText $new)
    ($changedFixed.files | Where-Object path -CEQ 'src/UpdateGuard.ps1').sha256='c'*64
    Assert-Rejected 'stable recovery code cannot update in protocol 1' { Assert-UpdateTransactionManifests $old $changedFixed }


    # Offline source uses the same validated plan; no calls to the network.
    $dir=New-Fixture 'offline'
    $plan=Get-TestPlan $dir
    $manifestPath=Join-Path $base 'offline-target.json'
    $manifestBytes=[Text.Encoding]::UTF8.GetBytes((ConvertTo-UpdateManifestText $new))
    [IO.File]::WriteAllBytes($manifestPath,$manifestBytes)
    Assert-Equal 'offline manifest digest accepted' (Read-OfflineUpdateManifest $manifestPath (Get-UpdateSha256 $manifestBytes)).commit $new.commit
    Assert-Rejected 'wrong offline manifest digest refused' { Read-OfflineUpdateManifest $manifestPath ('0'*64) }
    Add-Type -AssemblyName System.IO.Compression,System.IO.Compression.FileSystem
    $zipPath=Join-Path $base 'offline.zip'
    $zip=[IO.Compression.ZipFile]::Open($zipPath,[IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($p in $newContents.Keys) {
            $entry=$zip.CreateEntry('HDMI-ARC-Surround/'+$p)
            $s=$entry.Open()
            try { $bytes=$newContents[$p]; $s.Write($bytes,0,$bytes.Length) } finally { $s.Dispose() }
        }
        $entry=$zip.CreateEntry('HDMI-ARC-Surround/vendor/VBCABLE_Driver_Pack46.zip')
        $s=$entry.Open()
        try { $s.WriteByte(0) } finally { $s.Dispose() }
    } finally { $zip.Dispose() }
    $before=Get-TestSnapshot $dir
    $requests=$script:downloaded.Count
    $offline=Get-OfflinePreparedUpdate $plan $zipPath
    Assert-Equal 'offline preparation writes nothing' (Get-TestSnapshot $dir) $before
    Assert-Equal 'offline preparation makes no HTTP requests' $script:downloaded.Count $requests
    foreach ($f in ($plan.Files | Where-Object Action -in @('Add','Replace'))) {
        Assert-Equal "offline payload $($f.Path)" (Get-UpdateSha256 $offline.Payloads[$f.Path]) $f.Sha256
    }
    Assert-Equal 'offline update commits' (Invoke-PreparedUpdate $dir $offline).State Updated
    Assert-UpdatedFiles $dir $old $new
    Write-Host 'PASS offline target verified'
    $zip=[IO.Compression.ZipFile]::Open($zipPath,[IO.Compression.ZipArchiveMode]::Update)
    try {
        $entry=$zip.GetEntry('HDMI-ARC-Surround/locales/en.json')
        $entry.Delete()
        $entry=$zip.CreateEntry('HDMI-ARC-Surround/locales/en.json')
        $s=$entry.Open()
        try { $bytes=[byte[]]::new($newContents['locales/en.json'].Length); $s.Write($bytes,0,$bytes.Length) } finally { $s.Dispose() }
    } finally { $zip.Dispose() }
    Assert-Rejected 'damaged offline payload refused' { Get-OfflinePreparedUpdate $plan $zipPath }

    # Actual separate PS process holds the mutex and makes a durable mutation.
    # Kill only that test process; then recover without running candidate code.
    $dir=New-Fixture 'killed-process'
    $before=Get-TestSnapshot $dir
    $workspace=Get-UpdateWorkspace $dir
    [void][IO.Directory]::CreateDirectory($workspace)
    $entries=New-Object 'Collections.Generic.List[object]'
    Add-UpdateJournalEntry $dir $workspace $entries 'locales/en.json' $newContents['locales/en.json']
    $j=[ordered]@{schema=1;entries=@($entries.ToArray())} | ConvertTo-Json -Depth 5 -Compress
    Write-UpdateDurableFile (Join-Path $workspace 'journal.json') ([Text.Encoding]::UTF8.GetBytes($j))
    $childScript=Join-Path $base 'child.ps1'
    $signal=Join-Path $base 'child-ready'
    $childSource=@'
param([string]$Root,[string]$Source,[string]$Signal)
$ErrorActionPreference='Stop'
. (Join-Path $Source 'src\UpdateGuard.ps1')
. (Join-Path $Source 'src\UpdateTransaction.ps1')
$lock=Enter-UpdateLock
if (-not $lock) { throw 'Child lock unavailable.' }
try {
    $workspace=Get-UpdateWorkspace $Root
    $j=Read-UpdateJournal $workspace
    Invoke-UpdateJournalEntry $Root $workspace $j.entries[0] 0
    [IO.File]::WriteAllText($Signal,'ready')
    Start-Sleep -Seconds 120
} finally { Exit-UpdateLock $lock }
'@
    [IO.File]::WriteAllText($childScript,$childSource)
    $info=New-Object Diagnostics.ProcessStartInfo
    $info.FileName=Join-Path $PSHOME 'powershell.exe'
    $info.Arguments=('-NoProfile -ExecutionPolicy Bypass -File "{0}" -Root "{1}" -Source "{2}" -Signal "{3}"' -f $childScript,$dir,$root,$signal)
    $info.UseShellExecute=$false; $info.CreateNoWindow=$true
    $child=[Diagnostics.Process]::Start($info)
    try {
        $clock=[Diagnostics.Stopwatch]::StartNew()
        while (-not (Test-Path -LiteralPath $signal)) {
            if ($child.HasExited -or $clock.ElapsedMilliseconds -gt 15000) { throw 'Child fixture did not reach mutation boundary.' }
            Start-Sleep -Milliseconds 50
        }
        $other=Enter-UpdateLock
        if ($other) { Exit-UpdateLock $other }
        Assert-Equal 'separate process excludes concurrent entry' ($null -eq $other) $true
        Assert-Equal 'child changed expected file' (Get-RecoveryHash (Join-Path $dir 'locales\en.json')) (Get-UpdateSha256 $newContents['locales/en.json'])
        $child.Kill()
        if (-not $child.WaitForExit(5000)) { throw 'Child fixture did not exit.' }
        $recoveryLock=Enter-UpdateLock
        Assert-Equal 'lock obtainable after killed process' ($null -ne $recoveryLock) $true
        try { Assert-Equal 'killed process recovered' (Repair-UpdateTransaction $dir) rollback } finally { Exit-UpdateLock $recoveryLock }
        Assert-Equal 'killed process exact snapshot restored' (Get-TestSnapshot $dir) $before
    } finally {
        if (-not $child.HasExited) { $child.Kill(); $child.WaitForExit() }
        $child.Dispose()
    }

    # A lost journal after the first mutation must not be mistaken for a
    # pre-journal interruption. Preserve the only remaining backups.
    $dir=New-Fixture 'lost-journal'
    $before=Get-TestSnapshot $dir
    $workspace=Get-UpdateWorkspace $dir
    [void][IO.Directory]::CreateDirectory($workspace)
    $entries=New-Object 'Collections.Generic.List[object]'
    Add-UpdateJournalEntry $dir $workspace $entries 'locales/en.json' $newContents['locales/en.json']
    $j=[ordered]@{schema=1;entries=@($entries.ToArray())} | ConvertTo-Json -Depth 5 -Compress
    $journalPath=Join-Path $workspace 'journal.json'
    $journalBytes=[Text.Encoding]::UTF8.GetBytes($j)
    Write-UpdateDurableFile $journalPath $journalBytes
    Write-UpdateDurableFile (Join-Path $workspace 'armed') ([byte[]]@(1))
    & $originalApply $dir $workspace $entries[0] 0
    [IO.File]::Delete($journalPath)
    $backupSnapshot=Get-TestSnapshot $dir
    Assert-Rejected 'lost armed journal refuses unsafe cleanup' { Repair-UpdateTransaction $dir }
    Assert-Equal 'lost journal retains all remaining files' (Get-TestSnapshot $dir) $backupSnapshot
    Assert-Rejected 'lost journal blocks normal entry' { Assert-NoPendingUpdate $dir }
    Write-UpdateDurableFile $journalPath $journalBytes
    Assert-Equal 'restored journal permits recovery' (Repair-UpdateTransaction $dir) rollback
    Assert-Equal 'lost journal recovery restores exact snapshot' (Get-TestSnapshot $dir) $before

    # A committed transaction interrupted during cleanup must not roll back.
    $dir=New-Fixture 'committed-cleanup'
    $workspace=Get-UpdateWorkspace $dir
    [void][IO.Directory]::CreateDirectory($workspace)
    $entries=New-Object 'Collections.Generic.List[object]'
    Add-UpdateJournalEntry $dir $workspace $entries 'locales/en.json' $newContents['locales/en.json']
    $j=[ordered]@{schema=1;entries=@($entries.ToArray())} | ConvertTo-Json -Depth 5 -Compress
    Write-UpdateDurableFile (Join-Path $workspace 'journal.json') ([Text.Encoding]::UTF8.GetBytes($j))
    & $originalApply $dir $workspace $entries[0] 0
    Set-UpdateDone $workspace commit
    Assert-Equal 'committed cleanup recovery' (Repair-UpdateTransaction $dir) commit
    Assert-Equal 'committed content retained' (Get-RecoveryHash (Join-Path $dir 'locales\en.json')) (Get-UpdateSha256 $newContents['locales/en.json'])
    Assert-Equal 'completed cleanup removes workspace' (Test-Path -LiteralPath $workspace) $false

    # Validate that the actual entry scripts acquire the guard before importing
    # any mutable component, and are syntactically valid in PS5.1.
    foreach ($name in @('Start-Local','Install-Local','Configure-Local','Uninstall-Local','Update-Local','Recover-Update')) {
        $path=Join-Path $root ('tools\'+$name+'.ps1')
        $tokens=$null; $errors=$null
        [void][System.Management.Automation.Language.Parser]::ParseFile($path,[ref]$tokens,[ref]$errors)
        Assert-Equal "$name syntax" @($errors).Count 0
        $source=[IO.File]::ReadAllText($path)
        Assert-Equal "$name early lock" ($source.IndexOf('Enter-UpdateLock') -gt $source.IndexOf('UpdateGuard.ps1')) $true
        if ($name -ne 'Recover-Update') {
            Assert-Equal "$name pending guard" ($source.IndexOf('Assert-NoPendingUpdate') -gt $source.IndexOf('Enter-UpdateLock')) $true
        }
    }
} finally { Remove-Item -LiteralPath $base -Recurse -Force }

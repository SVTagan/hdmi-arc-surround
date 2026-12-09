# SPDX-License-Identifier: GPL-3.0-only
# Protocol 1: stage exact changed bytes, then apply under the shared lock.
# No driver, encoder, configuration, or Windows settings writes.

function Get-UpdateFixedPaths {
    @('Recover-Update.bat','src/UpdateGuard.ps1','tools/Recover-Update.ps1')
}
function Assert-UpdateTransactionManifests($Previous,$Target) {
    Assert-UpdateManifest $Previous
    Assert-UpdateManifest $Target
    $old=@{}; $new=@{}
    foreach ($f in $Previous.files) { $old[$f.path]=$f }
    foreach ($f in $Target.files) { $new[$f.path]=$f }
    foreach ($p in ((Get-UpdateFixedPaths)+@('src/TrayLauncher.cs','tools/Start-Local.ps1',
            'tools/Install-Local.ps1','tools/Configure-Local.ps1','tools/Uninstall-Local.ps1',
            'src/UpdateManifest.ps1','src/UpdateDiscovery.ps1','src/UpdateTransaction.ps1','src/UpdateUi.ps1',
            'tools/Update-Local.ps1','tools/Apply-Update.ps1'))) {
        if (-not $old.ContainsKey($p) -or -not $new.ContainsKey($p) -or
            $old[$p].path -cne $p -or $new[$p].path -cne $p) { throw "Required update component missing: $p" }
    }
    foreach ($p in (Get-UpdateFixedPaths)) {
        if ($old[$p].sha256 -cne $new[$p].sha256 -or $old[$p].size -ne $new[$p].size) { throw 'Recovery protocol change requires a separate migration.' }
    }
}
function Get-UpdatePlanSignature($Plan) {
    [ordered]@{CurrentVersion=$Plan.CurrentVersion;TargetVersion=$Plan.TargetVersion;Commit=$Plan.Commit;State=$Plan.State;Files=@($Plan.Files);DownloadBytes=$Plan.DownloadBytes} |
        ConvertTo-Json -Depth 6 -Compress
}
function Assert-UpdatePayloadBytes($File,[AllowEmptyCollection()][byte[]]$Bytes) {
    if ($null -eq $Bytes -or $Bytes.Length -ne $File.Size -or
        (Get-UpdateSha256 $Bytes) -cne $File.Sha256) { throw "Update payload hash or length mismatch: $($File.Path)" }
}
function Get-PreparedUpdate {
    param($Plan)
    if ($Plan.State -cne 'Ready') { throw 'Update plan is not ready.' }
    Assert-UpdateTransactionManifests $Plan.PreviousManifest $Plan.TargetManifest
    $payloads=@{}
    $clock=[Diagnostics.Stopwatch]::StartNew()
    foreach ($f in $Plan.Files) {
        if ($f.Action -cnotin @('Add','Replace')) { continue }
        if ($clock.Elapsed.TotalMinutes -ge 5) { throw 'Update download time limit reached.' }
        $uri=Get-UpdatePayloadUri $Plan.Commit $f.Path
        $response=Invoke-UpdateHttp $uri ([Math]::Max(1,[int]$f.Size)) -Payload
        Assert-UpdatePayloadBytes $f $response.Bytes
        if ($clock.Elapsed.TotalMinutes -ge 5) { throw 'Update download time limit reached.' }
        $payloads[$f.Path]=$response.Bytes
    }
    [pscustomobject]@{Previous=$Plan.PreviousManifest;Target=$Plan.TargetManifest;Signature=(Get-UpdatePlanSignature $Plan);Payloads=$payloads}
}
function Read-OfflineUpdateManifest([string]$Path,[string]$ExpectedSha256) {
    if ($ExpectedSha256 -notmatch '^[0-9a-f]{64}\z') { throw 'Expected release asset SHA-256 required.' }
    $item=Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $item.Length -gt 128KB) { throw 'Invalid offline manifest.' }
    $bytes=[IO.File]::ReadAllBytes($item.FullName)
    if ((Get-UpdateSha256 $bytes) -ine $ExpectedSha256) { throw 'Offline manifest digest mismatch.' }
    ConvertFrom-UpdateManifestBytes $bytes
}
function Get-OfflinePreparedUpdate {
    param($Plan,[string]$ZipPath)
    if ($Plan.State -cne 'Ready') { throw 'Update plan is not ready.' }
    Assert-UpdateTransactionManifests $Plan.PreviousManifest $Plan.TargetManifest
    $item=Get-Item -LiteralPath $ZipPath -Force -ErrorAction Stop
    if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $item.Length -gt 32MB) { throw 'Invalid offline ZIP.' }
    Add-Type -AssemblyName System.IO.Compression,System.IO.Compression.FileSystem
    $zip=[IO.Compression.ZipFile]::OpenRead($item.FullName)
    $payloads=@{}
    try {
        $allowed=@{}
        foreach ($f in $Plan.TargetManifest.files) { $allowed['HDMI-ARC-Surround/'+$f.path]=$f }
        $seen=@{}
        foreach ($entry in $zip.Entries) {
            $name=$entry.FullName.Replace('\','/')
            if ($seen.ContainsKey($name)) { throw 'Duplicate offline ZIP entry.' }
            $seen[$name]=$true
            if ($name.EndsWith('/')) {
                if ($name -cnotin @('HDMI-ARC-Surround/','HDMI-ARC-Surround/src/','HDMI-ARC-Surround/tools/','HDMI-ARC-Surround/locales/',
                    'HDMI-ARC-Surround/docs/','HDMI-ARC-Surround/assets/','HDMI-ARC-Surround/vendor/') -or $entry.Length -ne 0) { throw 'Unexpected offline ZIP directory.' }
                continue
            }
            if ($name -ceq 'HDMI-ARC-Surround/vendor/VBCABLE_Driver_Pack46.zip') { continue }
            if (-not $allowed.ContainsKey($name) -or ('HDMI-ARC-Surround/'+$allowed[$name].path) -cne $name -or
                $entry.Length -ne $allowed[$name].size) { throw 'Unexpected offline ZIP entry.' }
        }
        foreach ($name in $allowed.Keys) {
            if (-not $seen.ContainsKey($name)) { throw 'Missing offline ZIP entry.' }
        }
        foreach ($f in $Plan.Files) {
            if ($f.Action -cnotin @('Add','Replace')) { continue }
            $entry=$zip.GetEntry('HDMI-ARC-Surround/'+$f.Path)
            if (-not $entry) { throw 'Offline payload entry missing.' }
            $s=$entry.Open()
            $memory=New-Object IO.MemoryStream
            try {
                $buffer=New-Object byte[] 8192
                while (($n=$s.Read($buffer,0,$buffer.Length)) -gt 0) {
                    if ($memory.Length+$n -gt $f.Size) { throw 'Offline payload exceeds expected length.' }
                    $memory.Write($buffer,0,$n)
                }
                $bytes=$memory.ToArray()
                Assert-UpdatePayloadBytes $f $bytes
                $payloads[$f.Path]=$bytes
            } finally { $memory.Dispose(); $s.Dispose() }
        }
    } finally { $zip.Dispose() }
    [pscustomobject]@{Previous=$Plan.PreviousManifest;Target=$Plan.TargetManifest;Signature=(Get-UpdatePlanSignature $Plan);Payloads=$payloads}
}
function Get-UpdateOwnershipLines($Manifest) {
    $lines=@('src','tools','locales','docs','assets','vendor',
        'vendor\VBCABLE_Driver_Pack46.zip',('vendor\'+(Get-EncoderPackageSpec).Name),'.hdmi-arc-install','.language')
    foreach ($f in $Manifest.files) { $lines+=$f.path.Replace('/','\') }
    $result=[string[]]$lines
    [Array]::Sort($result,[StringComparer]::Ordinal)
    $result
}
function Get-UpdateOwnershipBytes($Manifest) {
    $text=((Get-UpdateOwnershipLines $Manifest) -join [Environment]::NewLine)+[Environment]::NewLine
    return ,([Text.UTF8Encoding]::new($false).GetBytes($text))
}
function Assert-UpdateInstalledOwnership([string]$Root,$Previous) {
    $item=Get-RecoveryPlainItem (Join-Path $Root '.installed-files')
    if (-not $item -or $item.Length -gt 64KB) { throw 'Invalid installed-file inventory.' }
    $actual=[IO.File]::ReadAllLines($item.FullName)
    [Array]::Sort($actual,[StringComparer]::Ordinal)
    $expected=@(Get-UpdateOwnershipLines $Previous)
    if ($actual.Count -ne $expected.Count) { throw 'Installed-file inventory does not match the baseline.' }
    for ($i=0;$i -lt $expected.Count;$i++) {
        if ($actual[$i] -cne $expected[$i]) { throw 'Installed-file inventory does not match the baseline.' }
    }
    foreach ($dir in @('src','tools','locales','docs','assets','vendor')) {
        if (-not (Get-RecoveryPlainItem (Join-Path $Root $dir) $true)) { throw 'Managed directory is missing.' }
    }
}
function Get-UpdateProtectedState([string]$Root) {
    $state=[ordered]@{}
    foreach ($name in @('config.json','.language','.hdmi-arc-install')) {
        $path=Join-Path $Root $name
        $hash=Get-RecoveryHash $path
        if (-not $hash) { throw "Required user data missing: $name" }
        $state[$name]=$hash
    }
    [void](Read-ProjectConfig $Root)
    if ([IO.File]::ReadAllText((Join-Path $Root '.language')) -cnotin @('ru','en')) { throw 'Invalid saved language.' }
    $state | ConvertTo-Json -Compress
}
function Assert-UpdateApplyEnvironment([string]$Root,$Previous) {
    if (Test-VbCableAdministrator) { throw 'Run the updater without administrator rights.' }
    [void](Assert-RecoveryRoot $Root)
    [void](Assert-SupportedInstallationPath $Root)
    Assert-NoPendingUpdate $Root
    if (Get-RecoveryPlainItem (Join-Path $Root '.restart-pending')) { throw 'Complete pending Windows restart before updating.' }
    if (@(Get-Process -Name engine -ErrorAction SilentlyContinue).Count) { throw 'Stop the encoder before updating.' }
    Assert-UpdateInstalledOwnership $Root $Previous
    Assert-LocalPackageArchives $Root
    foreach ($p in (Get-UpdateFixedPaths)) {
        $f=$Previous.files | Where-Object path -CEQ $p
        $item=Get-UpdateLocalItem $Root $p
        if (-not $item -or $item.Length -ne $f.size -or (Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash -ine $f.sha256) { throw 'Recovery files must match the installed release.' }
    }
    if (-not (Get-RecoveryHash (Join-Path $Root 'HDMI ARC Surround.exe'))) { throw 'Local launcher missing.' }
}
function New-UpdateLauncherBytes([string]$Workspace,[byte[]]$Source) {
    $sourcePath=Join-Path $Workspace 'launcher.cs'
    $exe=Join-Path $Workspace 'launcher.exe'
    Write-UpdateDurableFile $sourcePath $Source
    $compiler=Join-Path ([Runtime.InteropServices.RuntimeEnvironment]::GetRuntimeDirectory()) 'csc.exe'
    $messages=@(& $compiler /nologo /target:winexe /platform:x64 /optimize+ /reference:System.Windows.Forms.dll "/out:$exe" $sourcePath 2>&1)
    if ($LASTEXITCODE -ne 0 -or -not (Get-RecoveryPlainItem $exe)) { throw ('Updated launcher compilation failed: '+($messages -join '; ')) }
    $bytes=[IO.File]::ReadAllBytes($exe)
    if ($bytes.Length -lt 256 -or $bytes.Length -gt 2MB -or [BitConverter]::ToUInt16($bytes,0) -ne 0x5a4d) { throw 'Invalid updated launcher.' }
    $pe=[BitConverter]::ToInt32($bytes,60)
    if ($pe -lt 64 -or $pe -gt $bytes.Length-96 -or [BitConverter]::ToUInt32($bytes,$pe) -ne 0x4550 -or
        [BitConverter]::ToUInt16($bytes,$pe+4) -ne 34404 -or [BitConverter]::ToUInt16($bytes,$pe+24+68) -ne 2) { throw 'Updated launcher is not a GUI x64 PE.' }
    return ,$bytes
}
function Add-UpdateJournalEntry {
    param([string]$Root,[string]$Workspace,[Collections.Generic.List[object]]$Entries,[string]$Path,
        [AllowNull()][byte[]]$NewBytes,[switch]$Remove)
    $target=Get-RecoveryTarget $Root $Path
    $old=Get-RecoveryHash $target
    $existing=Get-RecoveryPlainItem $target
    if ($existing -and ($existing.Attributes -band [IO.FileAttributes]::ReadOnly)) { throw "Read-only update target: $Path" }
    $new=if ($Remove) { '' } else { Get-UpdateSha256 $NewBytes }
    if ($old -ceq $new) { return }
    $index=$Entries.Count
    if ($old) {
        $backup=Get-UpdateSlot $Workspace old $index
        Write-UpdateDurableFile $backup ([IO.File]::ReadAllBytes($target))
        if ((Get-RecoveryHash $backup) -cne $old) { throw 'Backup verification failed.' }
    }
    if ($new) {
        $stage=Get-UpdateSlot $Workspace new $index
        Write-UpdateDurableFile $stage $NewBytes
        if ((Get-RecoveryHash $stage) -cne $new) { throw 'Staged file verification failed.' }
    }
    $Entries.Add([pscustomobject]@{path=$Path;old=$old;new=$new})
}
function Invoke-UpdateJournalEntry([string]$Root,[string]$Workspace,$Entry,[int]$Index) {
    $target=Get-RecoveryTarget $Root $Entry.path
    if ((Get-RecoveryHash $target) -cne $Entry.old) { throw "File changed before replacement: $($Entry.path)" }
    if ($Entry.old -and (Get-RecoveryHash (Get-UpdateSlot $Workspace old $Index)) -cne $Entry.old) { throw 'Backup changed before replacement.' }
    if ($Entry.new) {
        $stage=Get-UpdateSlot $Workspace new $Index
        if ((Get-RecoveryHash $stage) -cne $Entry.new) { throw 'Staged file changed before replacement.' }
        if ($Entry.old) { [IO.File]::Replace($stage,$target,(Get-UpdateSlot $Workspace removed $Index)) }
        else { [IO.File]::Move($stage,$target) }
    } else {
        [IO.File]::Move($target,(Get-UpdateSlot $Workspace removed $Index))
    }
    if ((Get-RecoveryHash $target) -cne $Entry.new) { throw 'File replacement verification failed.' }
}
function Assert-UpdatedFiles([string]$Root,$Previous,$Target) {
    $next=@{}
    foreach ($f in $Target.files) {
        $next[$f.path]=$true
        $item=Get-UpdateLocalItem $Root $f.path
        if (-not $item -or $item.Length -ne $f.size -or (Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash -ine $f.sha256) {
            throw "Target file verification failed: $($f.path)"
        }
    }
    foreach ($f in $Previous.files) {
        if (-not $next.ContainsKey($f.path) -and (Get-UpdateLocalItem $Root $f.path)) { throw 'Obsolete file remains.' }
    }
    Assert-UpdateInstalledOwnership $Root $Target
}
function Invoke-PreparedUpdate {
    param([string]$Root,$Prepared)
    # This function is called only after confirmation and graceful tray exit.
    $lock=Enter-UpdateLock
    if (-not $lock) { throw 'Close HDMI ARC Surround before applying the update.' }
    $workspace=$null; $created=$false; $committed=$false
    try {
        $Root=Assert-RecoveryRoot $Root
        Assert-UpdateTransactionManifests $Prepared.Previous $Prepared.Target
        Assert-UpdateApplyEnvironment $Root $Prepared.Previous
        $plan=Get-UpdateFilePlan $Root $Prepared.Previous $Prepared.Target
        if ($plan.State -cne 'Ready' -or (Get-UpdatePlanSignature $plan) -cne $Prepared.Signature) { throw 'Update plan changed; check again.' }
        $expected=@($plan.Files | Where-Object Action -cin @('Add','Replace'))
        if ($Prepared.Payloads -isnot [hashtable] -or $Prepared.Payloads.Count -ne $expected.Count) { throw 'Prepared payload set mismatch.' }
        foreach ($f in $expected) {
            if (-not $Prepared.Payloads.ContainsKey($f.Path) -or $Prepared.Payloads[$f.Path] -isnot [byte[]]) { throw 'Missing prepared payload.' }
            Assert-UpdatePayloadBytes $f $Prepared.Payloads[$f.Path]
        }
        if (@($plan.Files | Where-Object Action -cnotin @('Keep','Forget')).Count -gt 256) { throw 'Too many changes for protocol 1.' }
        $protected=Get-UpdateProtectedState $Root
        $workspace=Get-UpdateWorkspace $Root
        [void](New-Item -Path $workspace -ItemType Directory -ErrorAction Stop)
        $created=$true
        Assert-RecoveryWorkspace $workspace
        $entries=New-Object 'Collections.Generic.List[object]'
        foreach ($f in $plan.Files) {
            if ($f.Path -ceq 'VERSION' -or $f.Action -cin @('Keep','Forget')) { continue }
            if ($f.Action -ceq 'Remove') { Add-UpdateJournalEntry $Root $workspace $entries $f.Path $null -Remove }
            else { Add-UpdateJournalEntry $Root $workspace $entries $f.Path $Prepared.Payloads[$f.Path] }
        }
        $launcher=$plan.Files | Where-Object Path -CEQ 'src/TrayLauncher.cs'
        if ($launcher.Action -cne 'Keep') {
            $bytes=New-UpdateLauncherBytes $workspace $Prepared.Payloads[$launcher.Path]
            Add-UpdateJournalEntry $Root $workspace $entries 'HDMI ARC Surround.exe' $bytes
        }
        Add-UpdateJournalEntry $Root $workspace $entries '.installed-files' (Get-UpdateOwnershipBytes $Prepared.Target)
        Add-UpdateJournalEntry $Root $workspace $entries 'VERSION' $Prepared.Payloads['VERSION']
        $journal=[ordered]@{schema=1;entries=@($entries.ToArray())} | ConvertTo-Json -Depth 5 -Compress
        $tmp=Join-Path $workspace 'journal.tmp'
        Write-UpdateDurableFile $tmp ([Text.UTF8Encoding]::new($false).GetBytes($journal))
        [IO.File]::Move($tmp,(Join-Path $workspace 'journal.json'))
        $j=Read-UpdateJournal $workspace
        Write-UpdateDurableFile (Join-Path $workspace 'armed') ([byte[]]@(1))
        for ($i=0;$i -lt $j.entries.Count;$i++) { Invoke-UpdateJournalEntry $Root $workspace $j.entries[$i] $i }
        Assert-UpdatedFiles $Root $Prepared.Previous $Prepared.Target
        if ((Get-UpdateProtectedState $Root) -cne $protected) { throw 'User configuration changed during update.' }
        Set-UpdateDone $workspace commit
        $committed=$true
        Clear-UpdateWorkspace $workspace
        $created=$false
        [pscustomobject]@{State='Updated';Version=$Prepared.Target.version;DownloadBytes=$plan.DownloadBytes}
    } catch {
        $failure=$_.Exception.Message
        if ($created) {
            try { $outcome=Repair-UpdateTransaction $Root }
            catch { throw "Update interrupted: $failure Recovery required: $($_.Exception.Message) Run Recover-Update.bat." }
            if ($outcome -ceq 'commit' -or ($committed -and $outcome -cin @('None','Cleaned'))) { return [pscustomobject]@{State='Updated';Version=$Prepared.Target.version;CleanupWarning=$failure} }
            throw "Update not applied; original files retained or restored. $failure"
        }
        throw
    } finally { Exit-UpdateLock $lock }
}

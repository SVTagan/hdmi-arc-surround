# SPDX-License-Identifier: GPL-3.0-only
# Stable protocol-1 recovery code. No network, imports or downloaded code.
# The updater must not replace this file or the recovery entry points in protocol 1.

function Enter-UpdateLock {
    $mutex=New-Object Threading.Mutex($false,'Local\HDMI-ARC-Surround-v1')
    try {
        try { $acquired=$mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $acquired=$true }
        if ($acquired) { return $mutex }
        $mutex.Dispose()
    } catch { $mutex.Dispose(); throw }
}
function Exit-UpdateLock($Lock) {
    if ($Lock) { $Lock.ReleaseMutex(); $Lock.Dispose() }
}
function Get-UpdateWorkspace([string]$Root) { Join-Path $Root '.update-transaction' }
function Assert-NoPendingUpdate([string]$Root) {
    $path=Get-UpdateWorkspace $Root
    # Get-Item rather than Test-Path: even a dangling reparse point blocks entry.
    try { $null=Get-Item -LiteralPath $path -Force -ErrorAction Stop }
    catch [System.Management.Automation.ItemNotFoundException] { return }
    throw 'Update recovery required. Close the application and run Recover-Update.bat.'
}
function Assert-RecoveryRoot([string]$Root) {
    $item=Get-Item -LiteralPath $Root -Force -ErrorAction Stop
    if (-not $item.PSIsContainer -or $item.FullName -notmatch '^[A-Za-z]:\\' -or
        $item.FullName.TrimEnd('\') -ieq [IO.Path]::GetPathRoot($item.FullName).TrimEnd('\') -or
        ([IO.DriveInfo]::new([IO.Path]::GetPathRoot($item.FullName))).DriveType -ne [IO.DriveType]::Fixed) { throw 'Invalid recovery root.' }
    $parent=$item
    while ($parent) {
        if ($parent.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Reparse point in recovery root.' }
        $parent=$parent.Parent
    }
    $marker=Join-Path $item.FullName '.hdmi-arc-install'
    $m=Get-Item -LiteralPath $marker -Force -ErrorAction Stop
    if ($m.PSIsContainer -or ($m.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $m.Length -ne 25 -or
        [IO.File]::ReadAllText($marker) -cne 'HDMI-ARC-SURROUND-LOCAL-1') { throw 'Not an installed project directory.' }
    $item.FullName
}
function Test-RecoveryPath([string]$Path) {
    if ($Path -cin @('Install.bat','Configure.bat','Start.bat','Uninstall.bat','LICENSE','NOTICE','README.md','README.en.md',
        'THIRD_PARTY_NOTICES.md','CHANGELOG.md','VERSION','.installed-files','HDMI ARC Surround.exe')) { return $true }
    if ($Path.Length -gt 160 -or $Path -cnotmatch '^(src|tools|locales|docs|assets)/([A-Za-z0-9][A-Za-z0-9_.-]*)\z') { return $false }
    $dir=$Matches[1]; $name=$Matches[2]
    if ($name.Contains('..') -or $name.EndsWith('.') -or ($name.Split('.')[0] -match '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$')) { return $false }
    if ($Path -in @('src/UpdateGuard.ps1','tools/Recover-Update.ps1')) { return $false }
    switch ($dir) {
        'src' { return ($name -cmatch '\.(ps1|cs)\z') }
        'tools' { return ($name -cmatch '\.ps1\z') }
        'locales' { return ($name -cmatch '\.json\z') }
        'docs' { return ($name -cmatch '\.md\z') }
        'assets' { return ($name -cmatch '\.svg\z') }
    }
    $false
}
function Get-RecoveryPlainItem([string]$Path,[bool]$Directory=$false) {
    try { $item=Get-Item -LiteralPath $Path -Force -ErrorAction Stop }
    catch [System.Management.Automation.ItemNotFoundException] { return }
    if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
        [bool]$item.PSIsContainer -ne $Directory -or $item.Name -cne [IO.Path]::GetFileName($Path)) { throw "Unexpected recovery path: $Path" }
    $item
}
function Get-RecoveryTarget([string]$Root,[string]$Path) {
    if (-not (Test-RecoveryPath $Path)) { throw 'Invalid journal path.' }
    $parts=$Path.Split('/')
    if ($parts.Length -eq 2) {
        if (-not (Get-RecoveryPlainItem (Join-Path $Root $parts[0]) $true)) { throw 'Managed directory is missing.' }
    }
    $full=Join-Path $Root ($Path.Replace('/','\'))
    [void](Get-RecoveryPlainItem $full)
    $full
}
function Get-RecoveryHash([string]$Path) {
    $item=Get-RecoveryPlainItem $Path
    if (-not $item) { return '' }
    if ($item.Length -gt 2MB) { throw 'Recovery file exceeds limit.' }
    (Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()
}
function Write-UpdateDurableFile([string]$Path,[AllowEmptyCollection()][byte[]]$Bytes) {
    $stream=[IO.File]::Open($Path,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try { $stream.Write($Bytes,0,$Bytes.Length); $stream.Flush($true) }
    finally { $stream.Dispose() }
}
function Get-UpdateSlot([string]$Workspace,[string]$Kind,[int]$Index) {
    if ($Kind -cnotin @('old','new','removed','restore','discard') -or $Index -lt 0 -or $Index -ge 260) { throw 'Invalid transaction slot.' }
    Join-Path $Workspace ('{0}-{1:D3}' -f $Kind,$Index)
}
function Assert-RecoveryWorkspace([string]$Workspace) {
    if (-not (Get-RecoveryPlainItem $Workspace $true)) { throw 'Missing update workspace.' }
    foreach ($item in (Get-ChildItem -LiteralPath $Workspace -Force -ErrorAction Stop)) {
        if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
            ($item.Name -cnotin @('journal.json','journal.tmp','done','done.tmp','armed','launcher.cs','launcher.exe') -and
             $item.Name -cnotmatch '^(old|new|removed|restore|discard)-(0[0-9]{2}|1[0-9]{2}|2[0-5][0-9])\z')) {
            throw 'Unexpected file in update workspace; recovery stopped.'
        }
    }
}
function Read-UpdateJournal([string]$Workspace) {
    Assert-RecoveryWorkspace $Workspace
    $path=Join-Path $Workspace 'journal.json'
    $file=Get-RecoveryPlainItem $path
    if (-not $file) { return }
    if ($file.Length -gt 128KB) { throw 'Invalid update journal length.' }
    $text=[Text.UTF8Encoding]::new($false,$true).GetString([IO.File]::ReadAllBytes($path))
    $j=ConvertFrom-Json -InputObject $text -ErrorAction Stop
    if ($j.schema -isnot [int] -or $j.schema -ne 1 -or $j.entries -isnot [array] -or $j.entries.Count -lt 1 -or $j.entries.Count -gt 258) { throw 'Invalid update journal.' }
    if (@($j.PSObject.Properties.Name | Where-Object { $_ -cnotin @('schema','entries') }).Count) { throw 'Unknown journal key.' }
    $seen=@{}
    foreach ($e in $j.entries) {
        if ($e.path -isnot [string] -or -not (Test-RecoveryPath $e.path) -or $seen.ContainsKey($e.path) -or
            $e.old -isnot [string] -or $e.new -isnot [string] -or
            $e.old -cnotmatch '^([0-9a-f]{64})?\z' -or $e.new -cnotmatch '^([0-9a-f]{64})?\z' -or $e.old -ceq $e.new -or
            @($e.PSObject.Properties.Name | Where-Object { $_ -cnotin @('path','old','new') }).Count) { throw 'Invalid journal entry.' }
        $seen[$e.path]=$true
    }
    $entries=@(foreach ($e in $j.entries) { [ordered]@{path=$e.path;old=$e.old;new=$e.new} })
    $canonical=[ordered]@{schema=1;entries=$entries} | ConvertTo-Json -Depth 5 -Compress
    if ($canonical -cne $text) { throw 'Noncanonical update journal.' }
    $j
}
function Set-UpdateDone([string]$Workspace,[string]$Outcome) {
    if ($Outcome -cnotin @('commit','rollback')) { throw 'Invalid transaction outcome.' }
    $tmp=Join-Path $Workspace 'done.tmp'
    if (Get-RecoveryPlainItem $tmp) { [IO.File]::Delete($tmp) }
    Write-UpdateDurableFile $tmp ([Text.Encoding]::ASCII.GetBytes($Outcome))
    [IO.File]::Move($tmp,(Join-Path $Workspace 'done'))
}
function Clear-UpdateWorkspace([string]$Workspace) {
    Assert-RecoveryWorkspace $Workspace
    # Keep durable completion marker and journal until all backup slots are gone.
    foreach ($item in (Get-ChildItem -LiteralPath $Workspace -Force)) {
        if ($item.Name -cnotin @('journal.json','done')) { [IO.File]::Delete($item.FullName) }
    }
    foreach ($name in @('journal.json','done')) {
        $path=Join-Path $Workspace $name
        if (Get-RecoveryPlainItem $path) { [IO.File]::Delete($path) }
    }
    [IO.Directory]::Delete($Workspace,$false)
}
function Repair-UpdateTransaction {
    # Caller holds the common application mutex. No mutable modules are loaded.
    param([string]$Root)
    $Root=Assert-RecoveryRoot $Root
    $workspace=Get-UpdateWorkspace $Root
    if (-not (Get-RecoveryPlainItem $workspace $true)) { return 'None' }
    $j=Read-UpdateJournal $workspace
    $done=Join-Path $workspace 'done'
    $doneItem=Get-RecoveryPlainItem $done
    $outcome=''
    if ($doneItem) {
        if ($doneItem.Length -notin @(6,8)) { throw 'Invalid completion marker.' }
        $outcome=[IO.File]::ReadAllText($done)
        if ($outcome -cnotin @('commit','rollback')) { throw 'Invalid completion marker.' }
    }
    if (-not $j) {
        # No journal is safe only before mutation or after completed cleanup.
        # An armed marker or mutation slots without the journal are evidence
        # of possible data loss. Never discard the remaining backups.
        if ((Get-RecoveryPlainItem (Join-Path $workspace 'armed')) -or
            @(Get-ChildItem -LiteralPath $workspace -Force | Where-Object Name -Match '^(removed|restore|discard)-').Count) {
            throw 'Update journal missing after mutation may have begun; backups retained.'
        }
        Clear-UpdateWorkspace $workspace
        if ($outcome) { return $outcome }
        return 'Cleaned'
    }
    if ($outcome) {
        foreach ($e in $j.entries) {
            $expected=if ($outcome -ceq 'commit') {$e.new} else {$e.old}
            if ((Get-RecoveryHash (Get-RecoveryTarget $Root $e.path)) -cne $expected) { throw 'Completed update verification failed; backups retained.' }
        }
        Clear-UpdateWorkspace $workspace
        return $outcome
    }
    # Roll back in reverse order. Verify all backups before touching any target.
    for ($i=0;$i -lt $j.entries.Count;$i++) {
        $e=$j.entries[$i]
        $actual=Get-RecoveryHash (Get-RecoveryTarget $Root $e.path)
        if ($actual -cne $e.old -and $actual -cne $e.new -and $actual -cne '') { throw "Unexpected file content during recovery: $($e.path)" }
        if ($e.old -and (Get-RecoveryHash (Get-UpdateSlot $workspace old $i)) -cne $e.old) { throw 'Missing or damaged update backup.' }
    }
    for ($i=$j.entries.Count-1;$i -ge 0;$i--) {
        $e=$j.entries[$i]; $target=Get-RecoveryTarget $Root $e.path
        $actual=Get-RecoveryHash $target
        if ($actual -ceq $e.old) { continue }
        if (-not $e.old) { [IO.File]::Delete($target) }
        else {
            $removed=Get-UpdateSlot $workspace removed $i
            if (-not $actual -and (Get-RecoveryHash $removed) -ceq $e.old) {
                [IO.File]::Move($removed,$target)
            } else {
                $restore=Get-UpdateSlot $workspace restore $i
                if (Get-RecoveryPlainItem $restore) { [IO.File]::Delete($restore) }
                Write-UpdateDurableFile $restore ([IO.File]::ReadAllBytes((Get-UpdateSlot $workspace old $i)))
                if ($actual) {
                    $discard=Get-UpdateSlot $workspace discard $i
                    if (Get-RecoveryPlainItem $discard) { [IO.File]::Delete($discard) }
                    [IO.File]::Replace($restore,$target,$discard)
                }
                else { [IO.File]::Move($restore,$target) }
            }
        }
        if ((Get-RecoveryHash $target) -cne $e.old) { throw 'Rollback verification failed.' }
    }
    Set-UpdateDone $workspace rollback
    Clear-UpdateWorkspace $workspace
    'rollback'
}

# SPDX-License-Identifier: GPL-3.0-only
# On-demand tray update helpers; no periodic network requests.
function Get-UpdateDialogText($Messages,$Plan) {
    $count=@($Plan.Files | Where-Object Action -cin @('Add','Replace')).Count
    $remove=@($Plan.Files | Where-Object Action -ceq 'Remove').Count
    $suffix=if ($Plan.Prerelease) { $Messages.TrayUpdatePrerelease } else { '' }
    $size=[Math]::Ceiling($Plan.DownloadBytes/1KB)
    $Messages.TrayUpdateAvailable -f $Plan.CurrentVersion,$Plan.TargetVersion,$suffix,$count,$size,$remove
}
function Get-UpdateConflictText($Messages,$Plan) {
    $paths=@($Plan.Files | Where-Object Action -ceq 'Conflict' | ForEach-Object Path)
    $lines=@($paths | Select-Object -First 8)
    if ($paths.Count -gt 8) { $lines+=($Messages.TrayUpdateMore -f ($paths.Count-8)) }
    $Messages.TrayUpdateConflicts -f ($lines -join [Environment]::NewLine)
}

# Pipe data only, never commands, and never write downloaded files to a temp
# location outside the journal. Both manifests are canonical protocol-1 JSON.
function ConvertTo-UpdateHandoff($Prepared) {
    Assert-UpdateTransactionManifests $Prepared.Previous $Prepared.Target
    $payloads=@(foreach ($p in $Prepared.Payloads.Keys) {
        [ordered]@{path=$p;data=[Convert]::ToBase64String($Prepared.Payloads[$p])}
    })
    $text=[ordered]@{schema=1;previous=(ConvertTo-UpdateManifestText $Prepared.Previous);
        target=(ConvertTo-UpdateManifestText $Prepared.Target);signature=$Prepared.Signature;payloads=$payloads} |
        ConvertTo-Json -Depth 5 -Compress
    if ($text.Length -gt 24MB) { throw 'Update handoff exceeds limit.' }
    $text
}
function ConvertFrom-UpdateHandoff([string]$Text) {
    if (-not $Text -or $Text.Length -gt 24MB) { throw 'Invalid update handoff length.' }
    $data=ConvertFrom-Json -InputObject $Text -ErrorAction Stop
    Assert-UpdateKeys $data @('schema','previous','target','signature','payloads')
    if ($data.schema -isnot [int] -or $data.schema -ne 1 -or $data.previous -isnot [string] -or
        $data.target -isnot [string] -or $data.signature -isnot [string] -or $data.signature.Length -gt 256KB -or
        $data.payloads -isnot [array] -or $data.payloads.Count -gt 256) { throw 'Invalid update handoff.' }
    $old=ConvertFrom-UpdateManifestBytes ([Text.Encoding]::UTF8.GetBytes($data.previous))
    $new=ConvertFrom-UpdateManifestBytes ([Text.Encoding]::UTF8.GetBytes($data.target))
    Assert-UpdateTransactionManifests $old $new
    $files=@{}; foreach ($f in $new.files) { $files[$f.path]=$f }
    $payloads=@{}; $total=0L
    foreach ($p in $data.payloads) {
        Assert-UpdateKeys $p @('path','data')
        if ($p.path -isnot [string] -or -not $files.ContainsKey($p.path) -or $files[$p.path].path -cne $p.path -or
            $payloads.ContainsKey($p.path) -or $p.data -isnot [string] -or $p.data.Length -gt 2796204) { throw 'Invalid handoff payload entry.' }
        $bytes=[Convert]::FromBase64String($p.data)
        $f=$files[$p.path]
        Assert-UpdatePayloadBytes ([pscustomobject]@{Path=$f.path;Size=$f.size;Sha256=$f.sha256}) $bytes
        $total+=$bytes.Length
        if ($total -gt 16MB) { throw 'Handoff payload exceeds limit.' }
        $payloads[$p.path]=$bytes
    }
    [pscustomobject]@{Previous=$old;Target=$new;Signature=$data.signature;Payloads=$payloads}
}

function Start-UpdateHandoff {
    param([string]$Root,[ValidateSet('ru','en')][string]$Language,$Prepared)
    $text=ConvertTo-UpdateHandoff $Prepared
    $parent=[Diagnostics.Process]::GetCurrentProcess()
    try { $ticks=$parent.StartTime.ToUniversalTime().Ticks } finally { $parent.Dispose() }
    $info=New-Object Diagnostics.ProcessStartInfo
    $info.FileName=Join-Path $PSHOME 'powershell.exe'
    $info.Arguments=('-NoProfile -ExecutionPolicy Bypass -STA -File "{0}" -ParentId {1} -ParentTicks {2} -Language {3}' -f
        (Join-Path $Root 'tools\Apply-Update.ps1'),$PID,$ticks,$Language)
    $info.WorkingDirectory=$Root
    $info.UseShellExecute=$false; $info.CreateNoWindow=$true
    $info.RedirectStandardInput=$true; $info.RedirectStandardOutput=$true
    $child=[Diagnostics.Process]::Start($info)
    if (-not $child) { throw 'Update process did not start.' }
    $ready=$false
    try {
        $writer=$child.StandardInput
        $task=$writer.WriteAsync($text)
        if (-not $task.Wait(15000)) { throw 'Update handoff write timed out.' }
        $writer.Close()
        $ack=$child.StandardOutput.ReadLineAsync()
        if (-not $ack.Wait(15000) -or $ack.Result -cne 'HDMI-UPDATE-READY-1' -or $child.HasExited) { throw 'Update process did not acknowledge handoff.' }
        $ready=$true
    } finally {
        # The child has not been allowed to mutate anything until this parent exits.
        if (-not $ready -and -not $child.HasExited) { $child.Kill(); [void]$child.WaitForExit(5000) }
        $child.Dispose()
    }
}

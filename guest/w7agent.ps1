# w7agent.ps1 v3 - win7ctl session agent (PowerShell 2.0 compatible)
# Runs inside the interactive Windows session of the logged-on user and polls a
# job folder on the VirtualBox shared folder. No network listener, no service,
# no stored secret.
#
# Guarantees
#  * single instance: named mutex Global\WIN7LAB_w7agent; a second instance exits
#    at once and writes agent.refused (it never touches the queue)
#  * liveness: heartbeat agent.alive rewritten every loop AND every second while
#    a job runs (state=busy:<id>), so a long job never looks like a dead agent
#  * at-most-once: a job is claimed by renaming <id>.job -> <id>.taken (atomic);
#    the host cancels by renaming <id>.job -> <id>.cancelled; only one rename wins
#  * no late execution: DEADLINE (UTC, guest clock, computed by the host) is
#    checked after the claim; an expired job is reported rc=125 and NOT executed
#  * claim journal in <Root>\in : <id>.taken (claimed/executing, kept until the
#    result is published) -> <id>.publishing (result fully written as rc.tmp) ->
#    removed once <id>.rc is published. <id>.child records the child PID + start.
#    Recovery at start, never re-executing anything:
#      .taken                     -> rc=126 interrupted (child state reported,
#                                    partial output attached, effects NOT undone)
#      .publishing + out\<id>.rc  -> result already published: preserved as is
#      .publishing + rc.tmp       -> publication completed (rename)
#      .publishing alone          -> result already consumed by the host: cleanup
#    Summary written to <Root>\agent.recovery.
#  * test-only fault injection: <Root>\agent.fault containing exit_before_rc or
#    exit_after_publish makes the agent exit abruptly at that point (one shot)
#
# Stop: TYPE=stop (PURGE=1 also deletes %TEMP%\w7agent once the loop has ended)
#
# Job file <Root>\in\<id>.job (UTF-8):
#   TYPE=run|launch|stop   SHELL=cmd|ps   TIMEOUT=<s>   ENC=oem|utf8
#   DEADLINE=<yyyy-MM-ddTHH:mm:ss.fffZ>   CWD=<dir>
#   ---
#   <body>
# Results: <Root>\out\<id>.stdout / .stderr (UTF-8), then <id>.rc (rename, last).

param([string]$Root = '\\vboxsvr\w7lab\agent')

$ErrorActionPreference = 'Stop'
$Version = '3'
$in   = Join-Path $Root 'in'
$out  = Join-Path $Root 'out'
$work = Join-Path $env:TEMP 'w7agent'
$utf8 = New-Object System.Text.UTF8Encoding($false)
$oem  = [System.Text.Encoding]::GetEncoding([System.Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage)
$me   = [System.Diagnostics.Process]::GetCurrentProcess()
$alive = Join-Path $Root 'agent.alive'

# ---- single instance ------------------------------------------------------
$mutex = New-Object System.Threading.Mutex($false, 'Global\WIN7LAB_w7agent')
$owned = $false
try { $owned = $mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $owned = $true }
if (-not $owned) {
    [System.IO.File]::WriteAllText((Join-Path $Root 'agent.refused'),
        "pid=$($me.Id)`r`nts=$([DateTime]::UtcNow.ToString('o'))`r`nreason=another w7agent holds Global\WIN7LAB_w7agent`r`n", $utf8)
    exit 0
}

$workPreexisted = Test-Path -LiteralPath $work
foreach ($d in @($in, $out, $work)) { if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d | Out-Null } }
$started = [DateTime]::UtcNow.ToString('o')
$script:purge = $false

function Write-Heartbeat([string]$state, [string]$child = '') {
    $t = "pid=$($me.Id)`r`nsession=$($me.SessionId)`r`nuser=$env:USERDOMAIN\$env:USERNAME`r`nversion=$Version`r`n" +
         "started=$started`r`nwork_preexisted=$workPreexisted`r`nstate=$state`r`nchild=$child`r`nts=$([DateTime]::UtcNow.ToString('o'))`r`n"
    $tmp = "$alive.tmp"
    [System.IO.File]::WriteAllText($tmp, $t, $utf8)
    Move-Item -Force $tmp $alive
}

function Fault([string]$point) {
    $f = Join-Path $Root 'agent.fault'
    if ((Test-Path -LiteralPath $f) -and ([System.IO.File]::ReadAllText($f).Trim() -eq $point)) {
        Remove-Item -Force -LiteralPath $f
        [Environment]::Exit(97)                      # abrupt: no finally, mutex abandoned
    }
}

# Publish a result. While a claim marker exists it goes .taken -> .publishing once the
# result is completely written (as rc.tmp), and disappears only after rc is published.
function Write-Result([string]$id, [string]$so, [string]$se, [int]$rc, [string]$extra) {
    [System.IO.File]::WriteAllText((Join-Path $out "$id.stdout"), $so, $utf8)
    [System.IO.File]::WriteAllText((Join-Path $out "$id.stderr"), $se, $utf8)
    $tmp = Join-Path $out "$id.rc.tmp"
    [System.IO.File]::WriteAllText($tmp, "rc=$rc`r`n$extra", $utf8)
    $taken = Join-Path $in "$id.taken"; $pub = Join-Path $in "$id.publishing"
    if (Test-Path -LiteralPath $taken) { [System.IO.File]::Move($taken, $pub) }
    Fault 'exit_before_rc'
    Move-Item -Force $tmp (Join-Path $out "$id.rc")
    Fault 'exit_after_publish'
    foreach ($f in @($pub, (Join-Path $in "$id.child"))) { Remove-Item -Force -ErrorAction SilentlyContinue -LiteralPath $f }
}

function Write-Child([string]$id, $p) {
    $t = "pid=$($p.Id)`r`nstart_ticks=$($p.StartTime.ToUniversalTime().Ticks)`r`n"
    [System.IO.File]::WriteAllText((Join-Path $in "$id.child"), $t, $utf8)
}

# Shared read: an orphan child may still hold the redirection file open for writing.
function Read-Raw([string]$path, $enc) {
    if (-not (Test-Path -LiteralPath $path)) { return '' }
    $fs = New-Object System.IO.FileStream($path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read,
                                          ([System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete))
    try { $sr = New-Object System.IO.StreamReader($fs, $enc); return $sr.ReadToEnd() } finally { $fs.Close() }
}

function Invoke-Job([string]$taken, [string]$id) {
    $text = [System.IO.File]::ReadAllText($taken, $utf8)       # .taken stays until Write-Result publishes
    $sep = $text.IndexOf("`n---")
    if ($sep -lt 0) { Write-Result $id '' 'malformed job (no --- separator)' 2 ''; return $true }
    $hdr = @{}
    foreach ($l in $text.Substring(0, $sep).Split("`n")) {
        $l = $l.Trim(); $i = $l.IndexOf('=')
        if ($i -gt 0) { $hdr[$l.Substring(0, $i)] = $l.Substring($i + 1) }
    }
    $body = $text.Substring($text.IndexOf("`n", $sep + 1) + 1)

    # no late execution
    if ($hdr['DEADLINE']) {
        $dl = [DateTime]::Parse($hdr['DEADLINE'], [Globalization.CultureInfo]::InvariantCulture,
                                [Globalization.DateTimeStyles]::AdjustToUniversal -bor [Globalization.DateTimeStyles]::AssumeUniversal)
        if ([DateTime]::UtcNow -gt $dl) {
            Write-Result $id '' "expired: deadline $($hdr['DEADLINE']) passed before start, not executed" 125 'expired=1'
            return $true
        }
    } elseif ($hdr['TYPE'] -ne 'stop') {
        Write-Result $id '' 'refused: job without DEADLINE' 2 ''; return $true
    }

    $type = $hdr['TYPE']; $cwd = $hdr['CWD']
    if (-not $cwd) { $cwd = $env:USERPROFILE }
    if ($type -eq 'stop') {
        if ($hdr['PURGE'] -eq '1') { $script:purge = $true }
        Write-Result $id 'agent stopping' '' 0 ''; return $false
    }

    if ($type -eq 'launch') {
        try {
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $line = $body.Trim()
            if ($line.StartsWith('"')) { $e = $line.IndexOf('"', 1); $psi.FileName = $line.Substring(1, $e - 1); $psi.Arguments = $line.Substring($e + 1).Trim() }
            else { $e = $line.IndexOf(' '); if ($e -lt 0) { $psi.FileName = $line } else { $psi.FileName = $line.Substring(0, $e); $psi.Arguments = $line.Substring($e + 1) } }
            $psi.WorkingDirectory = $cwd
            $psi.UseShellExecute = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $pidtxt = ''; if ($p) { $pidtxt = "pid=$($p.Id)"; try { Write-Child $id $p } catch { } }
            Write-Result $id $pidtxt '' 0 $pidtxt
        } catch { Write-Result $id '' $_.Exception.Message 1 '' }
        return $true
    }

    if ($type -eq 'run') {
        $timeout = 60; if ($hdr['TIMEOUT']) { $timeout = [int]$hdr['TIMEOUT'] }
        $enc = $oem; if ($hdr['ENC'] -eq 'utf8') { $enc = $utf8 }
        $so = Join-Path $work "$id.so"; $se = Join-Path $work "$id.se"
        if ($hdr['SHELL'] -eq 'ps') {
            $script = Join-Path $work "$id.ps1"
            [System.IO.File]::WriteAllText($script, $body, (New-Object System.Text.UTF8Encoding($true)))
            $cmdline = "/c powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$script`" > `"$so`" 2> `"$se`" < NUL"
        } else {
            $script = Join-Path $work "$id.cmd"
            [System.IO.File]::WriteAllText($script, $body, $oem)
            $cmdline = "/c `"`"$script`" > `"$so`" 2> `"$se`" < NUL`""
        }
        $psi = New-Object System.Diagnostics.ProcessStartInfo('cmd.exe', $cmdline)
        $psi.WorkingDirectory = $cwd; $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
        $t0 = Get-Date
        try { $p = [System.Diagnostics.Process]::Start($psi) } catch { Write-Result $id '' $_.Exception.Message 1 ''; return $true }
        Write-Child $id $p
        $rc = 0; $extra = ''; $done = $false
        $end = $t0.AddSeconds($timeout)
        while (-not $done) {
            if ($p.WaitForExit(1000)) { $done = $true; $rc = $p.ExitCode; break }
            Write-Heartbeat "busy:$id" $p.Id
            if ((Get-Date) -gt $end) {
                & taskkill.exe /T /F /PID $p.Id 2>&1 | Out-Null
                $rc = 124; $extra = "timeout=$timeout"; $done = $true
            }
        }
        $ms = [int]((Get-Date) - $t0).TotalMilliseconds
        Start-Sleep -Milliseconds 100
        Write-Result $id (Read-Raw $so $enc) (Read-Raw $se $enc) $rc "$extra`r`nms=$ms"
        foreach ($f in @($so, $se, $script)) { Remove-Item -Force -ErrorAction SilentlyContinue -LiteralPath $f }
        return $true
    }
    Write-Result $id '' "unknown TYPE '$type'" 2 ''
    return $true
}

function Child-State([string]$id) {
    $f = Join-Path $in "$id.child"
    if (-not (Test-Path -LiteralPath $f)) { return @('none', '') }   # died before the child started
    $kv = @{}; foreach ($l in [System.IO.File]::ReadAllLines($f)) { $i = $l.IndexOf('='); if ($i -gt 0) { $kv[$l.Substring(0, $i)] = $l.Substring($i + 1) } }
    $cp = $null; try { $cp = Get-Process -Id ([int]$kv['pid']) -ErrorAction Stop } catch { }
    if ($cp -and ($cp.StartTime.ToUniversalTime().Ticks -eq [long]$kv['start_ticks'])) { return @('running', $kv['pid']) }
    return @('exited', $kv['pid'])                                    # gone (or PID reused by another process)
}

function Recover {
    $log = @()
    foreach ($t in (Get-ChildItem -Path $in -Filter '*.taken')) {
      $id = $t.BaseName
      try {
        $enc = $oem; if ([System.IO.File]::ReadAllText($t.FullName, $utf8) -match "ENC=utf8") { $enc = $utf8 }
        $cs = Child-State $id
        $so = Join-Path $work "$id.so"; $se = Join-Path $work "$id.se"
        $pso = Read-Raw $so $enc; $pse = Read-Raw $se $enc
        # a result left as rc.tmp while still .taken was never committed: discard it, report the interruption
        Remove-Item -Force -ErrorAction SilentlyContinue -LiteralPath (Join-Path $out "$id.rc.tmp")
        if (Test-Path -LiteralPath (Join-Path $out "$id.rc")) { $log += "$id preserved (rc already published)" }
        else {
            $msg = "interrupted: the agent died while this job was claimed. The job was NOT re-executed and its effects were NOT undone. " +
                   "child=$($cs[0]) pid=$($cs[1]) (running = still executing outside the agent; exited = finished or killed, exit code unknown). " +
                   "Partial stdout/stderr captured before the interruption are attached."
            Write-Result $id $pso ($pse + "`r`n" + $msg) 126 "interrupted=1`r`nchild=$($cs[0])`r`nchild_pid=$($cs[1])"
            $log += "$id interrupted rc=126 child=$($cs[0]) pid=$($cs[1])"
        }
        Remove-Item -Force -ErrorAction SilentlyContinue -LiteralPath $t.FullName
        Remove-Item -Force -ErrorAction SilentlyContinue -LiteralPath (Join-Path $in "$id.child")
        if ($cs[0] -ne 'running') { foreach ($f in @($so, $se, (Join-Path $work "$id.cmd"), (Join-Path $work "$id.ps1"))) { Remove-Item -Force -ErrorAction SilentlyContinue -LiteralPath $f } }
      } catch { $log += "$id RECOVERY ERROR (journal kept, retried at next start, never executed): $($_.Exception.Message)" }
    }
    foreach ($t in (Get-ChildItem -Path $in -Filter '*.publishing')) {
      try {
        $id = $t.BaseName; $rcf = Join-Path $out "$id.rc"; $tmp = Join-Path $out "$id.rc.tmp"
        if (Test-Path -LiteralPath $rcf) { $log += "$id preserved (rc already published, kept unchanged)" }
        elseif (Test-Path -LiteralPath $tmp) { Move-Item -Force $tmp $rcf; $log += "$id publication completed (rc.tmp -> rc), not re-executed" }
        else { $log += "$id already consumed by the host (no result to publish), not re-executed" }
        Remove-Item -Force -ErrorAction SilentlyContinue -LiteralPath $t.FullName
        Remove-Item -Force -ErrorAction SilentlyContinue -LiteralPath (Join-Path $in "$id.child")
      } catch { $log += "$($t.BaseName) RECOVERY ERROR (journal kept): $($_.Exception.Message)" }
    }
    # work files left by orphan children (still running at an earlier recovery): purge after 1 day
    foreach ($f in (Get-ChildItem -Path $work -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-1) })) {
        Remove-Item -Force -ErrorAction SilentlyContinue -LiteralPath $f.FullName
    }
    if ($log.Count -eq 0) { $log = @('nothing to recover') }
    [System.IO.File]::WriteAllText((Join-Path $Root 'agent.recovery'), "started=$started`r`n" + ($log -join "`r`n") + "`r`n", $utf8)
}

try {
    Recover
    $running = $true; $misses = 0
    while ($running) {
        try {
            Write-Heartbeat 'idle'
            $misses = 0
            foreach ($j in (Get-ChildItem -Path $in -Filter '*.job' | Sort-Object Name)) {
                $id = $j.BaseName
                $taken = Join-Path $in "$id.taken"
                try { [System.IO.File]::Move($j.FullName, $taken) } catch { continue }   # cancelled by host or gone
                Write-Heartbeat "busy:$id"
                $ok = $true
                try { $ok = Invoke-Job $taken $id }
                catch { try { Write-Result $id '' ("agent error: " + $_.Exception.Message) 3 '' } catch { } }
                if (-not $ok) { $running = $false; break }
            }
        } catch {
            $misses++
            if ($misses -gt 120) { $running = $false }   # share gone ~1 min: exit
        }
        if ($running) { Start-Sleep -Milliseconds 400 }
    }
} catch {
    [System.IO.File]::WriteAllText((Join-Path $Root 'agent.error'), "pid=$($me.Id)`r`nts=$([DateTime]::UtcNow.ToString('o'))`r`nerror=$($_.Exception.Message)`r`n", $utf8)
} finally {
    Remove-Item -Force -ErrorAction SilentlyContinue $alive
    if ($script:purge) { Remove-Item -Recurse -Force -ErrorAction SilentlyContinue -LiteralPath $work }
    $mutex.ReleaseMutex()
}

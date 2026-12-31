# Contract — host ↔ session agent protocol (w7agent v3)

Channel: a **transient** VirtualBox shared folder (`share_name`, default `w7lab`) mapped to `share_host` (mode 0700, owned by the user) and seen in the guest as `\\vboxsvr\<share_name>`. No network port, no Windows password.

## 1. Shared-folder verification (before every use)
`win7ctl` reads the **effective** configuration (`VBoxManage showvminfo`) and requires: exactly one mapping with that name, kind *transient*, real path equal to `share_host`, *writable*; host directory existing, not a symlink, owned by the user, mode 0700. Otherwise it fails and reads/writes nothing. `share --remove` performs the same check, so it can never remove a permanent (machine) share.

## 2. Single agent
- Named mutex `Global\WIN7LAB_w7agent` taken with `WaitOne(0)`; an abandoned mutex (killed agent) is re-acquired.
- A second instance writes `agent.refused` (pid, ts, reason) and exits **without touching the queue**.
- Host: `agent start` is a no-op on a fresh heartbeat, **refuses** a stale one (> 10 s) unless `--force`; even forced, the mutex forbids a duplicate and the host reports it.

## 3. Heartbeat `agent.alive`
`pid, session, user, version, started, work_preexisted, state=idle|busy:<id>, child=<pid>, ts` (UTC, guest clock). Rewritten (tmp + rename) every loop (≤ 0.4 s) **and every second while a job runs**. The host re-reads for up to 2 s when the file is briefly missing (rename race on vboxsf). Clock skew = `ts` − host mtime.

## 4. Job file `in/<id>.job` (UTF-8, written as `.tmp` then renamed)
```
TYPE=run|launch|stop   SHELL=cmd|ps   TIMEOUT=<s>   ENC=oem|utf8
DEADLINE=<UTC ISO, guest clock>   [CWD=<dir>]   [PURGE=1 for stop]
---
<body>
```

## 5. Claim journal and life cycle
States, all in `in/`:

| File | Meaning |
|---|---|
| `<id>.job` | queued |
| `<id>.taken` | claimed by the agent (atomic rename), executing. **Kept until the result is published.** |
| `<id>.child` | child process `pid` + `start_ticks` (written as soon as the child starts) |
| `<id>.publishing` | result completely written (`out/<id>.stdout`, `.stderr`, `.rc.tmp`); publication in progress |
| *(none)* | `out/<id>.rc` published (rename), markers removed |

1. Host writes the job with `DEADLINE = now + queue_wait (30 s) + skew`.
2. Agent claims by renaming `.job → .taken`; a failed rename means cancelled/gone → skipped.
3. Agent checks `DEADLINE` **after** the claim: passed → rc=125 `expired`, **not executed**. A job without DEADLINE (except stop) → rc=2.
4. Host: if not claimed within `queue_wait`, it cancels with `.job → .cancelled` (only one of the two renames wins) → rc=125 “it will never run”. `exec --detach` skips this wait; the agent-side DEADLINE still applies.
5. Execution: `run` waits with `TIMEOUT` (then `taskkill /T /F`, rc=124); `launch` starts with ShellExecute in the interactive session and returns `pid=`; `stop` ends the loop (PURGE=1 deletes `%TEMP%\w7agent` afterwards).
6. Publication: write stdout, stderr, `rc.tmp` → rename `.taken → .publishing` → rename `rc.tmp → rc` → delete `.publishing` and `.child`.

## 6. Recovery at agent start (never re-executes anything)
| Found | Action | Reported as |
|---|---|---|
| `.taken` (+ `.child`) | the agent died while the job ran. Child state checked by PID **and start time** (`running` / `exited` / `none`). Partial stdout/stderr attached (shared read: an orphan child may still be writing). An uncommitted `rc.tmp` is discarded. Result rc=**126**. | `<id> interrupted rc=126 child=<state> pid=<n>` |
| `.publishing` + `out/<id>.rc` | result already published | `<id> preserved` (files untouched) |
| `.publishing` + `out/<id>.rc.tmp` | died between commit and publish | `<id> publication completed` (rename only) |
| `.publishing` alone | the host already consumed the result | `<id> already consumed` (cleanup only) |

Summary in `agent.recovery` (first line `started=<agent start>`), printed by `win7ctl agent start`. A failure while recovering one job keeps its journal for the next start and is reported; it never stops the agent. A fatal agent error is written to `agent.error`.

**Three distinct events:**
- *Agent interruption* (agent killed/crashed): job reported rc=126, **its child keeps running** if it was running, nothing is retried, **effects are not undone**.
- *Child stop* (child killed, agent alive): ordinary result published with the child's exit code.
- *Cancellation* (job not started in time): rc=125, never executed. There is no undo of effects in any case.

The agent is sequential: while a job runs, the only way to stop its child is the job's own `--timeout`, or a process started beforehand outside the queue (see `scenarios/qualify.sh` F, and LAB-003 Q1d).

## 7. Host return codes
Windows command rc · 1 = unhandled PowerShell error (trap) · 2 = win7ctl error · 124 = execution timeout · 125 = expired/cancelled, never executed · 126 = interrupted by the agent's death (`win7ctl result <id>` after `agent start --force`).

## 8. Encoding and quoting
cmd: script written in the guest OEM code page, output decoded with it. PowerShell: UTF-8 BOM script, output forced to UTF-8. PowerShell literals `'…'` with doubled apostrophes and `-LiteralPath` everywhere. `launch`: one host argument = one Windows argument (`list2cmdline`).

## 9. Test-only fault injection
`<share>/agent/agent.fault` containing `exit_before_rc` or `exit_after_publish` makes the agent call `[Environment]::Exit(97)` at that point of the next publication (one shot, file deleted first). Used by `scenarios/qualify.sh` G; never needed in operation.

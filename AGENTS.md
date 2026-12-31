# AGENTS.md — using win7ctl autonomously

Operating guide for any coding agent (Claude Code reads it through `CLAUDE.md`; Codex and others read `AGENTS.md`). It assumes nothing about the agent or its provider.

You drive a Windows 7 VirtualBox VM from the Linux host with `win7ctl` (in the PATH after `make install`). The machine-specific facts (VM name, account, installed software, local restrictions) live in the **local entry point** of the workstation, outside this repository; read it first if it exists. `win7ctl config` prints the effective configuration, including `keyboard` (`fr-FR` or `en-US`): it must be the input language of the guest windows you type into.

## 1. Start (always)
```bash
win7ctl status
```
Expected: `state=running`, `runlevel=3`, `logged_in=<user>`, `share=ok`, `agent=running`.
- `share=NOT OK (...)` → `win7ctl share` (never bypass the check: the message says what is wrong)
- `agent=stopped` → `win7ctl agent start` · `agent=stale` → take a screenshot, then `win7ctl agent start --force` (the guest mutex forbids a duplicate)
- `state=poweroff` → `win7ctl start` · `state=paused` → the host was suspended or the VM paused: ask the human · empty `logged_in` → **ask the human to log on**; never look for a password.
- `agent start` prints `recovery:` lines: read them (see §4).

## 2. Work
| Need | Command |
|---|---|
| Command / script | `win7ctl exec '…'` · `win7ctl exec --ps '…'` (prefer `--ps` with non-ASCII text) · `--timeout 300` · `--file script` |
| Asynchronous job | `id=$(win7ctl exec --detach '…')` then `win7ctl result $id --wait 120` |
| Files | `win7ctl mkdir`, `upload SRC DEST`, `download SRC DEST` (spaces, accents, apostrophes are fine) |
| Visible application | `win7ctl launch 'C:\…\app.exe' arg…` → `pid=N` (Java GUI: `javaw.exe`) |
| See | `win7ctl screenshot /tmp/x.png [--crop x,y,w,h]` then **read the image** |
| Windows | `win7ctl windows` (`*` = foreground, `x,y,w,h`) · `win7ctl activate <PID|title>` |
| Act | `click X Y [--double|--right] --expect <title>` · `drag X1 Y1 X2 Y2` · `wheel X Y N` (N>0 scrolls down) · `type '…' --expect <title>` · `key ctrl+s --expect <title>` |
| Processes | `win7ctl processes app.exe` · `win7ctl kill PID [--force] [--tree]` |

Work inside the configured `guest_workdir` (default `C:\w7lab`).

## 3. Rules
1. **Pass `--expect <title>`** to every `type`/`key`/click that changes something: input goes to the foreground window, including the user's own applications. For `type`/`key` it also refuses when that window's input language is not the configured `keyboard`; switch the layout only if the human allows it.
2. `kill` only numeric PIDs of processes you started; never close a window you did not open.
3. A **PASS** needs real evidence: a screenshot you read **and** a verified effect (file downloaded and compared). A process in `tasklist` is not a usable window.
4. Never change, without the human's approval: network/NAT, firewall, permanent shared folders, Guest Additions, installed software, services, scheduled tasks; never reboot Windows; never touch customer data.
5. Save text files as UTF-8 (the guest ANSI code page may not be cp1252).
6. Leave the desktop as you found it (close your windows; some apps remember their window position).

## 4. Return codes
Windows rc · 1 unhandled PowerShell error · 2 win7ctl error (explicit message) · 124 timeout (process tree killed) · 125 expired/cancelled, **never executed** · 126 the agent died during the job: **it was not re-run, its child may still be running, its effects were not undone** — check the real state (files, processes) before deciding anything, then fetch the recovered result with `win7ctl result <id>`.

## 5. Limits
Sequential agent (a long job delays the others; beyond `--queue-wait` they are cancelled, rc=125). Dialogs such as “Save As” are driven by coordinates read on a screenshot. A locked screen or screen saver blocks interaction. Typing is limited to cp1252 characters; CapsLock on = refusal.

## 6. Qualification
`scenarios/qualify.sh OUTDIR` and `scenarios/qualify_keyboard.sh <layout> OUTDIR` qualify a change on the real VM. They kill and restart the agent on purpose and take the foreground: run them **only on a VM reserved for testing, with the human's agreement**, never while someone else uses it. `python3 tests/test_kbd.py` runs offline. Run them after any change to `win7ctl`, `kbd.py` or `guest/w7agent.ps1`.

## 7. Security
The agent has the logged-on user's full rights and is not an isolation boundary: never run untrusted commands through it.

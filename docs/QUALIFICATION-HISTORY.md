# Qualification history

All qualifications were run on a real Windows 7 SP1 x64 VirtualBox guest (Guest Additions 5.1.34, VirtualBox 7.0.16 host, fr-FR AZERTY, PowerShell 2.0, Java 8 with JavaFX). PASS = demonstrated on the VM; vendor documentation was never accepted as proof.

## LAB-001 — exploration (2026-12-30)
Compared Guest Control, VirtualBox screen/keyboard/mouse, VNC, RDP, SSH and a session agent.
- PASS: screenshots; keyboard after writing a fr-FR scancode table (`keyboardputstring` FAILS on AZERTY: it assumes a US layout); mouse through the **Java** XPCOM bindings (the Python bindings segfault on Python 3.12); transient shared folder; session agent (exec, stdout/stderr/rc, timeout, transfers with SHA-256 check, visible GUI launch, windows, foreground, kill); full Notepad scenario (10 steps) and JavaFX scenario (compile in the guest, click, type, file verified).
- Findings: guest ANSI code page may differ from cp1252 (file saved as ANSI loses characters → save as UTF-8); PowerShell 2.0 `-File` returns 0 on an unhandled throw (trapped since); Windows foreground lock (synthetic Alt tap before `SetForegroundWindow`).
- Blocked/not tested by decision: Guest Control (needs a Windows password), VNC (needs a VRDE port), SSH, RDP, MCP. **Decision: keep local VirtualBox channels + session agent; no password, no extra port.**

## LAB-002 — consolidation (2026-12-30)
- Single agent: named mutex; heartbeat every second during jobs; stale heartbeat never starts a second agent (simulated hung agent: refused without `--force`, refused by the mutex with it; one process left).
- No late execution: atomic claim/cancel renames + start DEADLINE; restart with leftover jobs (expired → 125 not run, valid → run, without deadline → refused).
- `kill` by numeric PID only; apostrophes in paths (`psq` + `-LiteralPath`), injection attempt inert; effective shared-folder verification (6 refusal cases, including a permanent share and a read-only mapping); corrected rollback executed for real, reinstall proves no leftover.
- GUI gestures: double-click, right-click + context menu, drag selection, window drag, wheel both ways — each verified in the saved file.
- Defects found and fixed: heartbeat rename race on vboxsf (false “agent stopped”), wrong wheel direction in help, `%TEMP%\w7agent` not removable by a job (`agent stop --purge`).

## LAB-003 — claim journal and recovery (2026-12-30)
- Defect from the LAB-002 review: `.taken` was deleted before execution. Now kept until the result is published (`.taken → .publishing → rc`), with `.child` (PID + start time).
- Real interruption: the agent killed by an independent process (`Stop-Process -Force`) during a synthetic 20 s / 45 s command → host reports rc=126; journal really written by the agent; restart reports `interrupted child=exited|running`; recovered result rc=126 with partial output; the orphan child ran to its end; one start only (no re-execution).
- Child stop vs agent interruption: killing only the child (agent alive) publishes an ordinary result (rc=1).
- Abrupt agent exit (`Environment.Exit`, mutex abandoned) after publication → result preserved byte-for-byte; before the final rename → publication completed; after the host consumed it → nothing republished; never re-executed.
- Defect found and fixed: with the orphan child still running, recovery crashed on a sharing violation (redirection file held open) → shared read, per-item protection, `agent.error`.
- Full suite `scenarios/qualify.sh` (A–I, including Notepad and JavaFX) on the final repository sources before tagging v0.1.0.

## LAB-004 — keyboard layouts and open-source preparation (2026-12-31)
- `en-US` QWERTY added next to `fr-FR` AZERTY. `fr-FR` mapping identical to 0.1.0 for 334 characters and chords (offline golden test).
- On the real guest, for each layout (`scenarios/qualify_keyboard.sh`): text typed in a matching window arrives; a window switched to the other input language makes `type --expect` refuse, and its buffer stays empty; agent start through the Run dialog; Notepad scenario with every printable ASCII character plus accents, saved as UTF-8 and compared byte-for-byte.
- `en-US` was qualified on the French-UI guest with `en-US` (already installed) as the session's default input language, set for the test only with `SPI_SETDEFAULTINPUTLANG` without saving; the saved default (`HKCU\Keyboard Layout\Preload`) was checked unchanged and the session default restored. A probe beforehand showed the Run dialog receiving `qwaz;m[]@` exactly under `en-US`.
- Full regression `scenarios/qualify.sh` (A–I) on the release sources.

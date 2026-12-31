# RUNBOOK — win7ctl

## Files
| What | Where |
|---|---|
| Sources | this repository (`win7ctl`, `kbd.py`, `java/`, `guest/`, `scenarios/`, `samples/`, `tests/`) |
| Command | `~/.local/bin/win7ctl` → link to `./win7ctl` (`make install`) |
| Local configuration (not in the repository) | `~/.config/win7ctl/config.ini`, or `$WIN7CTL_CONFIG` |
| Host side of the share | `share_host` (default `~/.local/share/win7ctl/share`, mode 0700) ⇄ `\\vboxsvr\<share_name>` |
| Guest work directory | `guest_workdir` (default `C:\w7lab`); agent temp `%TEMP%\w7agent` |

## Configuration (`config.ini.example`)
| Key | Default | Meaning |
|---|---|---|
| `vm` | *(required)* | VirtualBox VM name |
| `share_name` | `w7lab` | transient shared folder name |
| `share_host` | `~/.local/share/win7ctl/share` | host directory of the share |
| `guest_workdir` | `C:\w7lab` | work directory in the guest (scenarios) |
| `start_type` | `gui` | `VBoxManage startvm --type` |
| `keyboard` | `fr-FR` | guest keyboard layout: `fr-FR` (AZERTY) or `en-US` (QWERTY). `type`/`key --expect` refuse if the foreground window uses another input language |
| `vbox_home`, `java`, `jxpcom_jar`, `hid_classes` | VirtualBox/Java locations | only if non-standard |

No secret is ever needed. `win7ctl config [KEY]` prints the effective values.

## Install / upgrade
```bash
make install
win7ctl share && win7ctl agent stop && win7ctl agent start    # upgrade: the share copy of w7agent.ps1 is refreshed on start
```

## Session
```bash
win7ctl status
win7ctl start             # only if the VM is powered off (the Windows logon is done by a human)
win7ctl share
win7ctl agent start       # ~7 s, prints recovery: lines
```
After a Windows reboot or a host suspend: `status` may show `stale` → screenshot, `win7ctl agent start --force`.

## Commands
| Command | Effect |
|---|---|
| `status`, `config [KEY]` | state / effective configuration |
| `start [--headless]`, `share [--remove]` | VM, transient share (verified) |
| `screenshot [F] [--crop x,y,w,h] [--scale s]` | PNG of the screen |
| `click X Y [--double/--right/--middle] [--expect T]`, `move`, `drag X1 Y1 X2 Y2 [--expect T]`, `wheel X Y N` | absolute mouse (screenshot pixels); wheel: N>0 down, N<0 up, 3 lines per notch |
| `type TEXT [--expect T]`, `type --stdin`, `key ctrl+s … [--expect T]`, `leds` | keyboard per `keyboard` layout; `--expect` refuses if the foreground title does not contain T or (type/key) its input language differs |
| `exec CMD` / `exec --ps SCRIPT` / `--file F` | `--timeout` (60), `--queue-wait` (30), `--cwd`, `--detach` |
| `result ID [--wait S]` | fetch a detached or recovered result |
| `launch EXE ARG…` | visible window, `pid=` |
| `windows`, `activate PID|title` | windows (`*` = foreground) / bring to front |
| `processes [IMAGE.exe]`, `kill PID [--force] [--tree]` | numeric PID only; refuses 0, 4 and the agent |
| `mkdir`, `upload SRC DEST`, `download SRC DEST` | spaces, accents, apostrophes |
| `agent start [--force] / stop [--purge] / status` | agent management |

## Troubleshooting
| Symptom | Action |
|---|---|
| `no VM configured` | set `vm` in the config file |
| `share=NOT OK (…)` | the message says what (path, mode, kind, read-only); fix the configuration or run `win7ctl share` |
| `VM … is paused` | host suspended or VM paused: wait for resume / ask the human |
| `agent stopped` | `win7ctl agent start` |
| `heartbeat is stale` | screenshot; locked session? reboot? then `agent start --force` |
| `new instance refused` | a live agent holds the mutex but no longer beats (usually share lost): `win7ctl share`; it exits by itself after ≈ 50 s without share |
| `agent exited on error` | message from `agent.error`; fix the cause, start again |
| rc=125 | not started in time (agent busy): never executed; re-submit (larger `--queue-wait`) |
| rc=126 / `agent … while job … was pending` | `agent start --force`, read the `recovery:` lines, `win7ctl result <id>`; check the real effects before re-running anything by hand |
| `foreground window is …: nothing sent` | `win7ctl activate <title>` and retry |
| wrong characters typed | `win7ctl leds` (CapsLock); `keyboard` must match the guest window's input language (`--expect` checks it) |
| `input language of '…' is …` | the window uses another layout than `keyboard`: fix the config, or switch that window's language in the guest |
| `?` in cmd output | use `exec --ps` |
| `VBoxHid.class missing` | `make` |

## Rollback
Order matters: the agent cleans the guest, so it must still run at step 2.
```bash
win7ctl windows                                       # 1. close the windows you launched (win7ctl kill PID)
win7ctl exec --ps "Remove-Item -Recurse -Force -ErrorAction SilentlyContinue -LiteralPath 'C:\w7lab'"   # 2.
win7ctl agent stop --purge                            # 3. the agent deletes %TEMP%\w7agent after its last job
win7ctl share --remove                                # 4. transient share (verified as ours)
rm -rf "$(win7ctl config share_host)" /tmp/win7ctl-$(id -u) ~/.local/bin/win7ctl   # 5. host
```
Automated: `scenarios/rollback.sh [--purge-config]`. Proof: after reinstalling, the heartbeat shows `work_preexisted=False`.
win7ctl changes nothing else in the guest (no registry, network, firewall, service, scheduled task, autostart). The only trace outside its directories is the Run-dialog history entry of the agent start command.

# win7ctl

**Let AI coding agents control an existing Windows VirtualBox VM from Linux**: run commands, transfer files and work with the real desktop (screenshots, keyboard, mouse) — without SSH, VNC, RDP, Guest Control, a Windows password or any extra network port.

win7ctl is a small command-line tool, not a framework. An agent such as Claude Code or Codex calls it from the Linux host like any other CLI: every command prints plain text and returns a meaningful exit code. It was built so that agents can work on legacy Windows tooling (Oracle Forms, Java 8 / JavaFX desktop applications, Windows executables) that only lives inside an old VM.

```bash
win7ctl exec 'ver'                                    # cmd.exe / PowerShell in the logged-on session
win7ctl launch notepad.exe                            # -> pid=1234, a real visible window
win7ctl screenshot /tmp/screen.png                    # the agent reads the image
win7ctl type 'Hello from an agent' --expect Notepad   # typed only if that window is in front
```

## How it works
```
 Linux host                                        Windows guest (logged-on user's session)
  win7ctl ─┬─ VBoxManage controlvm ──────────────► screenshots, keyboard scancodes
           ├─ VBoxHid (Java, VirtualBox API) ─────► absolute mouse, keyboard LEDs
           └─ transient shared folder ◄──────────► w7agent.ps1 (PowerShell 2.0)
              (verified before every use)           polls agent\in, publishes to agent\out
```
- The **session agent** is started once per Windows logon by typing a command into the Run dialog (Win+R; the dialog is detected on a screenshot before anything is typed). It runs inside the session that is already open, so the GUI applications it launches are visible, and no credential is needed.
- Jobs are files on the shared folder: claimed atomically, executed at most once, never after their start deadline, journaled until their result is published, and recovered **without re-execution** if the agent dies. See [AGENT-PROTOCOL.md](AGENT-PROTOCOL.md).
- Keyboard input is sent as PS/2 scancodes for the guest's layout (`fr-FR` AZERTY or `en-US` QWERTY); characters outside the layout are typed with Alt+numpad codes (cp1252).

## Quick start: from clone to Notepad
The VM must be running, with a user logged on and the desktop unlocked (see Requirements).
```bash
git clone https://github.com/wkharrat/win7ctl.git && cd win7ctl
make install                                   # builds build/VBoxHid.class, links ~/.local/bin/win7ctl
mkdir -p ~/.config/win7ctl && cp config.ini.example ~/.config/win7ctl/config.ini
$EDITOR ~/.config/win7ctl/config.ini           # vm = <name from `VBoxManage list vms`>, keyboard = en-US or fr-FR
win7ctl status                                 # expect state=running and logged_in=<user>
win7ctl share                                  # adds the transient shared folder
win7ctl agent start                            # types the agent command into Win+R, waits for its heartbeat

pid=$(win7ctl launch notepad.exe | sed -n 's/^pid=//p'); sleep 2
win7ctl activate "$pid"
win7ctl type 'Hello from win7ctl' --expect Notepad      # French Windows UI: --expect Bloc-notes
win7ctl screenshot /tmp/notepad.png                       # look at it
win7ctl kill "$pid" --force
```
The complete, self-verifying version of this example (Save As UTF-8, download, byte-exact comparison) is [`scenarios/replay_notepad.sh`](scenarios/replay_notepad.sh). Its window titles default to the French UI: set `W7_NOTEPAD_APP=Notepad W7_NOTEPAD_UNTITLED=Untitled` for an English UI, and check its Save As click coordinates on your own screen (see the script header).

## For AI agents
Give your agent [AGENTS.md](AGENTS.md) (Claude Code reads it through [CLAUDE.md](CLAUDE.md)): start-up checks, the command table, the rules (`--expect` before typing, kill by PID only, a PASS needs a screenshot *and* a verified effect) and the meaning of every exit code. Keep machine-specific facts (VM name, installed software, local restrictions) in a local file outside the repository.

Exit codes: Windows rc · `1` unhandled PowerShell error · `2` win7ctl error · `124` timeout · `125` never executed (expired or cancelled) · `126` the agent died during the job (not re-run; its child may still be running; effects not undone).

## Requirements
| Side | Needed |
|---|---|
| Host | Linux, VirtualBox 7.0 with its Java XPCOM bindings (`/usr/lib/virtualbox/sdk/bindings/xpcom/java/vboxjxpcom.jar`), a JDK to build the helper (`javac --release 8`), Python ≥ 3.9 with Pillow, GNU make |
| Guest | Windows 7 with Guest Additions (shared folders), PowerShell 2.0+, an interactive logged-on session, keyboard layout `fr-FR` or `en-US` installed and active in the windows you type into |

### Versions actually qualified
Everything below was run on a real VM; nothing else is claimed.

| Component | Version |
|---|---|
| Host | Ubuntu 24.04.5 LTS, VirtualBox 7.0.16 (Ubuntu package), OpenJDK 21, Python 3.12.3, Pillow 10.2.0 |
| Guest | Windows 7 SP1 x64, **French UI**, Guest Additions 5.1.34, PowerShell 2.0, .NET 4.7.2, JDK 8u202 (JavaFX scenario), screen 1366×671 |
| Keyboard `fr-FR` | qualified: agent start, every printable ASCII character and accents in Notepad, refusal on a layout mismatch |
| Keyboard `en-US` | same checks, qualified **on the same French-UI guest** with `en-US` as the session's input language. Not tested on an English-UI Windows. |

Not tested: other VirtualBox or Guest Additions versions, Windows 8/10/11, other keyboard layouts, multiple monitors, high DPI.

## Security — read before use
- **The agent is not a sandbox.** It runs with the full rights of the logged-on Windows user; if that user is an administrator with UAC off, every job runs as administrator. Send only commands you would type yourself.
- Whoever can write to the host side of the shared folder can make the agent run commands. win7ctl refuses to use the share unless its host directory is owned by you, mode `0700`, not a symlink, and the only, writable, *transient* mapping with that name.
- Keyboard and mouse input go to whatever window is in front, including the user's own applications. `--expect TITLE` sends nothing unless the foreground window matches and, for `type`/`key`, unless its input language is the configured layout. Use it on every input that changes something.
- win7ctl opens no port and stores no credential. It changes nothing in the guest outside its work directory and `%TEMP%\w7agent` (no registry, service, scheduled task, firewall or network change); the only other trace is the Run-dialog history entry. Rollback: [RUNBOOK.md](RUNBOOK.md).

## Qualification and destructive tests
`scenarios/qualify.sh OUTDIR` and `scenarios/qualify_keyboard.sh fr-FR|en-US OUTDIR` qualify a change on the real VM. They **kill the agent on purpose**, inject faults, take the foreground and, for the keyboard test, may switch the session's default input language while they run (never saved, restored at the end). **Run them only on a VM reserved for testing**, with no user and no other agent working on it. `python3 tests/test_kbd.py` runs offline.

## Limits
One VM per configuration file; two keyboard layouts; jobs run one at a time (a long job delays the others; past `--queue-wait` they are cancelled with rc 125); dialogs that `windows` does not list are driven by coordinates read on screenshots; the Windows logon after a reboot is manual; a locked screen or screen saver blocks GUI work. Guest Control, VNC, SSH, RDP and an MCP server are out of scope by design.

## Repository layout
| Path | Content |
|---|---|
| `win7ctl` | CLI (Python, stdlib + Pillow) |
| `kbd.py` | keyboard layouts → PS/2 scancodes (`fr-FR`, `en-US`), Alt-code fallback |
| `java/VBoxHid.java` | mouse and LEDs through the VirtualBox Java API |
| `guest/w7agent.ps1` | session agent (PowerShell 2.0) |
| `scenarios/` | `qualify.sh`, `qualify_keyboard.sh`, `replay_notepad.sh`, `replay_javafx.sh`, `rollback.sh` |
| `tests/` | offline keyboard-table tests (`fr-FR` checked against the 0.1.0 mapping) |
| `docs/QUALIFICATION-HISTORY.md` | what was qualified, release by release |
| [RUNBOOK.md](RUNBOOK.md), [AGENT-PROTOCOL.md](AGENT-PROTOCOL.md), [CHANGELOG.md](CHANGELOG.md) | operations, host↔agent contract, changes |

## License
MIT — see [LICENSE](LICENSE).

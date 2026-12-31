# Changelog

## 0.2.0 (2026-12-31)
- Keyboard layout selectable with `keyboard = fr-FR | en-US` (default `fr-FR`, the 0.1.0 behaviour). New `kbd.py` replaces `kbd_azerty.py`; the `fr-FR` table is checked against the 0.1.0 mapping (`tests/test_kbd.py`).
- `type` and `key` with `--expect` now also refuse when the foreground window's input language is not the configured layout (nothing is sent), and this check now comes before anything else is sent, NumLock included.
- `scenarios/qualify_keyboard.sh` (per-layout qualification); Notepad scenario types every printable ASCII character and accepts other UI titles (`W7_NOTEPAD_APP`, `W7_NOTEPAD_UNTITLED`).
- Documentation for public use: English README (agents, quick start, qualified versions, security, limits), `AGENTS.md` (vendor-neutral agent guide, imported by `CLAUDE.md`), MIT licence.

## 0.1.0
First qualified release: VirtualBox screen/keyboard/mouse, verified transient shared folder, PowerShell 2.0 session agent with claim journal and crash recovery without re-execution.

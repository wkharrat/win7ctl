#!/usr/bin/env bash
# Notepad scenario: launch, click, type accented text, Save As UTF-8 (apostrophe in the name), verify on the host, close.
# The Save As coordinates (encoding combo, file name) were measured on a 1366x671 screen: check n3_saveas.png elsewhere.
# Usage: replay_notepad.sh OUTDIR   -> screenshots + verify.txt in OUTDIR ; rc!=0 on any failure
set -euo pipefail
OUT=${1:?outdir}; mkdir -p "$OUT"
DIR="$(win7ctl config guest_workdir)\\replay"; NAME="scénario l'été.txt"
ASCII=$(python3 -c 'print("".join(map(chr, range(0x20, 0x7F))), end="")')   # every printable ASCII character
TEXT="win7ctl Notepad scenario (keyboard=$(win7ctl config keyboard))"$'\n'"ASCII: $ASCII"$'\nAccents: é è à ç ù ê ÀÉ € ~ ` ^ @ # { [ | \\ ] } < > ? ; . / ! § % $ * µ £ Œ œ ÿ ° ²\nfin.'
# window titles of the French Windows UI used for the qualification; override for another UI language
APP=${W7_NOTEPAD_APP:-Bloc-notes}; UNTITLED=${W7_NOTEPAD_UNTITLED:-Sans titre}
step(){ echo "== $*"; }
step "1 desktop"; win7ctl screenshot "$OUT/n1_desktop.png" >/dev/null
win7ctl mkdir "$DIR" >/dev/null
win7ctl exec --ps "Remove-Item -Force -ErrorAction SilentlyContinue -LiteralPath '$DIR\\${NAME//\'/\'\'}'; 'clean'" >/dev/null
step "2 launch notepad"; PID=$(win7ctl launch notepad.exe | sed -n 's/^pid=//p'); sleep 2
win7ctl activate "$PID" >/dev/null; win7ctl windows | grep "^\*$PID" 
GEO=$(win7ctl windows | awk -F'\t' -v p="*$PID" '$1==p{print $3}'); IFS=, read X Y W H <<<"$GEO"
step "3 click text area"; win7ctl click $((X+W/2)) $((Y+H/2)) --expect "$APP"
step "4 type"; win7ctl type "$TEXT" --expect "$UNTITLED"
win7ctl screenshot "$OUT/n2_typed.png" --crop "$X,$Y,$W,120" >/dev/null
step "5 save as"; win7ctl key ctrl+s --expect "$UNTITLED"; sleep 1.5
win7ctl screenshot "$OUT/n3_saveas.png" >/dev/null
win7ctl click 620 558; win7ctl key end enter          # Encodage -> UTF-8
win7ctl click 675 453; win7ctl key ctrl+a; win7ctl type "$DIR\\$NAME"
win7ctl screenshot "$OUT/n4_saveas_filled.png" >/dev/null
win7ctl key enter; sleep 1.5
win7ctl windows | grep "^\*$PID"
step "6 verify on Ubuntu"; T=$(mktemp -d); win7ctl download "$DIR\\$NAME" "$T/" >/dev/null
python3 - "$T/$NAME" "$TEXT" <<'PY' | tee "$OUT/verify.txt"
import sys
b = open(sys.argv[1], 'rb').read(); got = b.decode('utf-8-sig').replace('\r\n', '\n')
print('file', sys.argv[1].rsplit('/', 1)[-1], 'bytes', len(b), 'utf8-bom', b[:3] == b'\xef\xbb\xbf')
print('MATCH' if got == sys.argv[2] else 'DIFF ' + repr(got)); sys.exit(0 if got == sys.argv[2] else 1)
PY
step "7 close"; win7ctl key alt+f4 --expect "$NAME"; sleep 1
win7ctl processes notepad.exe | grep -q "\"$PID\"" && { echo "notepad $PID still running"; exit 1; } || echo "notepad $PID closed"
win7ctl screenshot "$OUT/n5_closed.png" >/dev/null

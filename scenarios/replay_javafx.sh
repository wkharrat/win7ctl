#!/usr/bin/env bash
# JavaFX scenario (needs a JDK 8 with JavaFX in the guest; override with W7_JDK='C:\...\bin'): upload, compile with the guest JDK 8, launch with javaw,
# activate, click field, type, click button, verify the label visually and the file on Ubuntu, close.
set -euo pipefail
OUT=${1:?outdir}; mkdir -p "$OUT"; HERE=$(dirname "$(readlink -f "$0")")
JDK=${W7_JDK:-'C:\Program Files\Java\jdk1.8.0_202\bin'}; DIR="$(win7ctl config guest_workdir)\\fx d'essai"; RES="$DIR\\résultat l'fx.txt"
TEXT="Replay JavaFX é€ Œ l'apostrophe"
echo "== upload + compile"; win7ctl mkdir "$DIR" >/dev/null; win7ctl upload "$HERE/../samples/LabFx.java" "$DIR" >/dev/null
win7ctl exec --ps "Remove-Item -Force -ErrorAction SilentlyContinue -LiteralPath '${RES//\'/\'\'}'; Set-Location -LiteralPath '${DIR//\'/\'\'}'; & '$JDK\\javac.exe' -encoding UTF-8 LabFx.java; if (\$LASTEXITCODE) { exit \$LASTEXITCODE }; 'compiled'"
echo "== launch"; PID=$(win7ctl launch --cwd "$DIR" "$JDK\\javaw.exe" -cp . LabFx "$RES" | sed -n 's/^pid=//p'); sleep 4
win7ctl activate "$PID"; GEO=$(win7ctl windows | awk -F'\t' -v p="*$PID" '$1==p{print $3}'); echo "geometry $GEO"; IFS=, read X Y W H <<<"$GEO"
win7ctl screenshot "$OUT/f1_open.png" --crop "$X,$Y,$W,$H" >/dev/null
echo "== interact (offsets measured in LAB-001: field +217,+103, button +77,+150)"
win7ctl click $((X+217)) $((Y+103)) --expect LabFx; win7ctl type "$TEXT" --expect LabFx; win7ctl click $((X+77)) $((Y+150)) --expect LabFx; sleep 1
win7ctl screenshot "$OUT/f2_done.png" --crop "$X,$Y,$W,$H" >/dev/null
echo "== verify file"; T=$(mktemp -d); win7ctl download "$RES" "$T/" >/dev/null
GOT=$(cat "$T/résultat l'fx.txt"); [ "$GOT" = "$TEXT" ] && echo "MATCH: $GOT" | tee "$OUT/verify.txt" || { echo "DIFF: '$GOT'"; exit 1; }
echo "== close (WM_CLOSE)"; win7ctl kill "$PID"; sleep 2
win7ctl processes javaw.exe | grep -q "\"$PID\"" && { echo "still running"; exit 1; } || echo "javaw $PID closed"

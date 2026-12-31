#!/usr/bin/env bash
# win7ctl qualification suite, run against the real VM (agent running, desktop unlocked).
# Usage: scenarios/qualify.sh OUTDIR [--no-gui]
# Prints one PASS/FAIL line per check; exit code = number of FAIL.
# Run it ALONE on the VM: it kills the agent for real several times (and restarts it); jobs
# submitted meanwhile by other users get rc=125/126. It also uses the test-only
# fault file agent.fault. It only touches <guest_workdir>\qualify and the lab share.
set -uo pipefail
OUT=${1:?outdir}; mkdir -p "$OUT"; HERE=$(dirname "$(readlink -f "$0")")
WD="$(win7ctl config guest_workdir)\\qualify"; A="$(win7ctl config share_host)/agent"
T=$(mktemp -d); FAILS=0
pass(){ echo "PASS  $*"; }
fail(){ echo "FAIL  $*"; FAILS=$((FAILS+1)); }
check(){ local name=$1; shift; if "$@"; then pass "$name"; else fail "$name"; fi; }
agent_pid(){ tr -d '\r' < "$A/agent.alive" | sed -n 's/^pid=//p'; }
count(){ win7ctl exec "find /c \"$2\" \"$WD\\$1\"" | tr -d '\r' | awk -F': ' '/----------/{print $2}'; }
wait_dead(){ for _ in $(seq 40); do win7ctl agent status 2>/dev/null | grep -q '^running' || return 0; sleep 1; done; return 1; }

echo "== win7ctl qualification $(date -Is)"
win7ctl status | sed 's/^/   /'
win7ctl status | grep -q '^agent=running' || { echo "agent not running: win7ctl agent start"; exit 99; }
win7ctl exec --ps "Remove-Item -Recurse -Force -ErrorAction SilentlyContinue -LiteralPath '$WD'; New-Item -ItemType Directory -Path '$WD' | Out-Null; 'ok'" >/dev/null

echo "-- A. exec contract"
win7ctl exec 'echo out & echo err 1>&2 & exit /b 7' >"$T/o" 2>"$T/e"; rc=$?
check "A1 cmd stdout/stderr/rc=7" test $rc = 7 -a "$(tr -d '\r ' <"$T/o")" = out -a "$(tr -d '\r ' <"$T/e")" = err
win7ctl exec --ps 'throw "boom"' >/dev/null 2>"$T/e"; rc=$?
check "A2 PowerShell unhandled throw -> rc=1" test $rc = 1
win7ctl exec --timeout 3 'ping -n 20 127.0.0.1 >nul' >/dev/null 2>&1; rc=$?
check "A3 timeout -> rc=124" test $rc = 124
r=$(win7ctl exec --ps "'é€Œ l''apostrophe'"); check "A4 UTF-8 PowerShell output" test "$(echo "$r" | tr -d '\r')" = "é€Œ l'apostrophe"

echo "-- B. paths with spaces, accents, apostrophes"
D="$WD\\l'été d'Ali\\sous dossier"; printf "contenu l'a é\r\n" > "$T/f l'a é.txt"; head -c 300000 /dev/urandom > "$T/b'in.bin"; mkdir -p "$T/down"
win7ctl mkdir "$D" >/dev/null && win7ctl upload "$T/f l'a é.txt" "$D" >/dev/null && win7ctl upload "$T/b'in.bin" "$D" >/dev/null \
  && win7ctl download "$D\\f l'a é.txt" "$T/down/" >/dev/null && win7ctl download "$D\\b'in.bin" "$T/down/" >/dev/null
check "B1 upload/download, SHA-256 identical" cmp -s "$T/b'in.bin" "$T/down/b'in.bin"
check "B2 text file identical" cmp -s "$T/f l'a é.txt" "$T/down/f l'a é.txt"
win7ctl mkdir "$WD\\x'; Write-Output 'INJECTED" >/dev/null
r=$(win7ctl exec --ps "Test-Path -LiteralPath '${WD//\'/\'\'}\\x''; Write-Output ''INJECTED'" | tr -d '\r')
check "B3 quote injection is inert (literal directory created)" test "$r" = True

echo "-- C. kill contract"
win7ctl kill notepad.exe >/dev/null 2>&1; rc=$?; check "C1 kill by name refused (rc=2)" test $rc = 2
win7ctl kill "$(agent_pid)" >/dev/null 2>&1; rc=$?; check "C2 kill of the agent PID refused (rc=2)" test $rc = 2

echo "-- D. no late execution"
J=$(win7ctl exec --detach --timeout 60 'ping -n 16 127.0.0.1 >nul')
sleep 2; win7ctl exec --queue-wait 4 "echo LATE > \"$WD\\late.txt\"" >/dev/null 2>&1; rc=$?
check "D1 job queued behind a busy agent cancelled (rc=125)" test $rc = 125
win7ctl result "$J" --wait 40 >/dev/null 2>&1
r=$(win7ctl exec "if exist \"$WD\\late.txt\" (echo present) else (echo absent)" | tr -d '\r ')
check "D2 cancelled job never executed" test "$r" = absent

echo "-- E. single agent"
r=$(win7ctl agent start); check "E1 start while running is a no-op" grep -q 'already running' <<<"$r"
J=$(win7ctl exec --detach --timeout 60 'ping -n 13 127.0.0.1 >nul'); sleep 8
age=$(python3 -c "import os,time;print(int(time.time()-os.stat('$A/agent.alive').st_mtime))")
check "E2 heartbeat fresh during a long job (age ${age}s)" test "$age" -le 3
win7ctl result "$J" --wait 30 >/dev/null 2>&1
n=$(win7ctl exec --ps "@(Get-WmiObject Win32_Process -Filter \"Name='powershell.exe'\" | Where-Object { \$_.CommandLine -like '*w7agent.ps1*' }).Count" | tr -d '\r')
check "E3 exactly one agent process ($n)" test "$n" = 1

echo "-- F. real interruption of the agent during a command"
cat > "$T/synthetic.cmd" <<EOF
echo start >> "$WD\\runs_F.log"
for /L %%i in (1,1,15) do (
  echo tick %%i
  ping -n 2 127.0.0.1 >nul
)
echo end >> "$WD\\runs_F.log"
EOF
AP=$(agent_pid)
win7ctl launch powershell.exe -NoProfile -WindowStyle Hidden -Command "Start-Sleep 5; Stop-Process -Id $AP -Force" >/dev/null
win7ctl exec --timeout 60 --file "$T/synthetic.cmd" >"$T/o" 2>"$T/e"; rc=$?
J=$(grep -o '[0-9]\{14\}-[0-9a-f]\{8\}' "$T/e" | head -1)
check "F1 host detects the agent death (rc=126)" test $rc = 126
check "F2 claim journal kept (.taken + .child)" test -f "$A/in/$J.taken" -a -f "$A/in/$J.child"
r=$(win7ctl agent start --force); echo "$r" | sed 's/^/      /'
check "F3 restart reports the interrupted job" grep -q "$J interrupted rc=126" <<<"$r"
win7ctl result "$J" --wait 5 >"$T/o" 2>"$T/e"; rc=$?
check "F4 recovered result rc=126 with explanation" test $rc = 126 -a "$(grep -c 'NOT re-executed' "$T/e")" = 1
check "F5 no journal marker left for the job" test -z "$(ls "$A/in" | grep -F "$J")"   # other sessions may have queued jobs
sleep 14; check "F6 not re-executed (one start)" test "$(count runs_F.log start)" = 1
check "F7 orphan child ran to its end (effects not undone)" test "$(count runs_F.log end)" = 1

echo "-- G. abrupt agent exit around the result publication"
for CASE in exit_after_publish exit_before_rc consumed; do
  F=$CASE; [ $CASE = consumed ] && F=exit_after_publish
  printf '%s' "$F" > "$A/agent.fault"
  J=$(win7ctl exec --detach "echo run >> \"$WD\\runs_$CASE.log\" & echo result-$CASE")
  wait_dead; sleep 1
  before=$(cat "$A/out/$J".{stdout,stderr,rc} 2>/dev/null | sha256sum)
  [ $CASE = consumed ] && win7ctl result "$J" >/dev/null
  r=$(win7ctl agent start --force)
  case $CASE in
    exit_after_publish) check "G1 published result preserved unchanged" test "$(cat "$A/out/$J".{stdout,stderr,rc} | sha256sum)" = "$before" -a -n "$(grep "$J preserved" <<<"$r")";;
    exit_before_rc)     check "G2 interrupted publication completed" grep -q "$J publication completed" <<<"$r";;
    consumed)           check "G3 consumed result not republished" grep -q "$J already consumed" <<<"$r";;
  esac
  if [ $CASE != consumed ]; then
    r=$(win7ctl result "$J" | tr -d '\r '); check "G-$CASE result content intact" test "$r" = "result-$CASE"
  fi
  check "G-$CASE not re-executed" test "$(count "runs_$CASE.log" run)" = 1
done
check "G4 fault file consumed" test ! -e "$A/agent.fault"

echo "-- H. shared folder verification"
printf "[win7ctl]\nvm = %s\nshare_name = %s\nshare_host = %s\n" "$(win7ctl config vm)" "$(win7ctl config share_name)" "$T" > "$T/bad.ini"
chmod 700 "$T"; r=$(WIN7CTL_CONFIG="$T/bad.ini" win7ctl status | grep share=)
check "H1 mapping to another host path refused" grep -q 'NOT OK' <<<"$r"

if [ "${2:-}" != --no-gui ]; then
  echo "-- I. GUI scenarios"
  "$HERE/replay_notepad.sh" "$OUT/notepad" >"$OUT/notepad.log" 2>&1; check "I1 Notepad scenario" test $? = 0
  "$HERE/replay_javafx.sh" "$OUT/javafx" >"$OUT/javafx.log" 2>&1; check "I2 JavaFX scenario" test $? = 0
fi

win7ctl exec --ps "Remove-Item -Recurse -Force -ErrorAction SilentlyContinue -LiteralPath '$WD'; 'cleaned'" >/dev/null
rm -rf "$T"
echo "== $FAILS failure(s)"; exit $FAILS

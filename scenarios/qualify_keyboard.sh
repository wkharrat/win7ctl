#!/usr/bin/env bash
# Keyboard-layout qualification on the real VM: scenarios/qualify_keyboard.sh fr-FR|en-US OUTDIR
# Checks, for the given layout: offline tables, refusal on a layout mismatch, agent start through
# the Run dialog, and the Notepad scenario (every printable ASCII character + accents, byte-exact).
#
# Needs exclusive use of the VM (it restarts the agent). The guest must have the layout installed.
# If the guest session's default input language is not LAYOUT, the script switches it for the
# duration of the test with SystemParametersInfo(SPI_SETDEFAULTINPUTLANG) WITHOUT saving it
# (no registry change, gone at logoff), and restores the original value on exit.
set -uo pipefail
LAYOUT=${1:?fr-FR|en-US}; OUT=${2:?outdir}; mkdir -p "$OUT"; HERE=$(dirname "$(readlink -f "$0")")
T=$(mktemp -d); FAILS=0
pass(){ echo "PASS  $*"; }; fail(){ echo "FAIL  $*"; FAILS=$((FAILS+1)); }
check(){ local n=$1; shift; if "$@"; then pass "$n"; else fail "$n"; fi; }
case $LAYOUT in fr-FR) HKL=040c040c; OTHER=04090409;; en-US) HKL=04090409; OTHER=040c040c;; *) echo "unknown layout"; exit 99;; esac
# private configuration = the current one with keyboard = LAYOUT
grep -v '^ *keyboard *=' "$(win7ctl config config_file)" > "$T/config.ini"; echo "keyboard = $LAYOUT" >> "$T/config.ini"
export WIN7CTL_CONFIG=$T/config.ini
SPI='if (-not ("W7K.S" -as [type])) { Add-Type -Namespace W7K -Name S -MemberDefinition "[DllImport(""user32.dll"")] public static extern bool SystemParametersInfo(uint a, uint b, ref System.IntPtr c, uint d);" }'
deflang(){ win7ctl exec --ps "$SPI; \$h=[IntPtr]::Zero; [void][W7K.S]::SystemParametersInfo(0x59,0,[ref]\$h,0); '{0:x8}' -f (\$h.ToInt64() -band 0xFFFFFFFF)" | tr -d '\r\n'; }
setdeflang(){ win7ctl exec --ps "$SPI; \$h=[IntPtr][Convert]::ToInt64('$1',16); [W7K.S]::SystemParametersInfo(0x5A,0,[ref]\$h,0)" | tr -d '\r\n'; }
U32='Add-Type -Namespace W7K -Name U -MemberDefinition "[DllImport(""user32.dll"")] public static extern System.IntPtr FindWindowEx(System.IntPtr p, System.IntPtr a, string c, string w); [DllImport(""user32.dll"", CharSet=CharSet.Unicode)] public static extern System.IntPtr SendMessage(System.IntPtr h, uint m, System.IntPtr w, System.Text.StringBuilder l); [DllImport(""user32.dll"")] public static extern bool PostMessage(System.IntPtr h, uint m, System.IntPtr w, System.IntPtr l);"'
edittext(){ win7ctl exec --ps "$U32; \$w=(Get-Process -Id $1).MainWindowHandle; \$e=[W7K.U]::FindWindowEx(\$w,[IntPtr]0,'Edit',\$null); \$b=New-Object System.Text.StringBuilder 4096; [void][W7K.U]::SendMessage(\$e,0x0D,[IntPtr]4096,\$b); '[' + \$b.ToString() + ']'" | tr -d '\r\n'; }

echo "== keyboard qualification $LAYOUT $(date -Is)"
win7ctl status | sed 's/^/   /'; win7ctl config keyboard | sed 's/^/   configured keyboard = /'
ORIG=$(deflang); PRELOAD=$(win7ctl exec --ps '(Get-ItemProperty "HKCU:\Keyboard Layout\Preload")."1"' | tr -d '\r\n')
echo "   session default input language = $ORIG, saved default (Preload 1) = $PRELOAD"
[ -n "$PRELOAD" ] || { echo "cannot read the saved default input language"; exit 98; }
win7ctl exec --ps '$k="HKLM:\SYSTEM\CurrentControlSet\Control\Keyboard Layouts\0000'"${HKL:4}"'"; "layout 0000'"${HKL:4}"' installed: " + (Test-Path $k)' | sed 's/^/   /'
restore(){ if [ "$(deflang)" != "$ORIG" ]; then echo "   restore session default input language $ORIG: $(setdeflang "$ORIG")"; fi; }
trap restore EXIT
if [ "$ORIG" != "$HKL" ]; then
  echo "   simulate a $LAYOUT session: non-persistent default input language -> $HKL: $(setdeflang $HKL)"
fi

echo "-- K1 offline keyboard tables"
python3 "$HERE/../tests/test_kbd.py" | sed 's/^/   /'; check "K1 tests/test_kbd.py" test "${PIPESTATUS[0]}" = 0

echo "-- K2 refusal when the window's input language is not the configured layout"
PID=$(win7ctl launch notepad.exe | sed -n 's/^pid=//p'); sleep 2; win7ctl activate "$PID" >/dev/null
r=$(win7ctl type 'x' --expect "${W7_NOTEPAD_APP:-Bloc-notes}" 2>&1); rc=$?
for _ in 1 2 3 4 5 6; do b=$(edittext $PID); [ "$b" = '[x]' ] && break; sleep 0.5; done
check "K2a matching layout accepted, text arrived (rc=$rc, buffer $b)" test $rc = 0 -a "$b" = '[x]'
win7ctl key backspace --expect "${W7_NOTEPAD_APP:-Bloc-notes}" >/dev/null; sleep 0.5
win7ctl exec --ps "$U32; [W7K.U]::PostMessage((Get-Process -Id $PID).MainWindowHandle, 0x50, [IntPtr]0, [IntPtr][Convert]::ToInt64('$OTHER',16))" >/dev/null; sleep 1
r=$(win7ctl type 'zz' --expect "${W7_NOTEPAD_APP:-Bloc-notes}" 2>&1); rc=$?; echo "   $r"
check "K2b window switched to $OTHER: typing refused (rc=$rc)" test $rc = 2 -a -n "$(grep 'input language' <<<"$r")"
sleep 0.5; b=$(edittext $PID); check "K2c nothing was typed (buffer $b)" test "$b" = '[]'
# K2d: same refusal with NumLock OFF and text that needs Alt-codes: neither NumLock nor any key may be sent
NUM0=$(win7ctl leds | grep -o 'numlock=[a-z]*')
[ "$NUM0" = numlock=true ] && { win7ctl key numlock >/dev/null; sleep 0.3; }
before=$(win7ctl leds | grep -o 'numlock=[a-z]*')
r=$(win7ctl type 'é€ needs Alt-codes' --expect "${W7_NOTEPAD_APP:-Bloc-notes}" 2>&1); rc=$?; sleep 0.5
after=$(win7ctl leds | grep -o 'numlock=[a-z]*'); b=$(edittext $PID)
check "K2d NumLock off ($before): refused rc=$rc, NumLock untouched ($after), buffer $b" test $rc = 2 -a "$before" = numlock=false -a "$after" = numlock=false -a "$b" = '[]'
[ "$(win7ctl leds | grep -o 'numlock=[a-z]*')" != "$NUM0" ] && { win7ctl key numlock >/dev/null; sleep 0.3; }
echo "   NumLock restored: $(win7ctl leds | grep -o 'numlock=[a-z]*') (was $NUM0)"
win7ctl screenshot "$OUT/k2_after_refusal.png" >/dev/null
win7ctl kill "$PID" --force >/dev/null; sleep 1

echo "-- K3 agent start through the Run dialog with keyboard = $LAYOUT"
win7ctl agent stop >/dev/null; sleep 1
r=$(win7ctl agent start 2>&1); rc=$?; echo "$r" | sed 's/^/   /'
check "K3 agent started (rc=$rc)" grep -q '^running' <<<"$r"
win7ctl exec ver | tr -d '\r' | sed '/^$/d;s/^/   /'

echo "-- K4 Notepad scenario with keyboard = $LAYOUT"
"$HERE/replay_notepad.sh" "$OUT/notepad" > "$OUT/notepad.log" 2>&1; rc=$?
sed 's/^/   /' "$OUT/notepad/verify.txt" 2>/dev/null
check "K4 Notepad scenario, every printable ASCII + accents byte-exact (rc=$rc)" test $rc = 0

restore; trap - EXIT
check "K5 session default input language restored ($ORIG)" test "$(deflang)" = "$ORIG"
check "K6 saved default unchanged (Preload 1 = $PRELOAD)" test "$(win7ctl exec --ps '(Get-ItemProperty "HKCU:\Keyboard Layout\Preload")."1"' | tr -d '\r\n')" = "$PRELOAD"
rm -rf "$T"; echo "== $FAILS failure(s)"; exit $FAILS

#!/usr/bin/env bash
# Full rollback of the win7ctl footprint. Order matters: the agent cleans the guest, then stops.
# Keeps the sources and ~/.config/win7ctl unless --purge-config is given.
set -uo pipefail
VM=$(win7ctl config vm); SHARE=$(win7ctl config share_host); NAME=$(win7ctl config share_name); WD=$(win7ctl config guest_workdir)
echo "1. windows still open (close the ones you launched with win7ctl kill PID first):"; win7ctl windows | sed 's/^/   /'
echo "2. guest cleanup through the agent: $WD"
win7ctl exec --ps "Remove-Item -Recurse -Force -ErrorAction SilentlyContinue -LiteralPath '${WD//\'/\'\'}'; '$WD exists: ' + (Test-Path -LiteralPath '${WD//\'/\'\'}')"
echo "3. stop the agent (--purge: it deletes its own %TEMP%\\w7agent after the last job)"; win7ctl agent stop --purge
echo "4. remove the transient shared folder (verified to be ours first)"; win7ctl share --remove
echo "5. host side"; rm -rf "$SHARE" "/tmp/win7ctl-$(id -u)"; rm -f ~/.local/bin/win7ctl
[ "${1:-}" = --purge-config ] && rm -rf ~/.config/win7ctl
echo "6. checks"; VBoxManage showvminfo "$VM" | grep -c "Name: '$NAME'" | sed "s/^/   $NAME mappings: /"
VBoxManage showvminfo "$VM" | grep "Host path" | sed 's/^/   /'
ls -d "$SHARE" ~/.local/bin/win7ctl 2>&1 | sed 's/^/   /'
echo "   reinstall: make install && win7ctl share && win7ctl agent start  (heartbeat then shows work_preexisted=False)"

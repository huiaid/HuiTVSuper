#!/bin/bash
# Pull HuiVM content tree (read-only on HuiVM) into ~/VMSync/current. Ownership/xattrs kept via --fake-super.
set -uo pipefail
RS=/opt/homebrew/bin/rsync
KEY="$HOME/.ssh/huivm_sync_ed25519"; SRC=angus@192.168.1.78; CUR="$HOME/VMSync/current"
SSH="ssh -i $KEY -o BatchMode=yes -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes"
EXC="$HOME/VMSync/scripts/excludes-pull.txt"
LOG="${LOG:-$HOME/VMSync/logs/pull-$(date +%Y%m%d-%H%M).log}"
rc=0
for d in etc home root usr/local opt srv var/spool/cron; do
  dst="$CUR/${d//\//_}"; mkdir -p "$dst"
  echo "== $d $(date)" >>"$LOG"
  $RS -aHAXx --numeric-ids --fake-super --delete --delete-excluded --exclude-from="$EXC" \
      -e "$SSH" --rsync-path='sudo -n /usr/bin/rsync' "$SRC:/$d/" "$dst/" >>"$LOG" 2>&1
  r=$?; echo "rc=$r" >>"$LOG"
  # 24 = files vanished during transfer (live system) - acceptable
  if [[ $r -ne 0 && $r -ne 24 ]]; then rc=$r; fi
done
exit $rc

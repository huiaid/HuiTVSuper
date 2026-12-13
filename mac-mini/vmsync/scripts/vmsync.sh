#!/bin/bash
# vmsync.sh - weekly HuiVM -> HuiVM-Mac CONTENT sync (Sun 03:30 via launchd com.huicapital.vmsync)
#  1. PULL   HuiVM (192.168.1.78, read-only, sudo rsync --sender only) -> ~/VMSync/current   [pull.sh]
#  2. SNAP   APFS clone of current -> ~/VMSync/versions/YYYYMMDD-HHMM, keep newest 3
#  3. PUSH   current -> HuiVM-Mac (user vmsync, restricted sudo) then run huivm-postsync on the VM
#            (re-applies: disabled cron/timers, IT key, fstab mount block, creds perms)
#            If HuiVM-Mac is off: try `utmctl start`; if UTM can't be driven, leave PENDING and push
#            on the next run or `vmsync.sh --push-only` (apply-on-next-boot fallback).
#            If this script started the VM, it now leaves it running and writes an ALERT (30 Nov 2026).
#  Never pushed: shadow/gshadow/sudoers*/passwd/group, ssh host keys, netplan, hostname, hosts,
#  machine-id, fstab, mount creds, /home/angus/.ssh/authorized_keys, cron spool, systemd units.
#  Never pulled: any network/mounted drive (rsync -x + excludes-pull.txt).
#  Failures -> ~/VMSync/logs/ALERT-<ts>.txt (routed to CEO by the monitoring routine).
set -uo pipefail
B="$HOME/VMSync"; RS=/opt/homebrew/bin/rsync; TS=$(date +%Y%m%d-%H%M)
LOG="$B/logs/vmsync-$TS.log"; LOCK="$B/.vmsync.lock"; PENDING="$B/PUSH-PENDING"
VM=huivm-mac; VMKEY="$HOME/.ssh/huivm_sync_ed25519"; UTMCTL=/Applications/UTM.app/Contents/MacOS/utmctl
VSSH="ssh -i $VMKEY -o BatchMode=yes -o IdentitiesOnly=yes -o ConnectTimeout=10 -l vmsync"
exec >>"$LOG" 2>&1
alert(){ f="$B/logs/ALERT-$TS.txt"; { echo "vmsync FAILED at $(date): $*"; echo "log: $LOG"; tail -30 "$LOG"; } >"$f"; echo "ALERT: $*"; }
mkdir "$LOCK" 2>/dev/null || { alert "another vmsync run holds $LOCK"; exit 1; }
trap 'rmdir "$LOCK"' EXIT
VMIP(){ awk '/^Host huivm-mac/{f=1} f&&/HostName/{print $2; exit}' "$HOME/.ssh/config"; }

push(){
  local ip; ip=$(VMIP); local started=0
  if ! $VSSH "$ip" true 2>/dev/null; then
    alert "HuiVM-Mac was unreachable before the copy (off or frozen); starting it via UTM"
    "$UTMCTL" start HuiVM-Mac 2>&1 && started=1
    for i in $(seq 1 36); do $VSSH "$ip" true 2>/dev/null && break; sleep 5; done
    $VSSH "$ip" true 2>/dev/null || { touch "$PENDING"; echo "HuiVM-Mac not reachable; push left PENDING"; return 2; }
  fi
  local rc=0
  for d in home root usr_local opt srv etc var_spool_cron; do
    $RS -aHAX --numeric-ids --fake-super --delete --filter='-x com.apple.*' --exclude-from="$B/scripts/excludes-push.txt" \
      -e "$VSSH" --rsync-path='sudo -n /usr/bin/rsync' \
      "$B/current/$d/" "$ip:/var/lib/huivm-sync/stage/$d/" || rc=$?
  done
  # --fake-super here applies to the local (Mac) side: it reads owner/mode/ACL/xattr saved at pull time
  $VSSH "$ip" sudo -n /usr/local/sbin/huivm-postsync || rc=$?
  [[ $rc -eq 0 ]] && rm -f "$PENDING"
  # 30 Nov 2026 (Angus OK): HuiVM-Mac is always-on; leave it running even if this script started it.
  if [[ $started -eq 1 ]]; then echo "HuiVM-Mac was started by this run; leaving it running"; fi
  return $rc
}

if [[ "${1:-}" != "--push-only" ]]; then
  LOG="$LOG" "$B/scripts/pull.sh" || { alert "pull from HuiVM failed"; exit 1; }
  mkdir -p "$B/versions"; cp -cR "$B/current" "$B/versions/$TS" || alert "APFS clone snapshot failed"
  ls -1d "$B"/versions/*/ | sort -r | tail -n +4 | while read -r old; do rm -rf "$old"; done
fi
push; r=$?
[[ $r -eq 1 ]] && alert "push to HuiVM-Mac failed"
[[ $r -eq 2 ]] && alert "HuiVM-Mac could not be started (UTM automation not allowed?) - push PENDING"
echo "done rc=$r $(date)"

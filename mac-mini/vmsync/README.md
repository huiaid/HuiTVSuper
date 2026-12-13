# VMSync – HuiNAS VM -> Mac mini (UTM) weekly replica

Status: PREP ONLY. Job not scheduled. Share/user/Keychain item not created yet.

Flow (weekly, Sun 03:30 local once enabled):
1. Weekly export of the NAS VM (VMM) lands on NAS share `VMExport` (HuiNAS 192.168.1.88).
2. Mac mini mounts it READ-ONLY via SMB as user `macsync`
   (password in login Keychain, service `HuiNAS-macsync` – not created yet).
3. `rsync --inplace` the exported disk into `staging/` (only changed blocks move).
4. `qemu-img check` + `qemu-img convert` to qcow2 in `staging/`.
5. ONLY if the UTM VM is stopped: APFS-clone `current/` into `versions/<timestamp>/`
   (keep 3 total, prune older), then swap the new disk into `current/`.
   If the UTM VM is running, the run stops and leaves staging for next time.
6. Log to `logs/vmsync-YYYYMMDD-HHMM.log`.
7. On failure: write `logs/ALERT-YYYYMMDD-HHMM.txt`. IT reads these and alerts CEO.
   The script never sends messages.

Rules: the Mac copy stays POWERED OFF unless the NAS VM is down (avoid IP/hostname/licence clashes).

Folders: incoming/ (SMB mountpoint or drop), staging/, current/, versions/, logs/, scripts/
Script: scripts/vmsync.sh (DRY_RUN=1 by default; set DRY_RUN=0 to act)
LaunchAgent (disabled): ~/Library/LaunchAgents/com.huicapital.vmsync.plist.disabled
Tools: /Applications/UTM.app (utmctl inside), /opt/homebrew/bin/qemu-img

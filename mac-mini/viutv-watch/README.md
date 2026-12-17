# ViuTV watcher (Mac mini) - IT Lead, 16 Dec 2026

A separate watcher for ViuTV StreamFab batches on the Angus-SWIFT laptop. The myTV SUPER watcher in ../streamfab-watch is separate and unchanged.

- viutv_watch.py: runs every 4 min from launchd com.huicapital.viutv-watch. It reads /Volumes/Backup/TMP/ViuTV-batch-status.json, which SWIFT task "ViuTV status" (ViuTV-Status.ps1) writes.
- watchctl.sh on|off|status|run|dry: turns the launchd agent on or off and shows its status. "dry" prints what would be alerted and sends nothing. "run --push" posts any unsent lines.
- alerts.jsonl: one JSON line per alert. watch.log: the run log. state.json: alert keys already raised, so each event alerts once. sent-markers.json: alert lines already posted.
- Alerts: item_failed, stalled (30 min with no progress), streamfab_not_running, status_stale (status file older than 15 min), log_unreadable, and done.
- Routing: alerts go to the webhook of the initiator in the status file. It uses ../streamfab-watch/routes.json and the secrets there, read-only, with the same Stripe-style X-Signature. If the initiator has no route, the alert goes to IT Lead.
- Register or clear a batch on SWIFT with C:\Users\Angus Hui\Scripts\ViuTV-Batch-Register.ps1 (-Name -Initiator -Items [-Dest] [-StartedAt]; -Clear; -Show).
- Full notes are in the runbook section "ViuTV watcher" in /home/box/agent-data/household/streamfab-batch-handover.md on the box.

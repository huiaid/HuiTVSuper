# ViuTV scripts on Angus-SWIFT: watcher registration fixes (29 Dec 2026)

Angus approved both fixes at 8:41 AM PT on Tue 29 Dec 2026 ("Yes, fix both").

## Why
On 29 Dec the daily pickup started 悠長假期 ep 11 with `ViuTV-Runner.ps1 -Start`, but nothing registered the batch. Registration was a separate `ViuTV-Batch-Register.ps1` step. The "ViuTV status" task then exited quietly because the old ep 10 registration was inactive, so the Mac mini watcher never got DONE.
Also, `ViuTV-Status.ps1` mirrored the status only to `U:\TMP\ViuTV-batch-status.json`. When U: was not connected it logged `nas=False` and still exited 0. That is why the clears on 28 Dec and 29 Dec never reached `\\HuiNAS\Backup\TMP`, and the NAS file stayed at ep 10 DONE with active:true.

## Changes
- `swift/ViuTV-Runner.ps1`: `-Start` now registers the batch itself through `ViuTV-Batch-Register.ps1`. It passes the batch name, initiator, dest, start time and the item labels with their match regexes. It skips registration only when an active registration with the same batch name was registered no earlier than 10 minutes before this start. If an item regex contains a comma (the register script splits `-Items` on commas), it writes `batch.json` directly in the same format instead. The result goes to runner.log. If registration fails, it prints and logs a WARNING and the download still goes ahead.
  `-Stop` and the end-of-batch path (runnerState FINISHED) still do **not** clear the registration, so the watcher can still read DONE. Wrap-up still clears it with `ViuTV-Batch-Register.ps1 -Clear`.
- `swift/ViuTV-Status.ps1`: writes the mirror to `\\HuiNAS\Backup\TMP\ViuTV-batch-status.json` by UNC first. `U:\TMP` is only a fallback if the UNC write fails. If neither works, it logs an ERROR in status.log, writes it to stderr and exits 3. Successful writes log `nas=True via=UNC` (or `via=U:`).
- `swift/ViuTV-Batch-Register.ps1`: `-Clear` and register now check the status script's exit code. If the NAS mirror failed, they print an ERROR and exit 3.

## Backups on SWIFT
`C:\Users\Angus Hui\Scripts\ViuTV-Runner.ps1.bak-20261229-pre-autoreg`, `ViuTV-Status.ps1.bak-20261229-pre-autoreg`, `ViuTV-Batch-Register.ps1.bak-20261229-pre-autoreg`.

## Daily pickup
`ViuTV-Runner.ps1 -Start` now registers the batch, so a separate `ViuTV-Batch-Register.ps1` call is no longer needed. If the pickup still registers first, the runner keeps that matching registration.

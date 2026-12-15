## Episode-range dropdown and find-only check (14 Dec 2026, Angus OK 6:04 PM PT)  [DRAFT: goes live after the live swap and test]

Many long myTV SUPER shows and dramas (e.g. 歡樂今宵 (黃金翡翠台版), ~492 episodes) show a "集數" dropdown on the programme page with groups of about 100, newest first ("492-393集", "392-293集" ...). The episode list only shows the selected group, so an episode outside the first group was "episode link not found" (HKTV-Next.ps1 exit 4).

What HKTV-Next.ps1 does now (same for IT Lead and IT Worker, in every normal batch, no extra switch needed):
- If the episode link is not in the visible list, it looks for the 集數 dropdown. If there is one and its current range does not contain the episode, it opens it, selects the range that does (parses "A-B集" in either order), waits for the list to reload and searches again. The 觀看更多集數 expand still works inside the range.
- Shows without the dropdown behave exactly as before (the dropdown step is skipped).
- Each step is logged in HKTV-Watch.log / runner.log: "range dropdown found, now ...", "options seen: ...", "selected range option ... -> OK", or "no range option contains episode N" (then exit 4 as before).
- Use the normal -Start ... -Title "<title as in the episode list>" -Episodes "3,7,150,450" form; the title is the name in the episode link, e.g. 歡樂今宵 (黃金翡翠台版).

Find-only check (nothing is downloaded, nothing is added to StreamFab's queue): HKTV-Batch.ps1 -DryRun is only a simulation and never runs HKTV-Next.ps1, so it does not test finding episodes. To test, with NO batch running (run -Status first, it must show no active batch):
  pwsh -NoProfile -File 'C:\Users\Angus Hui\Scripts\HKTV-Next.ps1' -ShowUrl '<programme url>' -Title '<title>' -Ep <n> -FindOnly
It opens the show page in StreamFab's browser, selects the range, finds the link, logs "FIND-ONLY: found episode link '<name>' (range dropdown: <value>)", prints "FOUND: <name> | range: <value>", exits 0 without opening the link. Exit 4 = not found. StreamFab is not quit by it: if you started StreamFab yourself, quit it afterwards and leave volume at 30%.
Backup: HKTV-Next.ps1.bak-20261214-dropdown. Rollback: copy it over HKTV-Next.ps1.

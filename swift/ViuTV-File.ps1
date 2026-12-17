# ViuTV-File.ps1 - IT Lead, 16 Dec 2026 (generalized from chill-tmp\e-file.ps1)
# Files one finished ViuTV StreamFab download into its destination folder under a new name.
#   pwsh -NoProfile -File "C:\Users\Angus Hui\Scripts\ViuTV-File.ps1" -Source "<finished .mp4>" -DestDir "<folder>" -NewName "<name>.mp4"
# - Copies Source into DestDir as "<NewName>.partial", checks the byte count matches Source.
# - Refuses to overwrite: if DestDir\NewName already exists, reports its size and skips (exit 3). Source is kept.
# - Renames the verified copy to NewName, re-checks the size, and only then removes Source.
# - On any mismatch or error the Source is kept and the partial copy is left for inspection (exit 5).
# Exit codes: 0 filed OK (or skipped because already there), 3 name exists (skipped), 4 bad input, 5 copy/verify failed.
param(
  [Parameter(Mandatory=$true)][string]$Source,
  [Parameter(Mandatory=$true)][string]$DestDir,
  [Parameter(Mandatory=$true)][string]$NewName
)
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$ErrorActionPreference = 'Stop'
try {
  if (-not (Test-Path -LiteralPath $Source -PathType Leaf)) { "SOURCE NOT FOUND: $Source"; exit 4 }
  if (-not (Test-Path -LiteralPath $DestDir -PathType Container)) { "DEST FOLDER NOT FOUND: $DestDir"; exit 4 }
  if ($NewName -match '[\\/:*?"<>|]') { "BAD NEW NAME: $NewName"; exit 4 }
  $src = Get-Item -LiteralPath $Source
  $final = Join-Path $DestDir $NewName
  if (Test-Path -LiteralPath $final) { "EXISTS, skipped (not overwritten): $final | " + (Get-Item -LiteralPath $final).Length; exit 3 }
  $part = $final + '.partial'
  if (Test-Path -LiteralPath $part) { "PARTIAL COPY ALREADY THERE (left from an earlier try), not touched: $part | " + (Get-Item -LiteralPath $part).Length; exit 5 }
  "src: " + $src.FullName + " | " + $src.Length
  Copy-Item -LiteralPath $src.FullName -Destination $part
  $a = (Get-Item -LiteralPath $src.FullName).Length
  $b = (Get-Item -LiteralPath $part).Length
  "src $a dst $b"
  if (-not ($a -eq $b -and $a -gt 0)) { "MISMATCH, source kept, partial copy left: $part"; exit 5 }
  if (Test-Path -LiteralPath $final) { "EXISTS now, skipped (not overwritten): $final; partial copy left: $part"; exit 3 }
  Rename-Item -LiteralPath $part -NewName $NewName
  $c = (Get-Item -LiteralPath $final).Length
  if ($c -eq $a) {
    Remove-Item -LiteralPath $src.FullName
    "FILED: $final | $c | verified, source removed"
    exit 0
  } else { "SIZE CHANGED after rename ($c vs $a), source kept"; exit 5 }
} catch {
  "ERROR: " + $_.Exception.Message + " (source kept)"
  exit 5
}

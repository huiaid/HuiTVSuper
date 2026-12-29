# ViuTV-Batch-Register.ps1 - IT Lead, 16 Dec 2026
# Registers (or clears) a ViuTV StreamFab batch so ViuTV-Status.ps1 writes ViuTV-batch-status.json for the
# Mac mini ViuTV watcher (/Users/process/Projects/viutv-watch). Read-only toward StreamFab; no GUI.
#   Register: pwsh -File ViuTV-Batch-Register.ps1 -Name "ViuTV Chill Club 294-300" -Initiator "IT Lead" -Items "Chill Club 294","Chill Club 295" [-Dest "X:\folder"] [-StartedAt "2026-12-16 12:56:00"]
#             -Items may also be "label=regex" (regex matched against the StreamFab title/file name/URL) or the page URL.
#   Clear:    pwsh -File ViuTV-Batch-Register.ps1 -Clear
#   Show:     pwsh -File ViuTV-Batch-Register.ps1 -Show
param(
  [string]$Name,
  [string]$Initiator = "IT Lead",
  [string[]]$Items,
  [string]$Dest = "",
  [string]$StartedAt = "",
  [switch]$Clear,
  [switch]$Show
)
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$Dir   = 'C:\Users\Angus Hui\Scripts\ViuTV-Batch'
$Reg   = Join-Path $Dir 'batch.json'
$Task  = 'ViuTV status'
New-Item -ItemType Directory -Force -Path $Dir | Out-Null

if ($Show) { if (Test-Path -LiteralPath $Reg) { Get-Content -LiteralPath $Reg -Raw -Encoding UTF8 } else { "no batch registered" }; exit 0 }

if ($Clear) {
  if (Test-Path -LiteralPath $Reg) {
    $b = Get-Content -LiteralPath $Reg -Raw -Encoding UTF8 | ConvertFrom-Json
    $b.active = $false
    $b | Add-Member -NotePropertyName clearedAt -NotePropertyValue ((Get-Date).ToString('yyyy-MM-ddTHH:mm:sszzz')) -Force
    [IO.File]::WriteAllText($Reg, ($b | ConvertTo-Json -Depth 6), (New-Object Text.UTF8Encoding($false)))
  }
  try { Disable-ScheduledTask -TaskName $Task -ErrorAction Stop | Out-Null; "task '$Task' disabled" } catch { "task '$Task' not disabled: $($_.Exception.Message)" }
  $stOut = & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'ViuTV-Status.ps1') -Force 2>&1   # writes active=false status once
  $stRc = $LASTEXITCODE
  "batch cleared"
  if ($stRc -ne 0) { "ERROR: status write after clear returned exit ${stRc}: " + (@($stOut) | ForEach-Object { "$_" }) -join ' | '; exit 3 }   # 29 Dec 2026: NAS mirror failure is no longer silent
  exit 0
}

if (-not $Name -or -not $Items -or $Items.Count -eq 0) { "need -Name and -Items (or -Clear / -Show)"; exit 2 }
# "-Items a,b,c" passed through pwsh -Command arrives as one string; split it.
$Items = @($Items | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$list = @()
foreach ($it in $Items) {
  $label = $it; $match = $null
  if ($it -match '^(.+?)=(.+)$') { $label = $Matches[1].Trim(); $match = $Matches[2].Trim() }
  if (-not $match) {
    if ($label -match '^https?://') { $match = [regex]::Escape($label) }
    elseif ($label -match '(\d+)\s*$') { $n = [int]$Matches[1]; $match = "(第0*${n}集|EP\.?0*$n([^0-9]|$)|e0*$n([^0-9]|$))" }
    else { $match = [regex]::Escape($label) }
  }
  $list += [ordered]@{ label = $label; match = $match }
}
$start = if ($StartedAt) { [datetime]::Parse($StartedAt) } else { Get-Date }
$b = [ordered]@{
  batchId   = (Get-Date -Format 'yyyyMMdd-HHmmss')
  batch     = $Name
  initiator = $Initiator
  startedAt = ([datetimeoffset]$start).ToString('yyyy-MM-ddTHH:mm:sszzz')
  registeredAt = ([datetimeoffset](Get-Date)).ToString('yyyy-MM-ddTHH:mm:sszzz')
  dest      = $Dest
  active    = $true
  items     = $list
}
[IO.File]::WriteAllText($Reg, ($b | ConvertTo-Json -Depth 6), (New-Object Text.UTF8Encoding($false)))
try { Enable-ScheduledTask -TaskName $Task -ErrorAction Stop | Out-Null; "task '$Task' enabled" } catch { "task '$Task' not enabled: $($_.Exception.Message)" }
$stOut = & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'ViuTV-Status.ps1') -Force 2>&1
$stRc = $LASTEXITCODE
$stOut | ForEach-Object { "$_" }
"registered: $Name ($($list.Count) items), initiator $Initiator"
if ($stRc -ne 0) { "ERROR: status write after register returned exit $stRc" ; exit 3 }   # 29 Dec 2026: NAS mirror failure is no longer silent

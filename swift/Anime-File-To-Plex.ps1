# Anime-File-To-Plex.ps1 - IT Lead, 20 Dec 2026
# Verifies finished Crunchyroll/Netflix StreamFab downloads with ffprobe and
# safely copies them into \\HuiNAS\Anime\<ShowFolder>\<SeasonDir>\<N>.<ext>.
#
# Safety & Rules:
#   - Dry-run by default! Pass -Apply explicitly only AFTER Angus approves filing.
#   - Never overwrites an existing episode file (checks both .mkv and .mp4).
#   - Copies to <dest>.partial, verifies exact byte count, renames, re-verifies,
#     and only then deletes the local SWIFT source file.
#   - Verifies with ffprobe: >=1080p video, Japanese audio, and ONLY Traditional Chinese
#     (zh-Hant/zh-TW/chi-Traditional), Japanese (ja/jpn), and English (en/eng) subtitle tracks.
#
# Examples:
#   # Dry-run (default, no files moved):
#   pwsh -NoProfile -File "C:\Users\Angus Hui\Scripts\Anime-File-To-Plex.ps1" -SourceDir "C:\Users\Angus Hui\Documents\StreamFab\StreamFab\Output\Crunchyroll\Clevatess" -ShowFolder "clevatess-魔獸之王與嬰兒與屍之勇者" -SeasonDir "season 02"
#
#   # Apply after Angus's approval (e.g. continuous numbering offset 48 so ep 12 -> 60.mkv):
#   pwsh -NoProfile -File "C:\Users\Angus Hui\Scripts\Anime-File-To-Plex.ps1" -SourceDir "..." -ShowFolder "藥師少女的獨語" -SeasonDir "season 03" -EpisodeOffset 48 -Apply

param(
  [string]$SourceDir = '',
  [string]$SourceFile = '',
  [Parameter(Mandatory=$true)][string]$ShowFolder,
  [string]$SeasonDir = 'season 01',
  [int]$EpisodeOffset = 0,
  [int]$SingleEpisodeNumber = 0,
  [string]$AnimeRoot = '\\HuiNAS\Anime',
  [switch]$Apply,
  [switch]$AllowExtraSubtitles,
  [switch]$KeepLocalCopy,
  [switch]$ShowPlexScanCommand
)

[Console]::OutputEncoding = [Text.Encoding]::UTF8
$ErrorActionPreference = 'Stop'

$FfprobeCandidates = @(
  'C:\Program Files\StreamFab\StreamFab\ffprobe.exe',
  'ffprobe.exe',
  'ffprobe'
)
$Ffprobe = $null
foreach ($c in $FfprobeCandidates) {
  if (Test-Path -LiteralPath $c) { $Ffprobe = $c; break }
  $cmd = Get-Command $c -ErrorAction SilentlyContinue
  if ($cmd) { $Ffprobe = $cmd.Source; break }
}

function Probe-Video([string]$path) {
  if (-not $Ffprobe) {
    return @{ ok = $false; warnings = @('ffprobe not found on SWIFT; run ffprobe on Mac mini before filing'); video = $null; audio = @(); subs = @() }
  }
  $raw = & $Ffprobe -v error -print_format json -show_format -show_streams -- "$path" 2>&1
  if ($LASTEXITCODE -ne 0) {
    return @{ ok = $false; warnings = @("ffprobe failed: $raw"); video = $null; audio = @(); subs = @() }
  }
  $j = $raw | ConvertFrom-Json
  $v = $j.streams | Where-Object { $_.codec_type -eq 'video' } | Select-Object -First 1
  $auds = @($j.streams | Where-Object { $_.codec_type -eq 'audio' })
  $subs = @($j.streams | Where-Object { $_.codec_type -eq 'subtitle' })

  $warns = @()
  $hardFails = @()

  if (-not $v) { $hardFails += 'no video stream' }
  elseif ([int]$v.height -lt 1080) { $warns += "video height is $($v.height)p (< 1080p)" }

  $audLangs = @($auds | ForEach-Object { $(if ($_.tags -and $_.tags.language) { ([string]$_.tags.language).ToLower() } else { 'und' }) })
  if (-not ($audLangs -contains 'jpn' -or $audLangs -contains 'ja')) {
    $warns += "no Japanese audio tag found (audio langs: $($audLangs -join ','))"
  }

  $seenZhHant = $false; $seenJa = $false; $seenEn = $false
  $extraSubs = @()
  $subSummary = @()
  foreach ($s in $subs) {
    $lang  = 'und'; if ($s.tags -and $s.tags.language) { $lang = ([string]$s.tags.language).ToLower() }
    $title = ''; if ($s.tags -and $s.tags.title) { $title = [string]$s.tags.title }
    $codec = ''; if ($s.codec_name) { $codec = [string]$s.codec_name }
    $desc  = "$lang($title)[$codec]"
    $subSummary += $desc

    $isZhHant = ($lang -in @('zho','chi','zh','zh-hant','zh-tw','zh-hk')) -and ($title -notmatch '(?i)simplified|hans|简体|簡體')
    $isJa     = ($lang -in @('jpn','ja'))
    $isEn     = ($lang -in @('eng','en'))

    if ($isZhHant) { $seenZhHant = $true }
    elseif ($isJa) { $seenJa = $true }
    elseif ($isEn) { $seenEn = $true }
    else { $extraSubs += $desc }
  }

  if ($subs.Count -eq 0) { $warns += 'no embedded subtitle tracks found' }
  if (-not $seenZhHant) { $warns += 'missing Traditional Chinese (zh-Hant) subtitle track' }
  if (-not $seenJa)     { $warns += 'missing Japanese (ja) subtitle track' }
  if (-not $seenEn)     { $warns += 'missing English (en) subtitle track' }
  if ($extraSubs.Count -gt 0) {
    $msg = "unexpected extra subtitle tracks: $($extraSubs -join ', ')"
    if ($AllowExtraSubtitles) { $warns += $msg } else { $hardFails += $msg }
  }

  return @{
    ok        = ($hardFails.Count -eq 0)
    hardFails = $hardFails
    warnings  = $warns
    video     = if ($v) { "$($v.width)x$($v.height) $($v.codec_name)" } else { 'none' }
    audio     = $audLangs
    subs      = $subSummary
  }
}

function Extract-EpisodeNumber([string]$fileName) {
  if ($SingleEpisodeNumber -gt 0) { return $SingleEpisodeNumber }
  if ($fileName -match '(?i)S\d{1,2}E(\d{1,3})') { return [int]$matches[1] }
  if ($fileName -match '(?i)(?:EP|E|第)\s*0*(\d{1,3})(?:集|話)?') { return [int]$matches[1] }
  if ($fileName -match '(?:^|[\s._\-\[])0*(\d{1,3})(?:[\s._\-\]]|$)') { return [int]$matches[1] }
  return $null
}

$files = @()
if ($SourceFile) {
  if (-not (Test-Path -LiteralPath $SourceFile -PathType Leaf)) { Write-Error "SourceFile not found: $SourceFile"; exit 4 }
  $files += Get-Item -LiteralPath $SourceFile
} elseif ($SourceDir) {
  if (-not (Test-Path -LiteralPath $SourceDir -PathType Container)) { Write-Error "SourceDir not found: $SourceDir"; exit 4 }
  $files += Get-ChildItem -LiteralPath $SourceDir -File | Where-Object { $_.Extension -match '^\.(mkv|mp4)$' } | Sort-Object Name
} else {
  Write-Error "Provide -SourceDir or -SourceFile."
  exit 4
}

if ($files.Count -eq 0) { Write-Host "No .mkv/.mp4 files found."; exit 0 }

$destDir = if ([string]::IsNullOrWhiteSpace($SeasonDir)) {
  Join-Path $AnimeRoot $ShowFolder
} else {
  Join-Path (Join-Path $AnimeRoot $ShowFolder) $SeasonDir
}

Write-Host ("Mode: {0} | Dest: {1} | ffprobe: {2}" -f ($(if ($Apply) {'APPLY'} else {'DRY-RUN'}), $destDir, $(if ($Ffprobe) { $Ffprobe } else { 'missing' })))

$filed = 0; $skipped = 0; $failed = 0
foreach ($f in $files) {
  $ep = Extract-EpisodeNumber $f.BaseName
  if ($null -eq $ep) {
    Write-Host "SKIP (cannot parse episode number): $($f.Name)" -ForegroundColor Yellow
    $skipped++; continue
  }
  $targetNum = $ep + $EpisodeOffset
  $newName = "$targetNum$($f.Extension.ToLower())"
  $finalPath = Join-Path $destDir $newName

  $probe = Probe-Video $f.FullName
  Write-Host ("--- {0} -> {1} ({2:N0} bytes)" -f $f.Name, $finalPath, $f.Length)
  Write-Host ("    video: {0} | audio: [{1}] | subs: [{2}]" -f $probe.video, ($probe.audio -join ', '), ($probe.subs -join ', '))
  foreach ($w in $probe.warnings)  { Write-Host "    WARN: $w" -ForegroundColor Yellow }
  foreach ($e in $probe.hardFails) { Write-Host "    FAIL: $e" -ForegroundColor Red }

  if (-not $probe.ok) { $failed++; continue }

  # Refuse to overwrite existing episode (check both .mkv and .mp4)
  $conflict = @("$targetNum.mkv", "$targetNum.mp4") | ForEach-Object { Join-Path $destDir $_ } | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
  if ($conflict) {
    Write-Host "    EXISTS (skipped, never overwrite): $conflict" -ForegroundColor Yellow
    $skipped++; continue
  }

  if (-not $Apply) {
    Write-Host "    DRY-RUN: would copy & verify -> $finalPath" -ForegroundColor Cyan
    continue
  }

  if (-not (Test-Path -LiteralPath $destDir)) {
    New-Item -ItemType Directory -Force -Path $destDir | Out-Null
  }
  $part = "$finalPath.partial"
  if (Test-Path -LiteralPath $part) {
    Write-Host "    FAIL: leftover partial exists, not touched: $part" -ForegroundColor Red
    $failed++; continue
  }

  Copy-Item -LiteralPath $f.FullName -Destination $part
  $srcLen = (Get-Item -LiteralPath $f.FullName).Length
  $dstLen = (Get-Item -LiteralPath $part).Length
  if (-not ($srcLen -eq $dstLen -and $srcLen -gt 0)) {
    Write-Host "    FAIL: size mismatch (src=$srcLen dst=$dstLen); source kept, partial left: $part" -ForegroundColor Red
    $failed++; continue
  }
  Rename-Item -LiteralPath $part -NewName $newName
  $finalLen = (Get-Item -LiteralPath $finalPath).Length
  if ($finalLen -ne $srcLen) {
    Write-Host "    FAIL: size changed after rename ($finalLen vs $srcLen); source kept" -ForegroundColor Red
    $failed++; continue
  }
  if (-not $KeepLocalCopy) {
    Remove-Item -LiteralPath $f.FullName
    Write-Host "    FILED: $finalPath ($finalLen bytes verified, local copy removed)" -ForegroundColor Green
  } else {
    Write-Host "    FILED: $finalPath ($finalLen bytes verified, local copy kept)" -ForegroundColor Green
  }
  $filed++
}

Write-Host "Summary: filed=$filed skipped=$skipped failed=$failed (total=$($files.Count))"

if ($ShowPlexScanCommand -or ($Apply -and $filed -gt 0)) {
  $plexSubPath = if ([string]::IsNullOrWhiteSpace($SeasonDir)) { "/volume1/Anime/$ShowFolder" } else { "/volume1/Anime/$ShowFolder/$SeasonDir" }
  Write-Host ""
  Write-Host "Optional Plex Section 4 (Anime) partial refresh from Mac mini (uses ~/.config/plex/token, never printed):"
  Write-Host ('  TOK=$(cat ~/.config/plex/token); curl -sS -G "http://192.168.1.88:32400/library/sections/4/refresh" --data-urlencode "path=' + $plexSubPath + '" -H "X-Plex-Token: $TOK"')
}

if ($failed -gt 0) { exit 5 }
exit 0

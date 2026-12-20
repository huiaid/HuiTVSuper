# wrap-up file 一周星星 batch 20261216-2148
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$ErrorActionPreference = 'Stop'
$srcDir = '\\HuiNAS\Movies\HKTV\DRM MPD\一周星星'
$dst = '\\HuiNAS\SpecialTVShows\SpecialShows\訪問節目\一周星星'
if (-not (Test-Path -LiteralPath $srcDir -PathType Container)) { 'SOURCE FOLDER MISSING'; exit 4 }
if (-not (Test-Path -LiteralPath $dst -PathType Container)) { 'DEST FOLDER MISSING'; exit 4 }
$existing = @(Get-ChildItem -LiteralPath $dst -Force)
"DEST BEFORE: $($existing.Count) item(s)"
$existing | ForEach-Object { '  dest: ' + $_.Name + '|' + $_.Length }
$files = @(Get-ChildItem -LiteralPath $srcDir -File -Force | Where-Object { $_.Extension -eq '.mp4' } | Sort-Object Name)
"SOURCE MP4: $($files.Count)"
foreach ($f in $files) {
  "---- " + $f.Name
  & pwsh -NoProfile -File 'C:\Users\Angus Hui\Scripts\ViuTV-File.ps1' -Source $f.FullName -DestDir $dst -NewName $f.Name
  "exit=$LASTEXITCODE"
}

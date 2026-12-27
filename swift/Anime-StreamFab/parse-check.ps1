
$ErrorActionPreference = 'Continue'
"PS " + $PSVersionTable.PSVersion.ToString() + " edition " + $PSVersionTable.PSEdition
foreach ($f in 'Save-AnimeCreds.ps1','Anime-StreamFab-Runner.ps1','Anime-File-To-Plex.ps1') {
  $p = "C:\Users\Angus Hui\Scripts\$f"
  if (-not (Test-Path -LiteralPath $p)) { "MISSING " + $f; continue }
  $t = $null; $e = $null
  [void][System.Management.Automation.Language.Parser]::ParseFile($p, [ref]$t, [ref]$e)
  $b = [IO.File]::ReadAllBytes($p)
  $bom = ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF)
  $txt = [Text.Encoding]::UTF8.GetString($b)
  $nonAsciiPunct = @($txt.ToCharArray() | Where-Object { [int]$_ -gt 127 -and [int]$_ -lt 0x2E80 } | ForEach-Object { 'U+{0:X4}' -f [int]$_ } | Sort-Object -Unique)
  $f + ": parse errors=" + $e.Count + " BOM=" + $bom + " non-ascii-punctuation=[" + ($nonAsciiPunct -join ',') + "]"
  $e | ForEach-Object { "    line " + $_.Extent.StartLineNumber + ": " + $_.Message }
}

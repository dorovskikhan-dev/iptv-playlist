param(
  [string]$OutputPath = (Join-Path $PSScriptRoot 'russia-kazakhstan-verified.m3u'),
  [string]$ReportPath = (Join-Path $PSScriptRoot 'availability-report.txt'),
  [int]$TimeoutSec = 8,
  [int]$ThrottleLimit = 32
)

$ErrorActionPreference = 'Stop'
$sources = @(
  'https://raw.githubusercontent.com/iptv-org/iptv/master/streams/ru.m3u',
  'https://raw.githubusercontent.com/iptv-org/iptv/master/streams/kz.m3u',
  'https://ngrch.github.io/iptv/ru_full.m3u',
  'https://raw.githubusercontent.com/substanc1/iptv-russia/main/streams/ru.m3u'
)
$items = [System.Collections.Generic.List[object]]::new()
foreach ($source in $sources) {
  $body = (Invoke-WebRequest -Uri $source -TimeoutSec 30).Content
  $lines = $body -split "`n"
  for ($i = 0; $i -lt $lines.Length - 1; $i++) {
    $info = $lines[$i].Trim()
    $url = $lines[$i + 1].Trim()
    if ($info.StartsWith('#EXTINF') -and $url -match '^https?://') {
      $items.Add([pscustomobject]@{ Info = $info; Url = $url; Source = $source })
    }
  }
}
# Public NTV stream checked as an additional fallback.
$items.Add([pscustomobject]@{
  Info = '#EXTINF:-1 tvg-id="NTV.ru@SD" group-title="Обязательные",НТВ'
  Url = 'https://zabava-htlive.cdn.ngenix.net/hls/CH_NTV/variant.m3u8'
  Source = 'https://publiciptv.com/channels/ntvru'
})

# Keep one record per exact stream URL; the first source's metadata wins.
$unique = @($items | Group-Object Url | ForEach-Object { $_.Group[0] })
$checked = $unique | ForEach-Object -Parallel {
  $item = $_
  try {
    $response = Invoke-WebRequest -Uri $item.Url -TimeoutSec $using:TimeoutSec -MaximumRedirection 5 -Headers @{ Range = 'bytes=0-1023' } -SkipHttpErrorCheck
    $status = [int]$response.StatusCode
    $ok = $status -ge 200 -and $status -lt 400
    [pscustomobject]@{ Info = $item.Info; Url = $item.Url; Source = $item.Source; Status = $status; Ok = $ok }
  } catch {
    [pscustomobject]@{ Info = $item.Info; Url = $item.Url; Source = $item.Source; Status = 0; Ok = $false }
  }
} -ThrottleLimit $ThrottleLimit

$available = @($checked | Where-Object Ok)
$failed = @($checked | Where-Object { -not $_.Ok })
$parent = Split-Path -Parent $OutputPath
New-Item -ItemType Directory -Force -Path $parent | Out-Null
$playlist = [System.Collections.Generic.List[string]]::new()
$playlist.Add('#EXTM3U')
foreach ($item in $available) { $playlist.Add($item.Info); $playlist.Add($item.Url) }
[IO.File]::WriteAllLines($OutputPath, $playlist, [Text.UTF8Encoding]::new($false))
$report = [System.Collections.Generic.List[string]]::new()
$report.Add("Generated: $(Get-Date -Format o)")
$report.Add("Unique stream URLs checked individually: $($unique.Count)")
$report.Add("HTTP 2xx/3xx: $($available.Count)")
$report.Add("Failed/timed out: $($failed.Count)")
$report.Add('Sources:')
foreach ($source in $sources) { $report.Add("- $source") }
$report.Add('')
$report.Add('Failures:')
foreach ($item in $failed) { $report.Add("[$($item.Status)] $($item.Info) $($item.Url)") }
[IO.File]::WriteAllLines($ReportPath, $report, [Text.UTF8Encoding]::new($false))
Write-Output "Checked $($unique.Count) unique URLs; available $($available.Count); failed $($failed.Count)."
Write-Output "Playlist: $OutputPath"
Write-Output "Report: $ReportPath"

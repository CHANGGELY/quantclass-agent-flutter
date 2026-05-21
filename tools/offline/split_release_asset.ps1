param(
  [string]$ArchivePath = (Join-Path (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path "release\QuantClassAgent_Offline.7z"),
  [int]$PartSizeMb = 1500
)

$ErrorActionPreference = "Stop"

if (!(Test-Path -LiteralPath $ArchivePath)) {
  throw "Archive does not exist: $ArchivePath"
}

$partSize = [int64]$PartSizeMb * 1024 * 1024
$bufferSize = 4 * 1024 * 1024
$buffer = New-Object byte[] $bufferSize
$input = [System.IO.File]::OpenRead($ArchivePath)
try {
  $index = 1
  while ($input.Position -lt $input.Length) {
    $partPath = "{0}.part{1:D2}" -f $ArchivePath, $index
    if (Test-Path -LiteralPath $partPath) {
      Remove-Item -LiteralPath $partPath -Force
    }
    $output = [System.IO.File]::Open($partPath, [System.IO.FileMode]::CreateNew)
    try {
      $written = [int64]0
      while ($written -lt $partSize -and $input.Position -lt $input.Length) {
        $remaining = [Math]::Min($bufferSize, [int]($partSize - $written))
        $read = $input.Read($buffer, 0, $remaining)
        if ($read -le 0) {
          break
        }
        $output.Write($buffer, 0, $read)
        $written += $read
      }
    } finally {
      $output.Dispose()
    }
    Write-Host "Created $partPath"
    $index += 1
  }
} finally {
  $input.Dispose()
}

Get-ChildItem -LiteralPath (Split-Path -Parent $ArchivePath) -Filter "$(Split-Path -Leaf $ArchivePath).part*" |
  Sort-Object Name |
  Get-FileHash -Algorithm SHA256 |
  ForEach-Object { "$($_.Hash.ToLowerInvariant())  $([System.IO.Path]::GetFileName($_.Path))" } |
  Set-Content -LiteralPath "$ArchivePath.parts.sha256" -Encoding UTF8

Write-Host "Parts manifest: $ArchivePath.parts.sha256"

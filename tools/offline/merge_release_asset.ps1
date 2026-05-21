param(
  [string]$PartsDir = (Get-Location).Path,
  [string]$OutputPath = "",
  [string]$BaseName = "QuantClassAgent_Offline.7z"
)

$ErrorActionPreference = "Stop"

function Resolve-FullPath {
  param([string]$Path)
  return [System.IO.Path]::GetFullPath($Path)
}

$partsRoot = Resolve-FullPath $PartsDir
if (!(Test-Path -LiteralPath $partsRoot)) {
  throw "Parts directory does not exist: $partsRoot"
}

if (!$OutputPath) {
  $OutputPath = Join-Path $partsRoot $BaseName
}
$output = Resolve-FullPath $OutputPath

$parts = Get-ChildItem -LiteralPath $partsRoot -Filter "$BaseName.part*" -File |
  Where-Object { $_.Name -match '\.part\d+$' } |
  Sort-Object Name

if ($parts.Count -eq 0) {
  throw "No part files found in $partsRoot. Expected files like $BaseName.part01."
}

if (Test-Path -LiteralPath $output) {
  Remove-Item -LiteralPath $output -Force
}

$bufferSize = 4 * 1024 * 1024
$buffer = New-Object byte[] $bufferSize
$outStream = [System.IO.File]::Open($output, [System.IO.FileMode]::CreateNew)
try {
  foreach ($part in $parts) {
    Write-Host "Merging $($part.Name)"
    $inStream = [System.IO.File]::OpenRead($part.FullName)
    try {
      while (($read = $inStream.Read($buffer, 0, $buffer.Length)) -gt 0) {
        $outStream.Write($buffer, 0, $read)
      }
    } finally {
      $inStream.Dispose()
    }
  }
} finally {
  $outStream.Dispose()
}

$hash = Get-FileHash -LiteralPath $output -Algorithm SHA256
Write-Host "Merged archive: $output"
Write-Host "SHA256: $($hash.Hash.ToLowerInvariant())"


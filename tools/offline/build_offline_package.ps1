param(
  [string]$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path,
  [string]$ModelSource = "",
  [string]$ApkPath = "",
  [string]$OutputRoot = ""
)

$ErrorActionPreference = "Stop"

function Resolve-FullPath {
  param([string]$Path)
  $full = [System.IO.Path]::GetFullPath($Path)
  return $full.TrimEnd('\')
}

function Assert-ChildPath {
  param(
    [string]$Parent,
    [string]$Child
  )
  $parentFull = Resolve-FullPath $Parent
  $childFull = Resolve-FullPath $Child
  if (!$childFull.StartsWith($parentFull, [System.StringComparison]::OrdinalIgnoreCase)) {
    throw "Path safety check failed: $childFull is not under $parentFull."
  }
}

function Copy-RequiredFile {
  param(
    [string]$SourceDir,
    [string]$DestDir,
    [string]$Name
  )
  $source = Join-Path $SourceDir $Name
  if (!(Test-Path -LiteralPath $source)) {
    throw "Missing required model file: $source"
  }
  Copy-Item -LiteralPath $source -Destination (Join-Path $DestDir $Name) -Force
}

function Get-RelativePackagePath {
  param(
    [string]$BaseDir,
    [string]$FilePath
  )
  $baseFull = (Resolve-FullPath $BaseDir) + '\'
  $fileFull = Resolve-FullPath $FilePath
  if (!$fileFull.StartsWith($baseFull, [System.StringComparison]::OrdinalIgnoreCase)) {
    throw "Cannot compute relative path for $fileFull."
  }
  return $fileFull.Substring($baseFull.Length).Replace('\', '/')
}

function Ensure-TextOnlyConfig {
  param([string]$ModelDir)

  $sourceConfig = Join-Path $ModelDir "llm_config.json"
  $textConfig = Join-Path $ModelDir "llm_config_text.json"
  $runtimeConfig = Join-Path $ModelDir "runtime_text_config.json"

  $content = Get-Content -LiteralPath $sourceConfig -Raw -Encoding UTF8
  $content = $content.Replace('"is_visual": true', '"is_visual": false')
  $content = $content.Replace('"has_deepstack": true', '"has_deepstack": false')
  [System.IO.File]::WriteAllText($textConfig, $content, [System.Text.Encoding]::UTF8)

  $runtime = '{"llm_config":"llm_config_text.json","llm_model":"llm.mnn","llm_weight":"llm.mnn.weight","tokenizer_file":"tokenizer.txt","backend_type":"cpu","thread_num":4,"precision":"low","memory":"low","power":"low","max_new_tokens":8192,"sampler_type":"mixed","temperature":0.7,"topP":0.9,"topK":20,"jinja":{"context":{"enable_thinking":false}}}'
  [System.IO.File]::WriteAllText($runtimeConfig, $runtime, [System.Text.Encoding]::UTF8)
}

function Find-7Zip {
  $candidates = @(
    "C:\Program Files\7-Zip\7z.exe",
    "C:\Program Files (x86)\7-Zip\7z.exe"
  )
  foreach ($candidate in $candidates) {
    if (Test-Path -LiteralPath $candidate) {
      return $candidate
    }
  }
  $command = Get-Command 7z.exe -ErrorAction SilentlyContinue
  if ($command) {
    return $command.Source
  }
  return $null
}

$project = Resolve-FullPath $ProjectRoot
if (!(Test-Path -LiteralPath $project)) {
  throw "Project root does not exist: $project"
}

if (!$ApkPath) {
  $ApkPath = Join-Path $project "build\app\outputs\flutter-apk\app-debug.apk"
}
$apk = Resolve-FullPath $ApkPath
if (!(Test-Path -LiteralPath $apk)) {
  throw "APK does not exist: $apk. Run flutter build apk --debug first."
}

$modelSourceResolved = $ModelSource
if (!$modelSourceResolved) {
  if ($env:QWEN35_MNN_MODEL_DIR) {
    $modelSourceResolved = $env:QWEN35_MNN_MODEL_DIR
  } else {
    $modelSourceResolved = Join-Path $project "local_models\Qwen3.5-4B-MNN"
  }
}

$model = Resolve-FullPath $modelSourceResolved
if (!(Test-Path -LiteralPath $model)) {
  throw "Model source does not exist: $model"
}

if (!$OutputRoot) {
  $OutputRoot = Join-Path $project "release\QuantClassAgent_Offline"
}
$output = Resolve-FullPath $OutputRoot
$releaseRoot = Resolve-FullPath (Join-Path $project "release")
Assert-ChildPath -Parent $releaseRoot -Child $output

if (Test-Path -LiteralPath $output) {
  Remove-Item -LiteralPath $output -Recurse -Force
}
New-Item -ItemType Directory -Path $output | Out-Null

$modelOut = Join-Path $output "models\Qwen3.5-4B-MNN"
New-Item -ItemType Directory -Path $modelOut -Force | Out-Null

Copy-Item -LiteralPath $apk -Destination (Join-Path $output "QuantClassAgent.apk") -Force

$modelFiles = @(
  ".mdl",
  ".msc",
  ".mv",
  "config.json",
  "configuration.json",
  "export_args.json",
  "llm_config.json",
  "llm.mnn",
  "llm.mnn.json",
  "llm.mnn.weight",
  "README.md",
  "tokenizer.txt"
)
foreach ($file in $modelFiles) {
  Copy-RequiredFile -SourceDir $model -DestDir $modelOut -Name $file
}
Ensure-TextOnlyConfig -ModelDir $modelOut

$toolDir = Join-Path $project "tools\offline"
Copy-Item -LiteralPath (Join-Path $toolDir "install_windows.bat") -Destination (Join-Path $output "install_windows.bat") -Force
Copy-Item -LiteralPath (Join-Path $toolDir "install_windows.ps1") -Destination (Join-Path $output "install_windows.ps1") -Force
Copy-Item -LiteralPath (Join-Path $toolDir "README_OFFLINE.md") -Destination (Join-Path $output "README.md") -Force

$manifest = Join-Path $output "manifest.sha256"
Get-ChildItem -LiteralPath $output -Recurse -File |
  Where-Object { $_.FullName -ne $manifest } |
  Sort-Object FullName |
  ForEach-Object {
    $relative = Get-RelativePackagePath -BaseDir $output -FilePath $_.FullName
    $hash = Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256
    "$($hash.Hash.ToLowerInvariant())  $relative"
  } | Set-Content -LiteralPath $manifest -Encoding UTF8

$modelBytes = (Get-ChildItem -LiteralPath $modelOut -Recurse -File | Measure-Object -Property Length -Sum).Sum
$packageBytes = (Get-ChildItem -LiteralPath $output -Recurse -File | Measure-Object -Property Length -Sum).Sum
$info = @(
  "QuantClassAgent Offline Package",
  "CreatedAt: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')",
  "APK: QuantClassAgent.apk",
  "Model: models/Qwen3.5-4B-MNN",
  "AndroidModelPath: /sdcard/QuantClassAgent/models/Qwen3.5-4B-MNN",
  "ModelBytes: $modelBytes",
  "PackageBytes: $packageBytes",
  "TextOnly: true",
  "VisualFilesIncluded: false"
)
$info | Set-Content -LiteralPath (Join-Path $output "release_info.txt") -Encoding UTF8

$sevenZip = Find-7Zip
if ($sevenZip) {
  $archive = "$output.7z"
  if (Test-Path -LiteralPath $archive) {
    Remove-Item -LiteralPath $archive -Force
  }
  Push-Location (Split-Path -Parent $output)
  try {
    & $sevenZip a -t7z -mx=1 $archive (Split-Path -Leaf $output)
    if ($LASTEXITCODE -ne 0) {
      throw "7-Zip archive failed."
    }
  } finally {
    Pop-Location
  }
} else {
  Write-Host "7-Zip not found. Skipped .7z archive. Directory package is ready."
}

Write-Host "Offline package created: $output"

param(
  [string]$DeviceSerial = ""
)

$ErrorActionPreference = "Stop"

function Resolve-Adb {
  $candidates = @()
  if ($env:ANDROID_HOME) {
    $candidates += Join-Path $env:ANDROID_HOME "platform-tools\adb.exe"
  }
  if ($env:ANDROID_SDK_ROOT) {
    $candidates += Join-Path $env:ANDROID_SDK_ROOT "platform-tools\adb.exe"
  }
  $candidates += Join-Path $env:LOCALAPPDATA "Android\Sdk\platform-tools\adb.exe"
  foreach ($candidate in $candidates) {
    if ($candidate -and (Test-Path -LiteralPath $candidate)) {
      return (Resolve-Path -LiteralPath $candidate).Path
    }
  }
  $command = Get-Command adb.exe -ErrorAction SilentlyContinue
  if ($command) {
    return $command.Source
  }
  throw "adb.exe not found. Install Android Studio or add Android SDK platform-tools to PATH."
}

function Invoke-Adb {
  param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Args)
  & $script:Adb @Args
  if ($LASTEXITCODE -ne 0) {
    throw "adb command failed: adb $($Args -join ' ')"
  }
}

function Select-Device {
  param([string]$RequestedSerial)
  $lines = & $script:Adb devices
  if ($LASTEXITCODE -ne 0) {
    throw "Failed to read adb devices."
  }
  $devices = @()
  foreach ($line in $lines) {
    if ($line -match "^(\S+)\s+device$") {
      $devices += $Matches[1]
    }
  }
  if ($RequestedSerial) {
    if ($devices -notcontains $RequestedSerial) {
      throw "Authorized device not found: $RequestedSerial. Check USB debugging and authorization prompt."
    }
    return $RequestedSerial
  }
  if ($devices.Count -eq 0) {
    throw "No authorized Android device found. Connect phone, enable USB debugging, and accept authorization prompt."
  }
  if ($devices.Count -gt 1) {
    throw "Multiple devices detected: $($devices -join ', '). Run install_windows.bat -DeviceSerial YOUR_SERIAL."
  }
  return $devices[0]
}

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$apk = Join-Path $scriptDir "QuantClassAgent.apk"
$modelDir = Join-Path $scriptDir "models\Qwen3.5-4B-MNN"
$requiredFiles = @(
  "llm_config.json",
  "llm_config_text.json",
  "runtime_text_config.json",
  "llm.mnn",
  "llm.mnn.weight",
  "tokenizer.txt"
)

if (!(Test-Path -LiteralPath $apk)) {
  throw "Missing APK: $apk"
}
if (!(Test-Path -LiteralPath $modelDir)) {
  throw "Missing model directory: $modelDir"
}
foreach ($file in $requiredFiles) {
  $path = Join-Path $modelDir $file
  if (!(Test-Path -LiteralPath $path)) {
    throw "Missing required model file: $path"
  }
}

$script:Adb = Resolve-Adb
$serial = Select-Device -RequestedSerial $DeviceSerial
$targetModelRoot = "/sdcard/QuantClassAgent/models"
$targetModelDir = "$targetModelRoot/Qwen3.5-4B-MNN"

Write-Host "ADB: $script:Adb"
Write-Host "Device: $serial"
Write-Host "Installing APK: $apk"
Invoke-Adb -s $serial install -r -d $apk

Write-Host "Creating model directory: $targetModelRoot"
Invoke-Adb -s $serial shell mkdir -p $targetModelRoot

Write-Host "Pushing local model to phone. This can take several minutes..."
Invoke-Adb -s $serial push $modelDir $targetModelRoot

Write-Host "Verifying model files..."
foreach ($file in $requiredFiles) {
  Invoke-Adb -s $serial shell "test -f '$targetModelDir/$file'"
}
Invoke-Adb -s $serial shell "du -sh '$targetModelDir' 2>/dev/null || ls -la '$targetModelDir'"

Write-Host "Launching app..."
Invoke-Adb -s $serial shell am start -W -n com.quantclass.agent/.MainActivity

Write-Host ""
Write-Host "Install complete. Open QuantClass Agent and tap Start to load local Qwen3.5-4B-MNN text model."

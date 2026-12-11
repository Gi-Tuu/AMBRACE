# M8 Windows 停止脚本：先优雅关 Core（/v1/shutdown），再停 AMBRACE。
param([string]$InstallDir = "D:\AiCompanion", [int]$AmbragePort = 8000, [int]$CorePort = 8001, [switch]$DryRun)
$ErrorActionPreference = "Continue"
if ($DryRun) { Write-Host "[DryRun] 计划：POST /v1/shutdown → 停 8000 → 清理残留 Core（InstallDir=$InstallDir）"; return }
$secretDir = Join-Path $InstallDir "secrets"
$keyFile = Join-Path $secretDir "yai_service_key.txt"
if (-not (Test-Path $keyFile)) { Write-Host "未找到 service key，跳过 Core shutdown"; }
else {
  $key = (Get-Content $keyFile -Raw).Trim()
  try {
    $r = Invoke-WebRequest -Uri "http://127.0.0.1:$CorePort/v1/shutdown" -Method POST `
      -Headers @{ "X-Service-Key" = $key } -TimeoutSec 5 -UseBasicParsing
    Write-Host "Core shutdown: $($r.StatusCode)"
  } catch { Write-Host "Core 可能已停止：$($_.Exception.Message)" }
}

# Only stop this installation's runtime. Other servers may share these ports.
$runtimes = @(
  (Join-Path $InstallDir "runtime"),
  (Join-Path $InstallDir "backend\.venv\Scripts")
)
$owned = Get-CimInstance Win32_Process | Where-Object {
  $_.ExecutablePath -and $_.Name -in @("python.exe","pythonw.exe") -and
    $runtimes -contains [IO.Path]::GetDirectoryName($_.ExecutablePath)
}
$listeners = @(Get-NetTCPConnection -State Listen -LocalPort $AmbragePort -ErrorAction SilentlyContinue |
  Select-Object -ExpandProperty OwningProcess)
foreach ($proc in $owned) {
  if (($listeners -contains $proc.ProcessId -and $proc.CommandLine -match 'uvicorn.+app\.main:app') -or
      $proc.CommandLine -match '\b(yai_core\.server|app\.core_sidecar)\b') {
    Stop-Process -Id $proc.ProcessId -ErrorAction SilentlyContinue
  }
}

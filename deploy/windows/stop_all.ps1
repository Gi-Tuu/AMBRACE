$ErrorActionPreference = "Continue"
$root = $PSScriptRoot
$watchdog = [IO.Path]::Combine($root, "scripts", "watchdog.py")
Get-CimInstance Win32_Process | Where-Object { $_.Name -in @("python.exe", "pythonw.exe") -and $_.CommandLine -and $_.CommandLine.IndexOf($watchdog, [StringComparison]::OrdinalIgnoreCase) -ge 0 } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
& "$root\stop.ps1" -InstallDir $root

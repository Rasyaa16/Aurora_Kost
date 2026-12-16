# Script untuk menghentikan server Web Demo lokal Aurora Kost
param(
  [int]$WebPort = 8080,
  [switch]$StopDocker
)

$pidFile = Join-Path $env:TEMP "aurora_web_demo.pid"
if (Test-Path $pidFile) {
  $webPid = Get-Content $pidFile -ErrorAction SilentlyContinue
  if ($webPid) {
    Stop-Process -Id ([int]$webPid) -Force -ErrorAction SilentlyContinue
  }
  Remove-Item $pidFile -Force -ErrorAction SilentlyContinue
}

$existingConn = Get-NetTCPConnection -LocalPort $WebPort -State Listen -ErrorAction SilentlyContinue
foreach ($c in $existingConn) {
  if ($c.OwningProcess -gt 0) {
    Stop-Process -Id $c.OwningProcess -Force -ErrorAction SilentlyContinue
  }
}

Write-Host "Server Web Demo di port $WebPort sudah dihentikan."

if ($StopDocker) {
  $rootDir = Split-Path -Parent $PSScriptRoot
  Set-Location $rootDir
  docker compose stop
  Write-Host "Container Docker Aurora Kost sudah dihentikan."
}

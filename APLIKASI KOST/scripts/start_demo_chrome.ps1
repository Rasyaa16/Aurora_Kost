# Script untuk menjalankan Demo Aurora Kost versi 2 Jendela Chrome Mode HP (User & Admin)
# Jalankan dari root folder: .\scripts\start_demo_chrome.ps1
# Tambahkan -Rebuild jika baru saja mengubah kode Flutter mobile.

param(
  [switch]$Rebuild,
  [int]$WebPort = 8080
)

$ErrorActionPreference = "Stop"
$rootDir = Split-Path -Parent $PSScriptRoot
Set-Location $rootDir

$chromeCandidates = @(
  "C:\Program Files\Google\Chrome\Application\chrome.exe",
  "C:\Program Files (x86)\Google\Chrome\Application\chrome.exe",
  "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe"
)
$chrome = $chromeCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $chrome) {
  Write-Error "Google Chrome tidak ditemukan. Silakan install Chrome terlebih dahulu."
  exit 1
}

$node = (Get-Command node -ErrorAction SilentlyContinue).Source
if (-not $node) {
  Write-Error "Node.js tidak ditemukan di PATH."
  exit 1
}

Write-Host "[1/4] Memastikan backend & database Docker Aurora Kost menyala..."
docker compose up -d
if ($LASTEXITCODE -ne 0) {
  Write-Error "Gagal menjalankan docker compose. Pastikan Docker Desktop sudah terbuka."
  exit 1
}

$apiReady = $false
for ($i = 0; $i -lt 30; $i++) {
  try {
    $resp = Invoke-WebRequest -Uri "http://localhost:3000/health" -UseBasicParsing -TimeoutSec 2
    if ($resp.StatusCode -eq 200) {
      $apiReady = $true
      break
    }
  } catch {
    Start-Sleep -Seconds 1
  }
}
if (-not $apiReady) {
  Write-Error "Backend API di http://localhost:3000 belum merespons. Cek: docker compose logs backend"
  exit 1
}

$webIndex = Join-Path $rootDir "mobile\build\web\index.html"
if ($Rebuild -or -not (Test-Path $webIndex)) {
  Write-Host "[2/4] Membangun aplikasi Flutter Web (mengarah ke http://localhost:3000)..."
  Push-Location (Join-Path $rootDir "mobile")
  try {
    flutter build web --release --no-web-resources-cdn --dart-define="API_BASE_URL=http://localhost:3000"
    if ($LASTEXITCODE -ne 0) { exit 1 }
  } finally {
    Pop-Location
  }
} else {
  Write-Host "[2/4] Build Web sudah siap di mobile\build\web (gunakan -Rebuild jika ada perubahan kode)."
}

Write-Host "[3/4] Menyalakan server web lokal di http://localhost:$WebPort ..."
$pidFile = Join-Path $env:TEMP "aurora_web_demo.pid"
if (Test-Path $pidFile) {
  $oldPid = Get-Content $pidFile -ErrorAction SilentlyContinue
  if ($oldPid) {
    Stop-Process -Id ([int]$oldPid) -Force -ErrorAction SilentlyContinue
  }
  Remove-Item $pidFile -Force -ErrorAction SilentlyContinue
}
$existingConn = Get-NetTCPConnection -LocalPort $WebPort -State Listen -ErrorAction SilentlyContinue
foreach ($c in $existingConn) {
  if ($c.OwningProcess -gt 0) {
    Stop-Process -Id $c.OwningProcess -Force -ErrorAction SilentlyContinue
  }
}

$webOutLog = Join-Path $env:TEMP "aurora_web_demo.log"
$webErrLog = Join-Path $env:TEMP "aurora_web_demo_err.log"
$serveScript = Join-Path $rootDir "scripts\serve_web.mjs"
$serverProc = Start-Process -FilePath $node -ArgumentList "`"$serveScript`"", "$WebPort" -WindowStyle Hidden -RedirectStandardOutput $webOutLog -RedirectStandardError $webErrLog -PassThru
Set-Content -Path $pidFile -Value $serverProc.Id

$webReady = $false
for ($i = 0; $i -lt 15; $i++) {
  try {
    $resp = Invoke-WebRequest -Uri "http://localhost:$WebPort/" -UseBasicParsing -TimeoutSec 2
    if ($resp.StatusCode -eq 200) {
      $webReady = $true
      break
    }
  } catch {
    Start-Sleep -Milliseconds 500
  }
}
if (-not $webReady) {
  Write-Error "Server Web lokal gagal menyala di port $WebPort. Cek log: $webErrLog"
  exit 1
}

Write-Host "[4/4] Membuka 2 jendela Chrome mode HP berdampingan (Kiri: User, Kanan: Admin)..."
Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
$workArea = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$winW = 410
$winH = [Math]::Min(820, [Math]::Max(620, $workArea.Height - 40))
$gap = 24
$totalW = ($winW * 2) + $gap
$startX = [Math]::Max(10, [int](($workArea.Width - $totalW) / 2))
$startY = [Math]::Max(10, [int](($workArea.Height - $winH) / 2))

$userProfile = Join-Path $env:TEMP "aurora_chrome_user"
$adminProfile = Join-Path $env:TEMP "aurora_chrome_admin"

# Tutup jendela Chrome demo sebelumnya agar selalu memuat build Web terbaru
Get-CimInstance Win32_Process -Filter "Name='chrome.exe'" -ErrorAction SilentlyContinue |
  Where-Object { $_.CommandLine -match 'aurora_chrome_' } |
  ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Start-Sleep -Milliseconds 400

# Bersihkan cache disk lama profil demo sambil mempertahankan login Local Storage
foreach ($prof in @($userProfile, $adminProfile)) {
  foreach ($sub in @("Default\Cache", "Default\Code Cache", "Default\GPUCache", "Default\Service Worker")) {
    $target = Join-Path $prof $sub
    if (Test-Path $target) {
      Remove-Item $target -Recurse -Force -ErrorAction SilentlyContinue
    }
  }
}

New-Item -ItemType Directory -Force -Path $userProfile | Out-Null
New-Item -ItemType Directory -Force -Path $adminProfile | Out-Null

$url = "http://localhost:$WebPort"
Start-Process -FilePath $chrome -ArgumentList @(
  "--app=$url",
  "--user-data-dir=$userProfile",
  "--window-size=$winW,$winH",
  "--window-position=$startX,$startY",
  "--disk-cache-size=1",
  "--media-cache-size=1",
  "--no-first-run",
  "--no-default-browser-check"
)

Start-Sleep -Milliseconds 500
$adminX = $startX + $winW + $gap
Start-Process -FilePath $chrome -ArgumentList @(
  "--app=$url",
  "--user-data-dir=$adminProfile",
  "--window-size=$winW,$winH",
  "--window-position=$adminX,$startY",
  "--disk-cache-size=1",
  "--media-cache-size=1",
  "--no-first-run",
  "--no-default-browser-check"
)

Write-Host ""
Write-Host "=================================================================="
Write-Host " DEMO AURORA KOST SIAP! (2 Jendela Chrome Mode HP Terbuka)"
Write-Host " Web App : http://localhost:$WebPort (PID server: $($serverProc.Id))"
Write-Host " API     : http://localhost:3000"
Write-Host "------------------------------------------------------------------"
Write-Host " Akun Demo Bawaan:"
Write-Host "  - Jendela Kiri  (Calon Penghuni) : nadia@aurorakost.id / UserAurora123!"
Write-Host "  - Jendela Kiri  (Penghuni Aktif) : raka@aurorakost.id  / Penghuni123!"
Write-Host "  - Jendela Kanan (Admin/Pengelola): admin@aurorakost.id / AdminAurora123!"
Write-Host "------------------------------------------------------------------"
Write-Host " Untuk mematikan server web demo setelah selesai:"
Write-Host "   .\scripts\stop_demo_chrome.ps1"
Write-Host "=================================================================="

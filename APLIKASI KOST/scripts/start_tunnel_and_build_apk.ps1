# Script praktis untuk membuka Cloudflare Quick Tunnel + build ulang APK Aurora Kost
# Jalankan dari root folder: .\scripts\start_tunnel_and_build_apk.ps1

$ErrorActionPreference = "Stop"

$cf = (Get-Command cloudflared -ErrorAction SilentlyContinue).Source
if (-not $cf) {
  $cf = @("C:\Program Files (x86)\cloudflared\cloudflared.exe", "C:\Program Files\cloudflared\cloudflared.exe") |
    Where-Object { Test-Path $_ } | Select-Object -First 1
}
if (-not $cf) {
  Write-Error "cloudflared tidak ditemukan. Jalankan: winget install Cloudflare.cloudflared"
  exit 1
}

Write-Host "[1/3] Memastikan Docker Aurora Kost menyala..."
docker compose up -d

$logFile = Join-Path $env:TEMP "aurora_cloudflared.log"
if (Test-Path $logFile) { Remove-Item $logFile -Force }

Write-Host "[2/3] Membuka Cloudflare Tunnel ke http://localhost:3000 (mode HTTP/2 stabil)..."
$proc = Start-Process -FilePath $cf -ArgumentList "tunnel", "--protocol", "http2", "--url", "http://localhost:3000", "--logfile", $logFile -PassThru -WindowStyle Minimized

$tunnelUrl = $null
for ($i = 0; $i -lt 30; $i++) {
  Start-Sleep -Seconds 1
  if (Test-Path $logFile) {
    $content = Get-Content $logFile -Raw -ErrorAction SilentlyContinue
    if ($content -match "https://[a-z0-9-]+\.trycloudflare\.com") {
      $tunnelUrl = $Matches[0]
      break
    }
  }
}

if (-not $tunnelUrl) {
  Write-Error "Gagal mendapatkan URL tunnel. Cek log: $logFile"
  exit 1
}

Write-Host "Tunnel aktif di: $tunnelUrl"
Write-Host "[3/3] Membangun APK rilis Aurora Kost dengan API_BASE_URL=$tunnelUrl ..."

if (Test-Path "C:\Program Files\Android\Android Studio\jbr\bin\java.exe") {
  $env:JAVA_HOME = "C:\Program Files\Android\Android Studio\jbr"
  $env:Path = "$env:JAVA_HOME\bin;$env:Path"
}

Push-Location mobile
try {
  flutter build apk --release --split-per-abi --dart-define="API_BASE_URL=$tunnelUrl"
} finally {
  Pop-Location
}

Write-Host ""
Write-Host "SELESAI! Tunnel berjalan (PID $($proc.Id)) di: $tunnelUrl"
Write-Host "File APK siap bagikan: mobile\build\app\outputs\flutter-apk\app-arm64-v8a-release.apk"
Write-Host "Jangan tutup window cloudflared selama APK sedang diuji."

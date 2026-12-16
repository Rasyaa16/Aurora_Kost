param(
  [string]$BackupDir = ".\backups"
)

$timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
New-Item -ItemType Directory -Force -Path $BackupDir | Out-Null

$dbBackup = Join-Path $BackupDir "aurora_kost_db_$timestamp.sql"
$storageBackup = Join-Path $BackupDir "aurora_kost_storage_$timestamp.zip"

Write-Host "[Aurora Kost Backup] Dumping PostgreSQL database..."
docker exec aurora-kost-db pg_dump -U aurora_admin -d aurora_kost > $dbBackup
if ($LASTEXITCODE -ne 0) {
  Write-Error "Database dump failed. Make sure docker container 'aurora-kost-db' is running."
  exit 1
}

if (Test-Path ".\backend\storage") {
  Write-Host "[Aurora Kost Backup] Archiving file storage..."
  Compress-Archive -Path ".\backend\storage\*" -DestinationPath $storageBackup -Force
}

Write-Host "[Aurora Kost Backup] Completed:"
Write-Host "  DB     : $dbBackup"
Write-Host "  Storage: $storageBackup"

param(
  [Parameter(Mandatory=$true)][string]$DbSqlFile,
  [string]$StorageZipFile = ""
)

if (-not (Test-Path $DbSqlFile)) {
  Write-Error "SQL backup file not found: $DbSqlFile"
  exit 1
}

Write-Host "[Aurora Kost Restore] Restoring PostgreSQL database from $DbSqlFile..."
Get-Content $DbSqlFile | docker exec -i aurora-kost-db psql -U aurora_admin -d aurora_kost
if ($LASTEXITCODE -ne 0) {
  Write-Error "Database restore failed."
  exit 1
}

if ($StorageZipFile -ne "" -and (Test-Path $StorageZipFile)) {
  Write-Host "[Aurora Kost Restore] Restoring file storage from $StorageZipFile..."
  Expand-Archive -Path $StorageZipFile -DestinationPath ".\backend\storage" -Force
}

Write-Host "[Aurora Kost Restore] Completed successfully."

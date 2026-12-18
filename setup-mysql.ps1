param(
    [string]$HostName = "localhost",
    [ValidateRange(1, 65535)][int]$Port = 3306,
    [string]$RootUser = "root"
)

# ============================================================
# ONE-TIME MySQL PROVISIONING (run as root after installing
# MySQL Server - MySQL Community 8.4 LTS recommended).
#
# Creates:
#   - application user 'transaction_app'@'localhost'
#   - databases:
#       transaction_lab_test_mysql                        (single mode)
#       transaction_lab_distributed_test_accounts_mysql   (accounts)
#       transaction_lab_distributed_test_transfers_mysql  (transfers)
#   - the accounts/transfers tables (db\schema-mysql-*.sql)
#   - privileges, including XA_RECOVER_ADMIN (required by
#     Atomikos recovery: it calls XA RECOVER on startup)
#
# The single-mode database is created empty: Hibernate's
# ddl-auto=create-drop builds its schema per run.
#
# Credentials: the root password is used only inside this
# session; the application password you choose here is the one
# you will later put in DB_PASSWORD (it may be the same as the
# PostgreSQL application password for convenience).
# ============================================================

$ErrorActionPreference = "Stop"

Set-Location $PSScriptRoot

# ---------- locate the mysql client -----------------------------------

$mysqlCommand = Get-Command mysql.exe -ErrorAction SilentlyContinue
if ($mysqlCommand) {
    $mysql = $mysqlCommand.Source
} else {
    $candidates = @(
        Get-ChildItem "C:\Program Files\MySQL" -Filter "mysql.exe" -Recurse -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -match "\\bin\\" } |
            Select-Object -ExpandProperty FullName
    )
    if ($candidates.Count -eq 0) {
        throw "mysql.exe not found. Install MySQL Server or add its bin directory to PATH."
    }
    $mysql = $candidates | Select-Object -Last 1
}

Write-Host "mysql client: $mysql"

# ---------- helper ------------------------------------------------------

function Invoke-MySql {
    # Runs the mysql client with the SQL fed from a temporary file
    # through stdin (via cmd.exe redirection). The SQL never touches
    # the command line, so no PowerShell argument-quoting behavior
    # can mangle it, and no console codepage can alter it.
    param(
        [Parameter(Mandatory = $true)][string]$Sql,
        [Parameter(Mandatory = $true)][string]$User,
        [string]$Database = ""
    )

    $tempSql = [System.IO.Path]::GetTempFileName()
    [System.IO.File]::WriteAllText($tempSql, $Sql, [System.Text.Encoding]::ASCII)

    $dbArg = ""
    if ($Database) { $dbArg = " -D ""$Database""" }

    $commandLine = '"' + $mysql + '" -h ' + $HostName + ' -P ' + $Port +
        ' -u ' + $User + ' -N -B' + $dbArg +
        ' < "' + $tempSql + '" 2>&1'

    try {
        $output = cmd /c $commandLine
    } finally {
        Remove-Item $tempSql -ErrorAction SilentlyContinue
    }

    # Drop the harmless client-charset fallback warnings that some
    # console codepages produce (e.g. cp737 on Greek Windows); the
    # warnings are cosmetic and the connection uses utf8mb4 anyway.
    $text = ($output | ForEach-Object { [string]$_ }) |
        Where-Object { $_ -notmatch "Unknown OS character set|Switching to the default character set" }
    if ($LASTEXITCODE -ne 0) {
        throw "mysql ($User) failed: $($text -join ' ')"
    }
    return $text
}

function Get-SqlLiteral([string]$value) {
    return $value.Replace('\', '\\').Replace("'", "''")
}

# ---------- root password ----------------------------------------------

$rootPasswordSetByScript = $false
if (-not $env:MYSQL_PWD) {
    $secure = Read-Host "Enter MySQL ROOT password" -AsSecureString
    $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try {
        $env:MYSQL_PWD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)
        $rootPasswordSetByScript = $true
    } finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr)
    }
}

# ---------- application password ----------------------------------------

$appPassword = Read-Host "Choose the password for MySQL user 'transaction_app'"
if ([string]::IsNullOrWhiteSpace($appPassword)) {
    throw "The application password cannot be empty."
}
$appPasswordLiteral = Get-SqlLiteral $appPassword

$databases = @(
    "transaction_lab_test_mysql",
    "transaction_lab_distributed_test_accounts_mysql",
    "transaction_lab_distributed_test_transfers_mysql"
)

try {
    Write-Host ""
    Write-Host "Server version:"
    Invoke-MySql -User $RootUser -Sql "SELECT VERSION();" | ForEach-Object { "  $_" }

    Write-Host ""
    Write-Host "Creating databases..."
    $createSql = ($databases | ForEach-Object { "CREATE DATABASE IF NOT EXISTS ``$_`` CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;" }) -join " "
    Invoke-MySql -User $RootUser -Sql $createSql

    Write-Host "Creating application user and grants..."
    $userSql = @"
CREATE USER IF NOT EXISTS 'transaction_app'@'localhost' IDENTIFIED BY '$appPasswordLiteral';
ALTER USER 'transaction_app'@'localhost' IDENTIFIED BY '$appPasswordLiteral';
GRANT ALL PRIVILEGES ON ``transaction_lab_test_mysql``.* TO 'transaction_app'@'localhost';
GRANT ALL PRIVILEGES ON ``transaction_lab_distributed_test_accounts_mysql``.* TO 'transaction_app'@'localhost';
GRANT ALL PRIVILEGES ON ``transaction_lab_distributed_test_transfers_mysql``.* TO 'transaction_app'@'localhost';
GRANT XA_RECOVER_ADMIN ON *.* TO 'transaction_app'@'localhost';
"@
    Invoke-MySql -User $RootUser -Sql $userSql

    Write-Host "Applying schemas (distributed databases)..."
    $accountsDdl = (Get-Content "db\schema-mysql-transaction_lab_distributed_test_accounts_mysql.sql" -Raw)
    Invoke-MySql -User $RootUser -Database "transaction_lab_distributed_test_accounts_mysql" -Sql $accountsDdl
    $transfersDdl = (Get-Content "db\schema-mysql-transaction_lab_distributed_test_transfers_mysql.sql" -Raw)
    Invoke-MySql -User $RootUser -Database "transaction_lab_distributed_test_transfers_mysql" -Sql $transfersDdl
    Write-Host "  schemas applied."

    # ---------- verify as the application user -------------------------

    Write-Host ""
    Write-Host "Verifying as 'transaction_app'..."
    $env:MYSQL_PWD = $appPassword

    foreach ($database in $databases) {
        $result = Invoke-MySql -User "transaction_app" -Database $database -Sql "SELECT 'OK';"
        Write-Host "  ${database}: $($result -join ' ')"
    }

    $xaResult = Invoke-MySql -User "transaction_app" -Sql "XA RECOVER;"
    Write-Host "  XA RECOVER (privilege check): $($xaResult -join ' ')"

    Write-Host ""
    Write-Host "MySQL provisioning completed."
    Write-Host "Set DB_PASSWORD to the transaction_app password you chose when running MySQL benchmarks."
} finally {
    Remove-Item Env:\MYSQL_PWD -ErrorAction SilentlyContinue
}

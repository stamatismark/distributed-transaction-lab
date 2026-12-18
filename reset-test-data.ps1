param(
    [ValidateSet("pg", "mysql")]
    [string]$AccountsEngine = "pg",
    [ValidateSet("pg", "mysql")]
    [string]$TransfersEngine = "pg",
    [string]$HostName = "localhost",
    [ValidateRange(1, 65535)][int]$Port = 5432,
    [string]$Username = "transaction_app",
    [string]$AccountsDatabase = "transaction_lab_distributed_test_accounts",
    [string]$TransfersDatabase = "transaction_lab_distributed_test_transfers",
    [string]$MySqlHost = "localhost",
    [ValidateRange(1, 65535)][int]$MySqlPort = 3306,
    [string]$MySqlUsername = "transaction_app",
    [string]$MySqlAccountsDatabase = "transaction_lab_distributed_test_accounts_mysql",
    [string]$MySqlTransfersDatabase = "transaction_lab_distributed_test_transfers_mysql"
)

$ErrorActionPreference = "Stop"

# ==========================================
# LOCATE CLIENT TOOLS
# ==========================================

function Find-Tool {
    param([string]$ToolName, [string]$SearchRoot)

    $command = Get-Command $ToolName -ErrorAction SilentlyContinue
    if ($command) {
        return $command.Source
    }

    $candidates = @(
        Get-ChildItem $SearchRoot -Filter $ToolName -Recurse -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -match "\\bin\\" } |
            Select-Object -ExpandProperty FullName
    )
    if ($candidates.Count -eq 0) {
        throw "$ToolName not found. Install the database server/client or add its bin directory to PATH."
    }
    return $candidates | Select-Object -Last 1
}

$needsPg = ($AccountsEngine -eq "pg") -or ($TransfersEngine -eq "pg")
$needsMySql = ($AccountsEngine -eq "mysql") -or ($TransfersEngine -eq "mysql")

$psql = $null
$mysql = $null
if ($needsPg) { $psql = Find-Tool "psql.exe" "C:\Program Files\PostgreSQL" }
if ($needsMySql) { $mysql = Find-Tool "mysql.exe" "C:\Program Files\MySQL" }

# ==========================================
# NATIVE INVOCATION HELPERS
# ==========================================

# Capture stdout+stderr without letting PowerShell 5.1 turn stderr
# lines into terminating NativeCommandErrors.
function Invoke-PsqlCapture {
    param([string[]]$Arguments)

    $previousEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $output = & $psql @Arguments 2>&1
    } finally {
        $ErrorActionPreference = $previousEap
    }

    $text = ($output | ForEach-Object { [string]$_ })
    return @{ Output = $text; ExitCode = $LASTEXITCODE }
}

function Invoke-MySqlCapture {
    # Runs the mysql client with the SQL fed from a temporary file
    # through stdin (via cmd.exe redirection). The SQL never touches
    # the command line, so no PowerShell argument-quoting behavior
    # can mangle it, and no console codepage can alter it.
    param(
        [Parameter(Mandatory = $true)][string]$Sql,
        [Parameter(Mandatory = $true)][string]$Database
    )

    $tempSql = [System.IO.Path]::GetTempFileName()
    [System.IO.File]::WriteAllText($tempSql, $Sql, [System.Text.Encoding]::ASCII)

    $commandLine = '"' + $mysql + '" -h ' + $MySqlHost + ' -P ' + $MySqlPort +
        ' -u ' + $MySqlUsername + ' -N -B -D "' + $Database + '"' +
        ' < "' + $tempSql + '" 2>&1'

    try {
        $output = cmd /c $commandLine
    } finally {
        Remove-Item $tempSql -ErrorAction SilentlyContinue
    }

    # Drop the harmless client-charset fallback warnings (cp737 etc.).
    $text = ($output | ForEach-Object { [string]$_ }) |
        Where-Object { $_ -notmatch "Unknown OS character set|Switching to the default character set" }
    return @{ Output = $text; ExitCode = $LASTEXITCODE }
}

# ==========================================
# PASSWORD (DB_PASSWORD / PGPASSWORD / MYSQL_PWD)
# ==========================================

# The application user 'transaction_app' is expected to have the
# SAME password on PostgreSQL and MySQL (that is what the benchmark
# profiles assume via ${DB_PASSWORD}).
$passwordSetByScript = $false
if (-not $env:PGPASSWORD -and -not $env:MYSQL_PWD) {
    if ($env:DB_PASSWORD) {
        if ($needsPg) { $env:PGPASSWORD = $env:DB_PASSWORD }
        if ($needsMySql) { $env:MYSQL_PWD = $env:DB_PASSWORD }
    } else {
        $secure = Read-Host "Enter the transaction_app password" -AsSecureString
        $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
        try {
            $value = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)
            if ($needsPg) { $env:PGPASSWORD = $value }
            if ($needsMySql) { $env:MYSQL_PWD = $value }
            $passwordSetByScript = $true
        } finally {
            [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr)
        }
    }
} else {
    if ($needsPg -and $env:PGPASSWORD) { if (-not $env:PGPASSWORD) { $env:PGPASSWORD = $env:DB_PASSWORD } }
    if ($needsMySql -and -not $env:MYSQL_PWD -and $env:DB_PASSWORD) { $env:MYSQL_PWD = $env:DB_PASSWORD }
}

# ==========================================
# RESET SQL
# ==========================================

try {
    # ---------- accounts --------------------------------------------

    if ($AccountsEngine -eq "pg") {

        Write-Host "Resetting accounts database (pg): $AccountsDatabase"

        $arguments = @(
            '-X', '-w', '-v', 'ON_ERROR_STOP=1',
            '-h', $HostName, '-p', "$Port", '-U', $Username,
            '-d', $AccountsDatabase,
            '-c', "DELETE FROM bank_accounts WHERE user_id IN (SELECT id FROM users WHERE email LIKE 'benchmark-%' OR email LIKE 'performance-%')",
            '-c', "DELETE FROM users WHERE email LIKE 'benchmark-%' OR email LIKE 'performance-%'",
            '-c', "VACUUM ANALYZE bank_accounts",
            '-c', "VACUUM ANALYZE users"
        )

        $result = Invoke-PsqlCapture -Arguments $arguments
        if ($result.ExitCode -ne 0) {
            throw "Accounts (pg) reset failed: $($result.Output -join ' ')"
        }
        Write-Host ($result.Output -join ' ')

    } else {

        Write-Host "Resetting accounts database (mysql): $MySqlAccountsDatabase"

        $sql = @"
DELETE FROM bank_accounts WHERE user_id IN (SELECT id FROM users WHERE email LIKE 'benchmark-%' OR email LIKE 'performance-%');
DELETE FROM users WHERE email LIKE 'benchmark-%' OR email LIKE 'performance-%';
ANALYZE TABLE bank_accounts;
ANALYZE TABLE users;
"@

        $result = Invoke-MySqlCapture -Sql $sql -Database $MySqlAccountsDatabase
        if ($result.ExitCode -ne 0) {
            throw "Accounts (mysql) reset failed: $($result.Output -join ' ')"
        }
        Write-Host ($result.Output -join ' ')
    }

    # ---------- transfers -------------------------------------------

    if ($TransfersEngine -eq "pg") {

        Write-Host "Resetting transfers database (pg): $TransfersDatabase"

        $arguments = @(
            '-X', '-w', '-v', 'ON_ERROR_STOP=1',
            '-h', $HostName, '-p', "$Port", '-U', $Username,
            '-d', $TransfersDatabase,
            '-c', "TRUNCATE TABLE transfers"
        )

        $result = Invoke-PsqlCapture -Arguments $arguments
        if ($result.ExitCode -ne 0) {
            throw "Transfers (pg) reset failed: $($result.Output -join ' ')"
        }
        Write-Host ($result.Output -join ' ')

    } else {

        Write-Host "Resetting transfers database (mysql): $MySqlTransfersDatabase"

        $result = Invoke-MySqlCapture -Sql "TRUNCATE TABLE transfers;" -Database $MySqlTransfersDatabase
        if ($result.ExitCode -ne 0) {
            throw "Transfers (mysql) reset failed: $($result.Output -join ' ')"
        }
        Write-Host ($result.Output -join ' ')
    }

    Write-Host "Test data reset completed."
} finally {
    if ($passwordSetByScript) {
        Remove-Item Env:\PGPASSWORD -ErrorAction SilentlyContinue
        Remove-Item Env:\MYSQL_PWD -ErrorAction SilentlyContinue
    }
}

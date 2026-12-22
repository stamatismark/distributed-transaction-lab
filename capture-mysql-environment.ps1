param(
    [string]$HostName = "localhost",
    [ValidateRange(1, 65535)][int]$Port = 3306,
    [string]$Username = "root"
)

$ErrorActionPreference = "Stop"

Set-Location $PSScriptRoot

# ============================================================
# MySQL ENVIRONMENT CAPTURE (run once at the start of a MySQL
# benchmark session). Records server version, durability- and
# XA-relevant variables, and schema dumps of the distributed
# test databases, into benchmarks\environment\environment-mysql-<date>.md.
# Connects as root (it needs global variable access and
# mysqldump rights) and prompts for the root password.
# ============================================================

# ---------- locate tools ------------------------------------------------

function Find-Tool {
    param([string]$ToolName)

    $command = Get-Command $ToolName -ErrorAction SilentlyContinue
    if ($command) {
        return $command.Source
    }

    $candidates = @(
        Get-ChildItem "C:\Program Files\MySQL" -Filter $ToolName -Recurse -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -match "\\bin\\" } |
            Select-Object -ExpandProperty FullName
    )
    if ($candidates.Count -eq 0) {
        throw "$ToolName not found. Install MySQL Server or add its bin directory to PATH."
    }
    return $candidates | Select-Object -Last 1
}

$mysql = Find-Tool "mysql.exe"
$mySqlDump = Find-Tool "mysqldump.exe"

Write-Host "mysql:     $mysql"
Write-Host "mysqldump:  $mySqlDump"

# ---------- helpers ------------------------------------------------------

function Invoke-MySqlCapture {
    # Runs the mysql client with the SQL fed from a temporary file
    # through stdin (via cmd.exe redirection). The SQL never touches
    # the command line, so no PowerShell argument-quoting behavior
    # can mangle it, and no console codepage can alter it.
    param(
        [Parameter(Mandatory = $true)][string]$Sql,
        [string]$Database = ""
    )

    $tempSql = [System.IO.Path]::GetTempFileName()
    [System.IO.File]::WriteAllText($tempSql, $Sql, [System.Text.Encoding]::ASCII)

    $dbArg = ""
    if ($Database) { $dbArg = " -D ""$Database""" }

    $commandLine = '"' + $mysql + '" -h ' + $HostName + ' -P ' + $Port +
        ' -u ' + $Username + ' -N -B' + $dbArg +
        ' < "' + $tempSql + '" 2>&1'

    try {
        $output = cmd /c $commandLine
    } finally {
        Remove-Item $tempSql -ErrorAction SilentlyContinue
    }

    # Drop the harmless client-charset fallback warnings (cp737 etc.).
    $text = ($output | ForEach-Object { [string]$_ }) |
        Where-Object { $_ -notmatch "Unknown OS character set|Switching to the default character set" }
    if ($LASTEXITCODE -ne 0) {
        throw "mysql failed: $($text -join ' ')"
    }
    return $text
}

function Invoke-DumpCapture {
    param([string[]]$Arguments)

    $commandLine = '"' + $mySqlDump + '" ' + ($Arguments -join ' ') + ' 2>&1'
    $output = cmd /c $commandLine

    $text = ($output | ForEach-Object { [string]$_ })
    if ($LASTEXITCODE -ne 0) {
        throw "mysqldump failed: $($text -join ' ')"
    }
    return $text
}

# ---------- password ------------------------------------------------------

$passwordSetByScript = $false
if (-not $env:MYSQL_PWD) {
    $secure = Read-Host "Enter MySQL ROOT password" -AsSecureString
    $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try {
        $env:MYSQL_PWD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)
        $passwordSetByScript = $true
    } finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr)
    }
}

# ---------- collect -------------------------------------------------------

$environmentPath = $null

try {
    $sections = [System.Collections.Generic.List[string]]::new()

    $captureTime = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $sections.Add("# MySQL Benchmark Environment - $captureTime")
    $sections.Add("")
    $sections.Add("Captured by ``capture-mysql-environment.ps1`` (server ${HostName}:${Port}).")

    $toolingCommit = ""
    try {
        $gitResult = cmd /c "git rev-parse --short HEAD 2>&1"
        if ($LASTEXITCODE -eq 0) {
            $toolingCommit = ($gitResult | ForEach-Object { [string]$_ }) -join ""
            $toolingCommit = $toolingCommit.Trim()
        }
    } catch {
        $toolingCommit = ""
    }
    if ($toolingCommit) {
        $sections.Add("")
        $sections.Add("Repository HEAD at capture time: ``$toolingCommit``.")
    }

    $sections.Add("")
    $sections.Add("## Server")
    $version = Invoke-MySqlCapture -Sql "SELECT VERSION();"
    $sections.Add("- Version: $($version -join ' ')")
    $comment = Invoke-MySqlCapture -Sql "SELECT @@version_comment;"
    $sections.Add("- Version comment: $($comment -join ' ')")
    $sections.Add("- Client: $mysql")
    $sections.Add("- Dump client: $mySqlDump")

    $sections.Add("")
    $sections.Add("## Variables (durability / XA relevant)")
    $sections.Add("")
    $sections.Add("| name | value |")
    $sections.Add("|---|---|")

    $variablesSql = "SHOW VARIABLES WHERE Variable_name IN (" +
        "'innodb_flush_log_at_trx_commit', 'sync_binlog', 'log_bin', " +
        "'innodb_buffer_pool_size', 'max_connections', 'transaction_isolation', " +
        "'character_set_server');"
    $variables = Invoke-MySqlCapture -Sql $variablesSql
    foreach ($row in $variables) {
        $parts = ([string]$row) -split "`t"
        if ($parts.Count -ge 2) {
            $sections.Add("| $($parts[0]) | $($parts[1]) |")
        }
    }

    # ---------- schema dumps ---------------------------------------------

    $schemaDirectory = Join-Path $PSScriptRoot "db"
    [void][System.IO.Directory]::CreateDirectory($schemaDirectory)

    $sections.Add("")
    $sections.Add("## Test database schemas")
    $sections.Add("")
    $sections.Add("Schema-only dumps generated by ``mysqldump --no-data``:")

    $databases = @(
        "transaction_lab_distributed_test_accounts_mysql",
        "transaction_lab_distributed_test_transfers_mysql"
    )

    foreach ($database in $databases) {
        $schemaPath = Join-Path $schemaDirectory "schema-mysql-$database.sql"

        $dump = Invoke-DumpCapture -Arguments @(
            "-h", $HostName, "-P", "$Port", "-u", $Username,
            "--no-data", "--skip-comments", "--result-file=$schemaPath",
            $database
        )
        if (-not (Test-Path $schemaPath)) {
            throw "mysqldump produced no file for $database"
        }

        $relativePath = "db\schema-mysql-$database.sql"
        $sections.Add("- ``$relativePath``")
        Write-Host "Schema dumped: $relativePath"
    }

    # ---------- write report ----------------------------------------------

    $benchmarksDirectory = Join-Path $PSScriptRoot "benchmarks\environment"
    [void][System.IO.Directory]::CreateDirectory($benchmarksDirectory)

    $dateStamp = Get-Date -Format "yyyyMMdd"
    $environmentPath = Join-Path $benchmarksDirectory "environment-mysql-$dateStamp.md"

    $utf8 = [System.Text.UTF8Encoding]::new($true)
    $writer = $null
    try {
        $writer = [System.IO.StreamWriter]::new($environmentPath, $false, $utf8)
        foreach ($line in $sections) {
            $writer.WriteLine($line)
        }
    } finally {
        if ($writer) { $writer.Dispose() }
    }

    Write-Host ""
    Write-Host "MySQL environment report saved to: $environmentPath"
} finally {
    if ($passwordSetByScript) { Remove-Item Env:\MYSQL_PWD -ErrorAction SilentlyContinue }
}

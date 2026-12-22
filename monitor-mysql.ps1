param(
    [ValidateRange(1, 3600)][int]$IntervalSeconds = 1,
    [string]$HostName = "localhost",
    [ValidateRange(1, 65535)][int]$Port = 3306,
    [string]$RootUser = "root"
)

$ErrorActionPreference = "Stop"

Set-Location $PSScriptRoot

# ============================================================
# MYSQL MONITOR - the MySQL counterpart of monitor-postgres.ps1
# (used in D5-MYSQL / D5-MIXED diagnostic runs).
#
# Per interval, samples into four CSVs (benchmarks\monitoring\):
#   mysql-activity-<ts>.csv   - benchmark connections (processlist)
#   mysql-lockwaits-<ts>.csv  - waiting/blocking pairs (sys.innodb_lock_waits)
#   mysql-xa-<ts>.csv         - XA RECOVER + running InnoDB transactions
#   mysql-status-<ts>.csv     - global status counters + deltas + mysqld CPU
#
# Connects as ROOT (needs sys schema + XA RECOVER rights), so it
# always prompts for the root password - a leftover MYSQL_PWD
# holding the transaction_app password would just fail auth.
# ============================================================

function Find-Mysql {
    $command = Get-Command mysql.exe -ErrorAction SilentlyContinue
    if ($command) { return $command.Source }
    $candidates = @(
        Get-ChildItem "C:\Program Files\MySQL" -Filter "mysql.exe" -Recurse -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -match "\\bin\\" } |
            Select-Object -ExpandProperty FullName
    )
    if ($candidates.Count -eq 0) {
        throw "mysql.exe not found. Install MySQL Server or add its bin directory to PATH."
    }
    return $candidates | Select-Object -Last 1
}

$mysql = Find-Mysql
Write-Host "mysql client: $mysql"

function Invoke-MySqlCapture {
    param([string]$Sql, [string]$Database = "")

    $dbArg = ""
    if ($Database) { $dbArg = " -D ""$Database""" }

    # Inline-command form: directly-typed mysql invocations parse
    # correctly in every terminal used so far (proven during the
    # 2026-12 sessions), while other passing styles proved fragile.
    $commandLine = '& "' + $mysql + '" -h ' + $HostName + ' -P ' + $Port +
        ' -u ' + $RootUser + ' -N -B' + $dbArg +
        ' -e "' + ($Sql -replace '"', '\"') + '" 2>&1'

    $previousEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $output = Invoke-Expression $commandLine
    } finally {
        $ErrorActionPreference = $previousEap
    }

    $text = ($output | ForEach-Object { [string]$_ }) |
        Where-Object { $_ -notmatch "Unknown OS character set|Switching to the default character set" }
    if ($LASTEXITCODE -ne 0) {
        throw "mysql failed: $($text -join ' ')"
    }
    return $text
}

function ConvertTo-CsvField([string]$value) {
    if ($null -eq $value) { $value = '' }
    return '"' + $value.Replace('"', '""') + '"'
}

# ---------- root password (always prompted) --------------------------

$secure = Read-Host "Enter MySQL ROOT password (monitor needs sys schema + XA RECOVER)" -AsSecureString
$ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
try {
    $env:MYSQL_PWD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)
} finally {
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr)
}

# ---------- output paths ----------------------------------------------

$outputDir = Join-Path -Path (Split-Path -Parent $MyInvocation.MyCommand.Path) -ChildPath 'benchmarks\monitoring'
[void][System.IO.Directory]::CreateDirectory($outputDir)
$runStamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$activityPath = Join-Path $outputDir "mysql-activity-$runStamp.csv"
$lockwaitsPath = Join-Path $outputDir "mysql-lockwaits-$runStamp.csv"
$xaPath = Join-Path $outputDir "mysql-xa-$runStamp.csv"
$statusPath = Join-Path $outputDir "mysql-status-$runStamp.csv"
Write-Host "CSV output: $activityPath"
Write-Host "            $lockwaitsPath"
Write-Host "            $xaPath"
Write-Host "            $statusPath"

# ---------- queries -----------------------------------------------------

$activitySql = "SELECT id, user, db, command, time, state FROM information_schema.processlist WHERE user = 'transaction_app';"

$lockwaitsSql = "SELECT wait_age_secs, waiting_pid, LEFT(REPLACE(waiting_query, CHAR(10), ' '), 200), blocking_pid, LEFT(REPLACE(blocking_query, CHAR(10), ' '), 200) FROM sys.innodb_lock_waits;"

$xaSql = "XA RECOVER;"
$trxSql = "SELECT trx_id, trx_state, TIMESTAMPDIFF(SECOND, trx_started, NOW()), trx_rows_modified, trx_rows_locked FROM information_schema.innodb_trx;"

$statusVariables = @('Com_commit', 'Com_rollback', 'Innodb_row_lock_waits', 'Innodb_row_lock_time', 'Innodb_data_fsyncs', 'Innodb_os_log_fsyncs', 'Innodb_log_writes', 'Threads_running')
$statusSql = "SHOW GLOBAL STATUS WHERE Variable_name IN ('" + ($statusVariables -join "', '") + "');"

# ---------- writers ------------------------------------------------------

$utf8 = [System.Text.UTF8Encoding]::new($true)
$activityWriter = [System.IO.StreamWriter]::new($activityPath, $false, $utf8)
$lockwaitsWriter = [System.IO.StreamWriter]::new($lockwaitsPath, $false, $utf8)
$xaWriter = [System.IO.StreamWriter]::new($xaPath, $false, $utf8)
$statusWriter = [System.IO.StreamWriter]::new($statusPath, $false, $utf8)

$activityWriter.WriteLine('Timestamp;ConnectionId;User;Db;Command;TimeSeconds;State')
$lockwaitsWriter.WriteLine('Timestamp;WaitAgeSeconds;WaitingPid;WaitingQuery;BlockingPid;BlockingQuery')
$xaWriter.WriteLine('Timestamp;Kind;FormatID;GtridLength;BqualLength;XidData;TrxId;TrxState;TrxAgeSeconds;RowsModified;RowsLocked')
$invariant = [System.Globalization.CultureInfo]::InvariantCulture
$statusHeader = @('Timestamp')
foreach ($name in $statusVariables) { $statusHeader += $name }
foreach ($name in $statusVariables) { $statusHeader += "${name}Delta" }
$statusHeader += 'MysqldCpuSeconds'
$statusWriter.WriteLine(($statusHeader -join ';'))

$previousStatus = $null

try {
    Write-Host "MySQL monitor running (interval: $IntervalSeconds second(s)); press Ctrl+C to stop."

    while ($true) {
        $started = Get-Date
        $sampleTime = $started.ToString('yyyy-MM-dd HH:mm:ss.fff')

        # ---------- activity ---------------------------------------------

        foreach ($row in (Invoke-MySqlCapture -Sql $activitySql)) {
            $fields = ([string]$row) -split "`t"
            if ($fields.Count -lt 6) { continue }
            $values = @($sampleTime, $fields[0], $fields[1], $fields[2], $fields[3], $fields[4], $fields[5])
            $activityWriter.WriteLine((($values | ForEach-Object { ConvertTo-CsvField $_ }) -join ';'))
        }

        # ---------- lock waits -------------------------------------------

        foreach ($row in (Invoke-MySqlCapture -Sql $lockwaitsSql)) {
            $fields = ([string]$row) -split "`t"
            if ($fields.Count -lt 5) { continue }
            $values = @($sampleTime, $fields[0], $fields[1], $fields[2], $fields[3], $fields[4])
            $lockwaitsWriter.WriteLine((($values | ForEach-Object { ConvertTo-CsvField $_ }) -join ';'))
        }

        # ---------- XA + running transactions ----------------------------

        foreach ($row in (Invoke-MySqlCapture -Sql $xaSql)) {
            $fields = ([string]$row) -split "`t"
            if ($fields.Count -lt 4) { continue }
            $values = @($sampleTime, 'XA_PREPARED', $fields[0], $fields[1], $fields[2], $fields[3], '', '', '', '', '')
            $xaWriter.WriteLine((($values | ForEach-Object { ConvertTo-CsvField $_ }) -join ';'))
        }

        foreach ($row in (Invoke-MySqlCapture -Sql $trxSql)) {
            $fields = ([string]$row) -split "`t"
            if ($fields.Count -lt 5) { continue }
            $values = @($sampleTime, 'INNODB_TRX', '', '', '', '', $fields[0], $fields[1], $fields[2], $fields[3], $fields[4])
            $xaWriter.WriteLine((($values | ForEach-Object { ConvertTo-CsvField $_ }) -join ';'))
        }

        # ---------- global status + mysqld CPU ---------------------------

        $statusValues = @{}
        foreach ($row in (Invoke-MySqlCapture -Sql $statusSql)) {
            $parts = ([string]$row) -split "`t"
            if ($parts.Count -ge 2) { $statusValues[$parts[0]] = $parts[1] }
        }

        $mysqld = Get-Process -Name mysqld -ErrorAction SilentlyContinue
        $cpuSum = 0.0
        foreach ($p in $mysqld) { if ($p.CPU) { $cpuSum += $p.CPU } }

        $rowValues = [System.Collections.Generic.List[string]]::new()
        $rowValues.Add($sampleTime)

        # Cumulative values first (in header order), then all deltas
        # (in header order), then the CPU total.
        foreach ($name in $statusVariables) {
            $current = $statusValues[$name]
            if ($null -eq $current) { $current = '' }
            $rowValues.Add([string]$current)
        }

        $deltas = [ordered]@{}
        foreach ($name in $statusVariables) {
            $current = $statusValues[$name]
            if ($null -eq $current) { $current = '' }
            $delta = ''
            if ($null -ne $script:previousStatus -and "$current" -ne '' -and "$($script:previousStatus[$name])" -ne '') {
                $delta = ([long]$current - [long]$script:previousStatus[$name]).ToString($invariant)
            }
            $deltas[$name] = $delta
            $rowValues.Add([string]$delta)
        }
        $rowValues.Add([math]::Round($cpuSum, 3).ToString($invariant))

        $statusWriter.WriteLine((($rowValues | ForEach-Object { ConvertTo-CsvField $_ }) -join ';'))

        $script:previousStatus = $statusValues

        $activityWriter.Flush(); $lockwaitsWriter.Flush(); $xaWriter.Flush(); $statusWriter.Flush()

        $commitDelta = $deltas['Com_commit']
        $waitDelta = $deltas['Innodb_row_lock_waits']
        Write-Host "[$sampleTime] Com_commit delta: $commitDelta | row_lock_waits delta: $waitDelta | mysqld CPU total: $([math]::Round($cpuSum,0)) s"

        $elapsed = ((Get-Date) - $started).TotalSeconds
        $remaining = $IntervalSeconds - $elapsed
        if ($remaining -gt 0) { Start-Sleep -Milliseconds ([int]($remaining * 1000)) }
    }
} finally {
    $activityWriter.Dispose(); $lockwaitsWriter.Dispose(); $xaWriter.Dispose(); $statusWriter.Dispose()
    Remove-Item Env:\MYSQL_PWD -ErrorAction SilentlyContinue
    Write-Host "Monitoring files: $activityPath ; $lockwaitsPath ; $xaPath ; $statusPath"
}

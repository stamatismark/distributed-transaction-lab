param(
    [ValidateRange(1, 3600)][int]$IntervalSeconds = 1,
    [string]$HostName = "localhost",
    [ValidateRange(1, 65535)][int]$Port = 5432,
    [string]$Username = "postgres",
    [string[]]$Databases = @(
        "transaction_lab_distributed_test_accounts",
        "transaction_lab_distributed_test_transfers"
    )
)

$ErrorActionPreference = "Stop"

$psqlCommand = Get-Command psql.exe -ErrorAction SilentlyContinue
if ($psqlCommand) {
    $psql = $psqlCommand.Source
} else {
    $psqlCandidates = @(
        Get-ChildItem "C:\Program Files\PostgreSQL" -Filter "psql.exe" -Recurse -ErrorAction SilentlyContinue |
            Select-Object -ExpandProperty FullName
    )
    if ($psqlCandidates.Count -eq 0) {
        throw "psql.exe not found. Install PostgreSQL client tools or add PostgreSQL\bin to PATH."
    }
    $psql = $psqlCandidates | Select-Object -Last 1
}

# Resolve paths explicitly and validate them before opening any CSV writer.
$scriptFile = $MyInvocation.MyCommand.Path
if ([string]::IsNullOrWhiteSpace($scriptFile)) {
    throw "Cannot determine the script file path. Run this as a saved .ps1 file."
}
$projectDir = Split-Path -Parent $scriptFile
if ([string]::IsNullOrWhiteSpace($projectDir)) {
    throw "Cannot determine the project directory from: $scriptFile"
}
$outputDir = Join-Path -Path $projectDir -ChildPath 'benchmarks\monitoring'
[void][System.IO.Directory]::CreateDirectory($outputDir)
$runStamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$activityPath = Join-Path -Path $outputDir -ChildPath "postgres-activity-$runStamp.csv"
$blockingPath = Join-Path -Path $outputDir -ChildPath "postgres-blocking-$runStamp.csv"
$preparedPath = Join-Path -Path $outputDir -ChildPath "postgres-prepared-$runStamp.csv"
foreach ($pathValue in @($activityPath, $blockingPath, $preparedPath)) {
    if ([string]::IsNullOrWhiteSpace($pathValue)) {
        throw "CSV output path initialization failed. Project directory: $projectDir"
    }
}
Write-Host "CSV output directory: $outputDir"

# Keep the user's existing PGPASSWORD unchanged; clear only the value entered here.
$passwordSetByScript = $false
if (-not $env:PGPASSWORD) {
    $secure = Read-Host "Enter PostgreSQL password" -AsSecureString
    $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try {
        $env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)
        $passwordSetByScript = $true
    } finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr)
    }
}

# Both result types come from the same pg_stat_activity read.
# Record separator is a tab; COPY emits a tab-delimited data stream.
# We convert that stream to robust semicolon-delimited CSV in PowerShell.
$sql = @'
COPY (
    WITH activity AS MATERIALIZED (
        SELECT
            pid, datname, state, wait_event_type, wait_event,
            query_start, xact_start, query,
            pg_blocking_pids(pid) AS blocking_pids
        FROM pg_stat_activity
        WHERE datname = current_database()
          AND pid <> pg_backend_pid()
    ),
    summary AS (
        SELECT
            'ACTIVITY'::text AS record_type,
            COALESCE(state, 'unknown') AS state,
            COALESCE(wait_event_type, 'none') AS wait_event_type,
            COALESCE(wait_event, 'none') AS wait_event,
            COUNT(*)::text AS connections,
            ''::text AS waiting_pid,
            ''::text AS waiting_query_age_ms,
            ''::text AS waiting_query,
            ''::text AS blocking_pid,
            ''::text AS blocking_state,
            ''::text AS blocking_transaction_age_ms,
            ''::text AS blocking_query
        FROM activity
        GROUP BY state, wait_event_type, wait_event
    ),
    blockers AS (
        SELECT
            'BLOCKING'::text AS record_type,
            COALESCE(a.state, 'unknown') AS state,
            COALESCE(a.wait_event_type, 'none') AS wait_event_type,
            COALESCE(a.wait_event, 'none') AS wait_event,
            ''::text AS connections,
            a.pid::text AS waiting_pid,
            COALESCE(ROUND(EXTRACT(EPOCH FROM (clock_timestamp() - a.query_start))::numeric * 1000, 2)::text, '') AS waiting_query_age_ms,
            LEFT(COALESCE(a.query, ''), 500) AS waiting_query,
            blocker.pid::text AS blocking_pid,
            COALESCE(b.state, 'unknown') AS blocking_state,
            COALESCE(ROUND(EXTRACT(EPOCH FROM (clock_timestamp() - b.xact_start))::numeric * 1000, 2)::text, '') AS blocking_transaction_age_ms,
            LEFT(COALESCE(b.query, ''), 500) AS blocking_query
        FROM activity a
        CROSS JOIN LATERAL unnest(a.blocking_pids) AS blocker(pid)
        LEFT JOIN pg_stat_activity b ON b.pid = blocker.pid
    )
    SELECT * FROM summary
    UNION ALL
    SELECT * FROM blockers
) TO STDOUT WITH (FORMAT csv, DELIMITER E'\t', HEADER false);
'@

# psql CSV uses double quotes and handles embedded newlines and delimiters.
# PostgreSQL queries can include newlines. Normalize query strings in SQL so
# each record remains one physical line for straightforward parsing.
$sql = $sql.Replace("LEFT(COALESCE(a.query, ''), 500)", "LEFT(regexp_replace(COALESCE(a.query, ''), E'[\\r\\n\\t]+', ' ', 'g'), 500)")
$sql = $sql.Replace("LEFT(COALESCE(b.query, ''), 500)", "LEFT(regexp_replace(COALESCE(b.query, ''), E'[\\r\\n\\t]+', ' ', 'g'), 500)")

# Prepared transactions are sampled separately from activity/blocking.
# PostgreSQL pg_prepared_xacts is cluster-wide, so filter to the current DB.
$preparedSql = @'
COPY (
    SELECT
        gid,
        database,
        owner,
        to_char(prepared AT TIME ZONE 'UTC', 'YYYY-MM-DD') || 'T' ||
            to_char(prepared AT TIME ZONE 'UTC', 'HH24:MI:SS.MS') AS prepared_utc,
        ROUND(EXTRACT(EPOCH FROM (clock_timestamp() - prepared))::numeric * 1000, 2)::text AS prepared_age_ms
    FROM pg_prepared_xacts
    WHERE database = current_database()
    ORDER BY prepared
) TO STDOUT WITH (FORMAT csv, DELIMITER E'\t', HEADER false);
'@

function Convert-ToCsvField([string]$value) {
    if ($null -eq $value) { $value = '' }
    return '"' + $value.Replace('"', '""') + '"'
}

function Parse-TabCsvLine([string]$line) {
    # CSV parser with a tab delimiter; supports escaped double quotes.
    $fields = [System.Collections.Generic.List[string]]::new()
    $current = [System.Text.StringBuilder]::new()
    $inQuotes = $false
    for ($i = 0; $i -lt $line.Length; $i++) {
        $ch = $line[$i]
        if ($ch -eq '"') {
            if ($inQuotes -and ($i + 1) -lt $line.Length -and $line[$i + 1] -eq '"') {
                [void]$current.Append('"')
                $i++
            } else {
                $inQuotes = -not $inQuotes
            }
        } elseif ($ch -eq "`t" -and -not $inQuotes) {
            $fields.Add($current.ToString())
            [void]$current.Clear()
        } else {
            [void]$current.Append($ch)
        }
    }
    $fields.Add($current.ToString())
    return ,$fields.ToArray()
}

$activityWriter = $null
$blockingWriter = $null
$preparedWriter = $null
try {
    $utf8 = [System.Text.UTF8Encoding]::new($true)
    $activityWriter = [System.IO.StreamWriter]::new($activityPath, $false, $utf8)
    $blockingWriter = [System.IO.StreamWriter]::new($blockingPath, $false, $utf8)
    $preparedWriter = [System.IO.StreamWriter]::new($preparedPath, $false, $utf8)

    $activityWriter.WriteLine('Timestamp;Database;State;WaitEventType;WaitEvent;Connections')
    $blockingWriter.WriteLine('Timestamp;Database;WaitingPID;WaitingState;WaitEventType;WaitEvent;WaitingQueryAgeMs;WaitingQuery;BlockingPID;BlockingState;BlockingTransactionAgeMs;BlockingQuery')
    $preparedWriter.WriteLine('Timestamp;Database;GID;Owner;PreparedUTC;PreparedAgeMs')
    $activityWriter.Flush()
    $blockingWriter.Flush()
    $preparedWriter.Flush()

    Write-Host "PostgreSQL monitor running (interval: $IntervalSeconds second(s))."
    Write-Host "Activity: $activityPath"
    Write-Host "Blocking: $blockingPath"
    Write-Host "Prepared: $preparedPath"
    Write-Host "Press Ctrl+C to stop."

    while ($true) {
        $started = Get-Date
        $sampleTime = $started.ToString('yyyy-MM-dd HH:mm:ss.fff')
        $activityCount = 0
        $blockingCount = 0
        $preparedCount = 0
        $zeroPidCount = 0

        foreach ($database in $Databases) {
            $arguments = @('-X', '-w', '-v', 'ON_ERROR_STOP=1', '-h', $HostName, '-p', "$Port", '-U', $Username, '-d', $database, '-c', $sql)
            $output = & $psql @arguments 2>&1
            if ($LASTEXITCODE -ne 0) {
                Write-Warning "PostgreSQL query failed for ${database}: $($output -join ' ')"
                continue
            }

            foreach ($line in $output) {
                $line = [string]$line
                if ([string]::IsNullOrWhiteSpace($line)) { continue }
                $fields = Parse-TabCsvLine $line
                if ($fields.Count -ne 12) {
                    Write-Warning "Unexpected CSV row from ${database}: $line"
                    continue
                }

                if ($fields[0] -eq 'ACTIVITY') {
                    $values = @($sampleTime, $database, $fields[1], $fields[2], $fields[3], $fields[4])
                    $activityWriter.WriteLine((($values | ForEach-Object { Convert-ToCsvField $_ }) -join ';'))
                    $activityCount++
                } elseif ($fields[0] -eq 'BLOCKING') {
                    $values = @($sampleTime, $database, $fields[5], $fields[1], $fields[2], $fields[3], $fields[6], $fields[7], $fields[8], $fields[9], $fields[10], $fields[11])
                    $blockingWriter.WriteLine((($values | ForEach-Object { Convert-ToCsvField $_ }) -join ';'))
                    $blockingCount++
                    if ($fields[8] -eq '0') { $zeroPidCount++ }
                    Write-Host "[BLOCKING] $database waiting=$($fields[5]) blocker=$($fields[8]) event=$($fields[3])" -ForegroundColor Yellow
                }
            }

            # A separate, close-in-time snapshot of prepared XA transactions.
            $preparedArgs = @('-X', '-w', '-v', 'ON_ERROR_STOP=1', '-h', $HostName, '-p', "$Port", '-U', $Username, '-d', $database, '-c', $preparedSql)
            $preparedOutput = & $psql @preparedArgs 2>&1
            if ($LASTEXITCODE -ne 0) {
                Write-Warning "Prepared transaction query failed for ${database}: $($preparedOutput -join ' ')"
            } else {
                foreach ($preparedLine in $preparedOutput) {
                    $preparedLine = [string]$preparedLine
                    if ([string]::IsNullOrWhiteSpace($preparedLine)) { continue }
                    $preparedFields = Parse-TabCsvLine $preparedLine
                    if ($preparedFields.Count -ne 5) {
                        Write-Warning "Unexpected prepared row from ${database}: $preparedLine"
                        continue
                    }
                    $values = @($sampleTime, $preparedFields[1], $preparedFields[0], $preparedFields[2], $preparedFields[3], $preparedFields[4])
                    $preparedWriter.WriteLine((($values | ForEach-Object { Convert-ToCsvField $_ }) -join ';'))
                    $preparedCount++
                }
            }
        }

        $activityWriter.Flush()
        $blockingWriter.Flush()
        $preparedWriter.Flush()
        Write-Host "[$sampleTime] activity rows: $activityCount | blocking rows: $blockingCount | blocker PID 0: $zeroPidCount | prepared rows: $preparedCount"

        $elapsed = ((Get-Date) - $started).TotalSeconds
        $remaining = $IntervalSeconds - $elapsed
        if ($remaining -gt 0) { Start-Sleep -Milliseconds ([int]($remaining * 1000)) }
    }
} finally {
    if ($activityWriter) { $activityWriter.Dispose() }
    if ($blockingWriter) { $blockingWriter.Dispose() }
    if ($preparedWriter) { $preparedWriter.Dispose() }
    if ($passwordSetByScript) { Remove-Item Env:\PGPASSWORD -ErrorAction SilentlyContinue }
    Write-Host "Monitoring files: $activityPath ; $blockingPath ; $preparedPath"
}

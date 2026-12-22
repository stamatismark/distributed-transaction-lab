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

# ==========================================
# VALIDATE PARAMETERS
# ==========================================

foreach ($database in $Databases) {
    if ($database -notmatch '^[A-Za-z0-9_]+$') {
        throw "Database name must be alphanumeric/underscore: $database"
    }
}

# ==========================================
# LOCATE PSQL
# ==========================================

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

# ==========================================
# OUTPUT PATH
# ==========================================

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
$statsPath = Join-Path -Path $outputDir -ChildPath "pgstats-$runStamp.csv"
if ([string]::IsNullOrWhiteSpace($statsPath)) {
    throw "CSV output path initialization failed. Project directory: $projectDir"
}
Write-Host "CSV output: $statsPath"

# ==========================================
# PASSWORD
# ==========================================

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

# ==========================================
# NATIVE INVOCATION HELPER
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

# ==========================================
# QUERIES
# ==========================================

# Per-database transaction and block statistics (cluster-wide view,
# filtered to the configured databases).
$databaseList = ($Databases | ForEach-Object { "'$_'" }) -join ', '
$statsQuery = @"
SELECT datname, xact_commit, xact_rollback, blks_read, blks_hit, deadlocks
FROM pg_stat_database
WHERE datname IN ($databaseList)
ORDER BY datname;
"@

# WAL statistics (cluster-wide, PostgreSQL 14+).
$walQuery = @"
SELECT wal_records, wal_bytes, wal_buffers_full, wal_write, wal_sync, wal_write_time, wal_sync_time
FROM pg_stat_wal;
"@

# ==========================================
# COLUMN LAYOUT
# ==========================================

# Short alias per database (last underscore segment, de-duplicated).
$aliases = @{}
$aliasIndex = 0
foreach ($database in $Databases) {
    $alias = ($database -split '_')[-1]
    if ($aliases.ContainsValue($alias)) {
        $alias = "db$($aliasIndex + 1)"
    }
    $aliases[$database] = $alias
    $aliasIndex++
}

$dbMetricNames = @('XactCommit', 'XactRollback', 'BlksRead', 'BlksHit', 'Deadlocks')
$walMetricNames = @('WalRecords', 'WalBytes', 'WalBuffersFull', 'WalWrite', 'WalSync', 'WalWriteTime', 'WalSyncTime')

$cumulativeColumns = @()
foreach ($database in $Databases) {
    foreach ($metric in $dbMetricNames) {
        $cumulativeColumns += "$($aliases[$database])$metric"
    }
}
foreach ($metric in $walMetricNames) {
    $cumulativeColumns += $metric
}
$cumulativeColumns += 'PostgresCpuSeconds'
$cumulativeColumns += 'PostgresProcessCount'

$deltaColumns = @()
foreach ($column in ($cumulativeColumns | Select-Object -First ($cumulativeColumns.Count - 1))) {
    $deltaColumns += "${column}Delta"
}

$csvHeader = (@('Timestamp') + $cumulativeColumns + $deltaColumns) -join ';'

function Convert-ToCsvField([string]$value) {
    if ($null -eq $value) { $value = '' }
    return '"' + $value.Replace('"', '""') + '"'
}

# ==========================================
# SAMPLING LOOP
# ==========================================

$writer = $null
$walSupported = $true
try {
    $utf8 = [System.Text.UTF8Encoding]::new($true)
    $writer = [System.IO.StreamWriter]::new($statsPath, $false, $utf8)
    $writer.WriteLine($csvHeader)
    $writer.Flush()

    Write-Host "pg_stat collector running (interval: $IntervalSeconds second(s)); databases: $($Databases -join ', ')"
    Write-Host "Press Ctrl+C to stop."

    while ($true) {
        $started = Get-Date
        $sampleTime = $started.ToString('yyyy-MM-dd HH:mm:ss.fff')

        $cumulative = [ordered]@{}
        foreach ($column in $cumulativeColumns) {
            $cumulative[$column] = $null
        }

        # --- pg_stat_database -------------------------------------

        $statsArguments = @(
            '-X', '-w', '-v', 'ON_ERROR_STOP=1',
            '-h', $HostName, '-p', "$Port", '-U', $Username,
            '-d', $Databases[0], '-t', '-A', '-F', '|',
            '-c', $statsQuery
        )

        $statsResult = Invoke-PsqlCapture -Arguments $statsArguments
        if ($statsResult.ExitCode -ne 0) {
            Write-Warning "pg_stat_database query failed: $($statsResult.Output -join ' ')"
        } else {
            foreach ($row in $statsResult.Output) {
                $row = [string]$row
                if ([string]::IsNullOrWhiteSpace($row)) { continue }
                $fields = $row -split '\|'
                if ($fields.Count -lt 6) { continue }

                $databaseName = $fields[0]
                if (-not $aliases.ContainsKey($databaseName)) { continue }

                $values = @($fields[1..5])
                for ($i = 0; $i -lt $dbMetricNames.Count; $i++) {
                    $cumulative["$($aliases[$databaseName])$($dbMetricNames[$i])"] = $values[$i]
                }
            }
        }

        # --- pg_stat_wal ------------------------------------------

        if ($walSupported) {
            $walArguments = @(
                '-X', '-w', '-v', 'ON_ERROR_STOP=1',
                '-h', $HostName, '-p', "$Port", '-U', $Username,
                '-d', $Databases[0], '-t', '-A', '-F', '|',
                '-c', $walQuery
            )

            $walResult = Invoke-PsqlCapture -Arguments $walArguments
            if ($walResult.ExitCode -ne 0) {
                Write-Warning "pg_stat_wal query failed (disabling WAL sampling for this session): $($walResult.Output -join ' ')"
                $walSupported = $false
            } else {
                foreach ($row in $walResult.Output) {
                    $row = [string]$row
                    if ([string]::IsNullOrWhiteSpace($row)) { continue }
                    $fields = $row -split '\|'
                    if ($fields.Count -lt 7) { continue }

                    for ($i = 0; $i -lt $walMetricNames.Count; $i++) {
                        $cumulative[$walMetricNames[$i]] = $fields[$i]
                    }
                }
            }
        }

        # --- PostgreSQL process CPU -------------------------------

        $postgresProcesses = @(Get-Process -Name postgres -ErrorAction SilentlyContinue)
        $cumulative['PostgresProcessCount'] = "$($postgresProcesses.Count)"
        $cpuSum = 0.0
        foreach ($process in $postgresProcesses) {
            if ($process.CPU) { $cpuSum += $process.CPU }
        }
        $invariant = [System.Globalization.CultureInfo]::InvariantCulture
        $cumulative['PostgresCpuSeconds'] = [math]::Round($cpuSum, 3).ToString($invariant)

        # --- deltas -----------------------------------------------

        $deltas = [ordered]@{}
        if ($null -ne $script:previousSample) {
            foreach ($column in $deltaColumns) {
                $baseColumn = $column -replace 'Delta$', ''
                $currentValue = $cumulative[$baseColumn]
                $previousValue = $script:previousSample[$baseColumn]
                if ($null -ne $currentValue -and $null -ne $previousValue -and
                    "$currentValue" -ne '' -and "$previousValue" -ne '') {
                    $difference = [double]::Parse($currentValue, $invariant) -
                        [double]::Parse($previousValue, $invariant)
                    $deltas[$column] = [math]::Round($difference, 3).ToString($invariant)
                } else {
                    $deltas[$column] = ''
                }
            }
        } else {
            foreach ($column in $deltaColumns) {
                $deltas[$column] = ''
            }
        }

        # --- emit row ---------------------------------------------

        $rowValues = [System.Collections.Generic.List[string]]::new()
        $rowValues.Add($sampleTime)
        foreach ($column in $cumulativeColumns) {
            $rowValues.Add([string]$cumulative[$column])
        }
        foreach ($column in $deltaColumns) {
            $rowValues.Add([string]$deltas[$column])
        }

        $writer.WriteLine((($rowValues | ForEach-Object { Convert-ToCsvField $_ }) -join ';'))
        $writer.Flush()

        $script:previousSample = $cumulative

        $accountsAlias = $aliases[$Databases[0]]
        Write-Host "[$sampleTime] ${accountsAlias}XactCommit=$($cumulative["$($accountsAlias)XactCommit"]) (delta $($deltas["$($accountsAlias)XactCommitDelta"])) | walRecords=$($cumulative['WalRecords']) (delta $($deltas['WalRecordsDelta'])) | pgCPU=$($cumulative['PostgresCpuSeconds']) s"

        $elapsed = ((Get-Date) - $started).TotalSeconds
        $remaining = $IntervalSeconds - $elapsed
        if ($remaining -gt 0) { Start-Sleep -Milliseconds ([int]($remaining * 1000)) }
    }
} finally {
    if ($writer) { $writer.Dispose() }
    if ($passwordSetByScript) { Remove-Item Env:\PGPASSWORD -ErrorAction SilentlyContinue }
    Write-Host "pgstats file: $statsPath"
}

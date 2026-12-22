
param(
    [int[]]$Threads = @(2, 8, 16, 32, 64),
    [int]$Repetitions = 3,
    [int]$Transfers = 50000,
    [int]$Warmup = 2000,
    [int]$PoolSize = 20,
    [int]$Accounts = 100,
    [ValidateSet("ring", "random")]
    [string]$Pattern = "ring",
    [switch]$ResetBetweenRuns,
    [string[]]$Modes = @("single", "distributed")
)

$ErrorActionPreference = "Stop"

Set-Location $PSScriptRoot

# ==========================================
# VALIDATE PARAMETERS
# ==========================================

if ($Threads.Count -eq 0) {
    throw "At least one thread count is required."
}

foreach ($threadCount in $Threads) {
    if ($threadCount -le 0) {
        throw "Thread counts must be positive."
    }
}

if ($Repetitions -le 0) {
    throw "Repetitions must be greater than zero."
}

if ($Transfers -le 0) {
    throw "Transfers must be greater than zero."
}

if ($Warmup -lt 0) {
    throw "Warmup cannot be negative."
}

if ($PoolSize -le 0) {
    throw "PoolSize must be greater than zero."
}

if ($Accounts -lt 2) {
    throw "Accounts must be at least 2."
}

if ($Modes.Count -eq 0) {
    throw "At least one mode is required."
}

foreach ($mode in $Modes) {
    if ($mode -notin @("single", "distributed", "single-mysql", "distributed-mysql", "distributed-mixed")) {
        throw "Unsupported mode: $mode"
    }
}

# Reset requires the application database password. Fail fast, before any
# benchmark time is invested, when it is missing.
$distributedModesPresent = @($Modes | Where-Object { $_ -like "distributed*" })
if ($ResetBetweenRuns -and $distributedModesPresent.Count -gt 0 -and
    -not $env:DB_PASSWORD -and -not $env:PGPASSWORD -and -not $env:MYSQL_PWD) {
    throw "DB_PASSWORD (or PGPASSWORD/MYSQL_PWD) must be set to use -ResetBetweenRuns with distributed modes."
}

if ($ResetBetweenRuns -and $distributedModesPresent.Count -eq 0) {
    Write-Host "Note: -ResetBetweenRuns has no effect in single modes (ddl-auto=create-drop self-cleans)."
}

if (-not (Test-Path ".\mvnw.cmd")) {
    throw "Maven wrapper mvnw.cmd was not found."
}

# ==========================================
# OUTPUT DIRECTORY
# ==========================================

$benchmarkDirectory = Join-Path $PSScriptRoot "benchmarks\results"

New-Item -ItemType Directory `
    -Path $benchmarkDirectory `
    -Force | Out-Null

$timestamp = Get-Date -Format "yyyyMMdd-HHmmss"

$csvPath = Join-Path `
    $benchmarkDirectory `
    "benchmark-results-$timestamp.csv"

$summaryPath = Join-Path `
    $benchmarkDirectory `
    "benchmark-summary-$timestamp.csv"

$results = @()

# ==========================================
# MAVEN TEST CLASS
# ==========================================

$testClass = "TransferPerformanceBenchmark"

# ==========================================
# METRIC PARSING
# ==========================================

function Convert-Metric {
    param(
        [string]$Value
    )

    $normalized = $Value.Trim().Replace(",", ".")

    return [double]::Parse(
        $normalized,
        [System.Globalization.CultureInfo]::InvariantCulture
    )
}

function Get-Metric {
    param(
        [string]$Output,
        [string]$Pattern
    )

    $match = [regex]::Match($Output, $Pattern)

    if (-not $match.Success) {
        throw "Metric not found: $Pattern"
    }

    return Convert-Metric $match.Groups[1].Value
}

# ==========================================
# BENCHMARK CONFIGURATION
# ==========================================

$totalRuns = $Modes.Count * $Threads.Count * $Repetitions
$currentRun = 0

Write-Host ""
Write-Host "=========================================="
Write-Host "DISTRIBUTED TRANSACTION LAB - BENCHMARKS"
Write-Host "=========================================="
Write-Host "Modes: $($Modes -join ', ')"
Write-Host "Threads: $($Threads -join ', ')"
Write-Host "Repetitions: $Repetitions"
Write-Host "Transfers: $Transfers"
Write-Host "Warm-up: $Warmup"
Write-Host "Accounts: $Accounts"
Write-Host "Expected pool size: $PoolSize"
Write-Host "Access pattern: $Pattern"
Write-Host "Reset between runs: $($ResetBetweenRuns.IsPresent)"
Write-Host "Total runs: $totalRuns"
Write-Host "=========================================="

# ==========================================
# EXECUTE BENCHMARKS
# ==========================================

foreach ($mode in $Modes) {

    foreach ($threadCount in $Threads) {

        for ($run = 1; $run -le $Repetitions; $run++) {

            $currentRun++

            Write-Host ""
            Write-Host "=========================================="
            Write-Host "RUN $currentRun / $totalRuns"
            Write-Host "Mode: $mode"
            Write-Host "Threads: $threadCount"
            Write-Host "Accounts: $Accounts"
            Write-Host "Pool size: $PoolSize"
            Write-Host "Access pattern: $Pattern"
            Write-Host "Repetition: $run / $Repetitions"
            Write-Host "=========================================="

            # ==========================================
            # LOG FILE
            # ==========================================

            $logName = "$timestamp-$mode-t$threadCount-a$Accounts-p$PoolSize-r$run.log"

            $logPath = Join-Path `
                $benchmarkDirectory `
                $logName

            # ==========================================
            # RESET TEST DATA (distributed modes only)
            # ==========================================

            if ($ResetBetweenRuns -and $mode -like "distributed*") {
                Write-Host ""
                Write-Host "Resetting distributed test data before this run..."

                $resetArguments = @{}
                if ($mode -eq "distributed-mysql") {
                    $resetArguments = @{ AccountsEngine = "mysql"; TransfersEngine = "mysql" }
                } elseif ($mode -eq "distributed-mixed") {
                    $resetArguments = @{ AccountsEngine = "mysql"; TransfersEngine = "pg" }
                }

                try {
                    & (Join-Path $PSScriptRoot "reset-test-data.ps1") @resetArguments
                } catch {
                    throw "Test data reset failed before run $run (mode=$mode, threads=$threadCount): $($_.Exception.Message)"
                }
            }

            # ==========================================
            # MAVEN ARGUMENTS
            # ==========================================

            $mavenArgs = @(
                "test",
                "-Dtest=$testClass",
                "-Dbenchmark.threads=$threadCount",
                "-Dbenchmark.transfers=$Transfers",
                "-Dbenchmark.warmup=$Warmup",
                "-Dbenchmark.accounts=$Accounts",
                "-Dbenchmark.pool-size=$PoolSize",
                "-Dbenchmark.pattern=$Pattern"
            )

            switch ($mode) {

                "distributed" {
                    $mavenArgs += "-Pdistributed"
                    $mavenArgs += "-Dspring.profiles.active=distributed,distributed-test"
                }

                "distributed-mysql" {
                    $mavenArgs += "-Pdistributed"
                    $mavenArgs += "-Dspring.profiles.active=distributed,mysql-distributed-test"
                }

                "distributed-mixed" {
                    $mavenArgs += "-Pdistributed"
                    $mavenArgs += "-Dspring.profiles.active=distributed,mixed-distributed-test"
                }

                "single" {
                    $mavenArgs += "-Dspring.profiles.active=test"
                }

                "single-mysql" {
                    $mavenArgs += "-Dspring.profiles.active=mysql-test"
                }
            }

            # ==========================================
            # RUN MAVEN
            # ==========================================

            $outputLines = & .\mvnw.cmd @mavenArgs 2>&1

            $exitCode = $LASTEXITCODE

            $output = $outputLines | Out-String

            $output | Out-File `
                -FilePath $logPath `
                -Encoding UTF8

            if ($exitCode -ne 0) {
                Write-Host $output

                throw "Benchmark failed: mode=$mode, threads=$threadCount, accounts=$Accounts, run=$run. Log: $logPath"
            }

            # ==========================================
            # EXTRACT AND VALIDATE METRICS
            # ==========================================

            try {

                $throughput = Get-Metric $output `
                    'Throughput:\s*([\d,.]+)\s*TPS'

                $averageLatency = Get-Metric $output `
                    'Average latency:\s*([\d,.]+)\s*ms'

                $p50 = Get-Metric $output `
                    'P50 latency:\s*([\d,.]+)\s*ms'

                $p95 = Get-Metric $output `
                    'P95 latency:\s*([\d,.]+)\s*ms'

                $p99 = Get-Metric $output `
                    'P99 latency:\s*([\d,.]+)\s*ms'

                $duration = Get-Metric $output `
                    'Duration:\s*([\d,.]+)\s*s'

                $attempts = [int](Get-Metric $output `
                    'Attempts:\s*(\d+)')

                $successful = [int](Get-Metric $output `
                    'Successful:\s*(\d+)')

                $failed = [int](Get-Metric $output `
                    'Failed:\s*(\d+)')

                # ==========================================
                # CORRECTNESS VALIDATION
                # ==========================================

                if (
                    ($attempts -ne $Transfers) -or
                    (($successful + $failed) -ne $attempts) -or
                    ($failed -ne 0) -or
                    ($successful -ne $Transfers) -or
                    ($output -notmatch 'Balance consistency:\s*VERIFIED')
                ) {
                    throw "Benchmark correctness validation failed."
                }

                # ==========================================
                # SAVE RESULT
                # ==========================================

                $result = [PSCustomObject]@{
                    Timestamp        = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
                    Mode             = $mode
                    Run              = $run
                    Threads          = $threadCount
                    Accounts         = $Accounts
                    PoolSize         = $PoolSize
                    Pattern          = $Pattern
                    Attempts         = $attempts
                    Successful       = $successful
                    Failed           = $failed
                    DurationSeconds  = $duration
                    ThroughputTPS    = $throughput
                    AverageLatencyMs = $averageLatency
                    P50LatencyMs     = $p50
                    P95LatencyMs     = $p95
                    P99LatencyMs     = $p99
                    LogFile          = $logName
                }

                $results += $result

                # Save after every successful run
                $results | Export-Csv `
                    -Path $csvPath `
                    -NoTypeInformation `
                    -Encoding UTF8 `
                    -Delimiter ";"

                Write-Host ""
                Write-Host "RUN COMPLETED SUCCESSFULLY"
                Write-Host "Throughput: $throughput TPS"
                Write-Host "Average latency: $averageLatency ms"
                Write-Host "P95 latency: $p95 ms"
                Write-Host "P99 latency: $p99 ms"
                Write-Host "Failed: $failed"

            } catch {

                Write-Host $output

                throw "Could not validate benchmark metrics. Log: $logPath. $($_.Exception.Message)"
            }
        }
    }
}

# ==========================================
# ALL RUNS COMPLETED
# ==========================================

Write-Host ""
Write-Host "=========================================="
Write-Host "ALL BENCHMARKS COMPLETED"
Write-Host "=========================================="

$results |
    Format-Table Mode, Run, Threads, Accounts, PoolSize, ThroughputTPS, AverageLatencyMs, P95LatencyMs, P99LatencyMs, Failed -AutoSize

Write-Host ""
Write-Host "Results saved to: $csvPath"

# ==========================================
# CALCULATE AVERAGES
# ==========================================

$summary = $results |
    Group-Object Mode, Threads, Accounts, PoolSize, Pattern |
    ForEach-Object {

        $group = $_.Group

        [PSCustomObject]@{
            Mode = $group[0].Mode
            Threads = $group[0].Threads
            Accounts = $group[0].Accounts
            PoolSize = $group[0].PoolSize
            Pattern = $group[0].Pattern
            Runs = $group.Count

            AverageTPS = [math]::Round(
                ($group | Measure-Object ThroughputTPS -Average).Average, 2
            )

            AverageLatencyMs = [math]::Round(
                ($group | Measure-Object AverageLatencyMs -Average).Average, 2
            )

            AverageP95Ms = [math]::Round(
                ($group | Measure-Object P95LatencyMs -Average).Average, 2
            )

            AverageP99Ms = [math]::Round(
                ($group | Measure-Object P99LatencyMs -Average).Average, 2
            )
        }
    }

# ==========================================
# EXPORT SUMMARY
# ==========================================

$summary | Export-Csv `
    -Path $summaryPath `
    -NoTypeInformation `
    -Encoding UTF8 `
    -Delimiter ";"

Write-Host ""
Write-Host "===== AVERAGE RESULTS ====="

$summary | Format-Table -AutoSize

Write-Host ""
Write-Host "Summary saved to: $summaryPath"

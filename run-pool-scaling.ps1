
$poolSizes = @(10, 20, 40)
$repetitions = 5
$threads = 32

$results = @()

foreach ($pool in $poolSizes) {

    for ($run = 1; $run -le $repetitions; $run++) {

        Write-Host "Running: Pool=$pool, Run=$run/$repetitions"

        $output = & .\mvnw.cmd test `
            "-Dtest=TransferPerformanceTest" `
            "-Dbenchmark.threads=$threads" `
            "-Dbenchmark.pool-size=$pool" 2>&1 |
            Out-String

        if ($LASTEXITCODE -ne 0) {
            Write-Host $output
            throw "Benchmark failed: Pool=$pool, Run=$run"
        }

        # Extract configured connection pool size
        $configuredPool = [regex]::Match(
            $output,
            'Configured pool size:\s*(\d+)'
        )

        # Extract throughput and average latency
        $tps = [regex]::Match(
            $output,
            'Throughput:\s*([\d,.]+)\s*TPS'
        )

        $latency = [regex]::Match(
            $output,
            'Average latency:\s*([\d,.]+)\s*ms'
        )

        # Extract latency percentiles
        $p50 = [regex]::Match(
            $output,
            'P50 latency:\s*([\d,.]+)\s*ms'
        )

        $p95 = [regex]::Match(
            $output,
            'P95 latency:\s*([\d,.]+)\s*ms'
        )

        $p99 = [regex]::Match(
            $output,
            'P99 latency:\s*([\d,.]+)\s*ms'
        )

        # Extract transaction counts
        $successful = [regex]::Match(
            $output,
            'Successful:\s*(\d+)'
        )

        $failed = [regex]::Match(
            $output,
            'Failed:\s*(\d+)'
        )

        # Validate all extracted metrics
        if (
            -not $configuredPool.Success -or
            -not $tps.Success -or
            -not $latency.Success -or
            -not $p50.Success -or
            -not $p95.Success -or
            -not $p99.Success -or
            -not $successful.Success -or
            -not $failed.Success
        ) {
            Write-Host $output
            throw "Could not parse results: Pool=$pool, Run=$run"
        }

        # Verify actual pool size
        if ([int]$configuredPool.Groups[1].Value -ne $pool) {
            throw "Incorrect pool size: expected $pool"
        }

        # Store benchmark results
        $results += [PSCustomObject]@{
            PoolSize         = $pool
            Run              = $run
            Threads          = $threads
            Attempts         = 50000
            Successful       = $successful.Groups[1].Value
            Failed           = $failed.Groups[1].Value
            ThroughputTPS    = $tps.Groups[1].Value
            AverageLatencyMs = $latency.Groups[1].Value
            P50LatencyMs     = $p50.Groups[1].Value
            P95LatencyMs     = $p95.Groups[1].Value
            P99LatencyMs     = $p99.Groups[1].Value
        }

        Write-Host "Completed: Pool=$pool, Run=$run"
    }
}

# Ensure benchmarks directory exists
$benchmarkDirectory = Join-Path $PSScriptRoot "benchmarks"

New-Item -ItemType Directory `
    -Path $benchmarkDirectory `
    -Force | Out-Null

# Export results to CSV
$csvPath = Join-Path `
    $benchmarkDirectory `
    "pool-scaling-results.csv"

$results | Export-Csv `
    -Path $csvPath `
    -NoTypeInformation `
    -Encoding UTF8 `
    -Delimiter ";"

# Display results
Write-Host ""
Write-Host "===== POOL SCALING RESULTS ====="

$results | Format-Table -AutoSize

Write-Host "Results saved to: $csvPath"

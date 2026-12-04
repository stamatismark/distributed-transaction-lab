# Performance Benchmarks

## Overview

This document presents performance measurements for the single-database transaction implementation of the Distributed Transaction Lab.

The experiments evaluate how thread concurrency and JDBC connection pool configuration affect transaction throughput, average latency, and tail latency.

The objective is to identify performance tradeoffs under concurrent transactional workloads and establish a baseline for future distributed transaction experiments.

> **Data provenance note (2026-12-04):** the raw result files behind the tables below (runs of 2026-11-02 … 2026-11-11) are preserved in git history at tag `baseline-2026-12-04` and were removed from the working tree on 2026-12-04 (clean-tree policy). View any of them with `git show baseline-2026-12-04:benchmarks/<file>`, or restore the whole historical folder with `git checkout baseline-2026-12-04 -- benchmarks/`. This document will be regenerated from the post-2026-12-04 dataset.

## Technology Stack

- Java 21
- Spring Boot 4.0.8
- PostgreSQL 17
- Spring Data JPA / Hibernate
- HikariCP
- Maven / JUnit

## Benchmark Methodology

The benchmarks execute concurrent money transfers between bank accounts using the application's transactional service.

Each measured run uses:

- 100 bank accounts
- 2,000 warm-up transfers
- 50,000 measured transfers
- A fixed transfer amount of 10
- A dedicated PostgreSQL test database
- Verification that the total account balance remains unchanged

Each transfer executes within a Spring-managed database transaction. Account locking is used to prevent concurrent balance updates from causing lost updates.

A fixed thread pool executes transfer operations concurrently. The benchmark measures individual operation latency using `System.nanoTime()` and calculates overall throughput based on the measured execution duration.

### Performance Metrics

The measurements report:

- **Throughput (TPS):** Completed transfer attempts per second.
- **Average latency:** Mean elapsed time per transfer operation.
- **P50 latency:** The median operation latency; 50% of measured operations complete within this time.
- **P95 latency:** The latency threshold at or below which 95% of measured operations complete.
- **P99 latency:** The latency threshold at or below which 99% of measured operations complete.
- **Success rate:** Percentage of transfer attempts completed successfully.

Latency measurements include the execution of the transactional service operation, including database interaction and any waiting occurring within that operation. They do not include time spent waiting in the executor queue before the task begins.

Percentiles are calculated from individual operation latencies using the nearest-rank method.

Each configuration is evaluated across five independent benchmark runs. Reported summary values are arithmetic means of the corresponding per-run metrics, including per-run percentiles.

The results represent application-level measurements obtained in a local test environment, not database-only throughput measurements.

## Experiment 1 — Thread Scaling

**Configuration:**

- HikariCP connection pool size: 20
- Thread counts: 16, 32, 64
- Measured transfers per run: 50,000
- Repetitions per configuration: 5

### Results

| Threads | Mean TPS | Mean latency (ms) | Mean P50 (ms) | Mean P95 (ms) | Mean P99 (ms) |
|---|---:|---:|---:|---:|---:|
| 16 | 6,778.66 | 2.36 | 1.83 | 5.83 | 8.64 |
| 32 | 6,986.25 | 4.62 | 3.41 | 11.82 | 22.02 |
| 64 | 7,080.03 | 9.10 | 5.26 | 27.94 | 59.91 |

### Observations

Increasing concurrency from 16 to 32 threads improved mean throughput by approximately 3.1%.

Increasing concurrency from 32 to 64 threads provided an additional throughput improvement of approximately 1.3%.

Across the full range from 16 to 64 threads, throughput increased by approximately 4.4%, while average latency increased from 2.36 ms to 9.10 ms.

Tail latency increased more substantially:

- Mean P95 increased from 5.83 ms to 27.94 ms, approximately 4.8 times higher.
- Mean P99 increased from 8.64 ms to 59.91 ms, approximately 6.9 times higher.

These measurements indicate diminishing throughput returns as concurrency increases.

With the connection pool fixed at 20 connections, additional worker threads may experience increased contention for database connections and row-level locks.

The benchmark does not separately measure connection acquisition time or lock wait time, so their individual contributions cannot be determined from these results alone.

### Interpretation

Under the tested workload:

- **16 threads** provided the lowest average latency and tail latency.
- **32 threads** provided moderately higher throughput with increased latency.
- **64 threads** achieved the highest mean throughput, but with substantially higher P95 and P99 latency.

The results illustrate that increasing concurrency does not necessarily improve transactional performance proportionally.

For latency-sensitive workloads, a lower thread count may provide a more favorable operating point.

## Experiment 2 — Connection Pool Scaling

**Configuration:**

- Worker threads: 32
- HikariCP connection pool sizes: 10, 20, 40
- Measured transfers per run: 50,000
- Repetitions per configuration: 5

The benchmark also verifies the configured connection pool size before recording the results.

### Results

| Pool size | Mean TPS | Mean latency (ms) | Mean P50 (ms) | Mean P95 (ms) | Mean P99 (ms) |
|---|---:|---:|---:|---:|---:|
| 10 | 6,495.94 | 4.98 | 4.17 | 12.24 | 19.04 |
| 20 | 7,870.35 | 4.08 | 3.01 | 10.57 | 18.61 |
| 40 | 7,866.10 | 4.09 | 2.95 | 11.03 | 17.38 |

### Observations

Increasing the connection pool size from 10 to 20 improved mean throughput by approximately 21.2%.

The same change reduced average latency from 4.98 ms to 4.08 ms and improved mean P95 latency from 12.24 ms to 10.57 ms.

Increasing the pool size further from 20 to 40 did not produce a meaningful throughput improvement.

Pool sizes 20 and 40 achieved nearly identical mean throughput:

- Pool size 20: 7,870.35 TPS
- Pool size 40: 7,866.10 TPS

Pool size 20 achieved the lowest mean P95 latency, while pool size 40 achieved the lowest mean P99 latency.

The mean P99 latency for pool size 40 was approximately 6.6% lower than for pool size 20.

However, the difference is relatively small compared with the variation between individual benchmark runs.

### Interpretation

Under the tested workload, pool size 20 offered a favorable balance between throughput, average latency, and database connection requirements.

Pool size 40 did not provide additional throughput despite allowing more concurrent database connections.

The slightly lower P99 observed with pool size 40 may be relevant to tail-latency-sensitive applications, but additional repetitions and statistical analysis would be required to establish whether this difference is consistent.

These results suggest that increasing connection pool capacity beyond the workload's effective requirements does not necessarily improve application throughput.

## Transaction Correctness

Across the repeated thread-scaling and connection-pool-scaling experiments:

- 30 measured benchmark runs were executed.
- 1,500,000 measured transfers were attempted.
- All 1,500,000 transfers completed successfully.
- No transfer failures were reported.
- Every benchmark run verified that the total balance across all bank accounts remained unchanged.

These results demonstrate successful transactional execution under the tested concurrent workloads.

However, successful benchmark execution and balance preservation do not constitute proof of correctness under every possible failure, isolation, or concurrency scenario.

Separate integration and rollback tests are required to evaluate transactional behavior under controlled failure conditions.

## Limitations

The experiments have several limitations:

- Measurements were performed in a local environment rather than a distributed production deployment.
- Each benchmark run has a relatively short measured duration.
- The benchmark uses a fixed number of accounts and a fixed transfer amount.
- The workload does not represent all possible account access patterns or transaction types.
- JVM warm-up, garbage collection, operating system scheduling, and database activity may influence individual measurements.
- The benchmark does not separately measure database lock contention, connection acquisition time, or database execution time.
- Operation latency excludes executor queue waiting time.
- Thread counts and connection pool sizes were evaluated independently rather than through a complete parameter sweep.
- The experiment uses five repetitions per configuration, without confidence intervals or statistical significance testing.
- Mean percentile values are averages of per-run percentiles rather than percentiles calculated from one combined latency distribution.
- The experiments evaluate a single PostgreSQL database and do not measure distributed transaction coordination overhead.

The results should therefore be interpreted as workload-specific measurements, not universal performance limits.

## Reproducing the Experiments

### Prerequisites

- Java 21
- PostgreSQL 17
- A running PostgreSQL instance
- A dedicated benchmark test database
- Valid database credentials
- The Maven wrapper included in the project

The test configuration uses a dedicated PostgreSQL database with Hibernate schema creation and cleanup.

**Do not run the benchmark test profile against a production database or a database containing data that must be preserved.**

Set the database password in the PowerShell session:

```powershell
$env:DB_PASSWORD = Read-Host "PostgreSQL password"
```

### Single Benchmark

```powershell
.\mvnw.cmd test "-Dtest=TransferPerformanceTest" "-Dbenchmark.threads=32" "-Dbenchmark.pool-size=20"
```

### Repeated Baseline Benchmark

```powershell
.\run-benchmarks.ps1
```

### Thread Scaling

```powershell
.\run-thread-scaling.ps1
```

### Connection Pool Scaling

```powershell
.\run-pool-scaling.ps1
```

### Results

Raw measurement data is stored in the `benchmarks/` directory:

| File | Description |
|---|---|
| `benchmark-results.csv` | Repeated baseline benchmark results |
| `thread-scaling-repeated-results.csv` | Thread scaling measurements |
| `pool-scaling-results.csv` | Connection pool scaling measurements |

CSV files use semicolon-separated columns and include throughput, average latency, P50, P95, and P99 measurements.

## Conclusion

The experiments demonstrate the relationship between concurrency, throughput, and latency in a transactional PostgreSQL application.

Increasing the number of worker threads produced diminishing throughput improvements while substantially increasing average latency and tail latency.

In particular, increasing concurrency from 16 to 64 threads improved mean throughput by only approximately 4.4%, while mean P99 latency increased by approximately 6.9 times.

Connection pool scaling demonstrated that increasing the pool size from 10 to 20 significantly improved throughput, while increasing it further to 40 produced no meaningful additional throughput benefit.

For the tested workload, a connection pool size of 20 provided a favorable balance between throughput, latency, and connection resource usage.

The inclusion of P50, P95, and P99 measurements provides a more complete performance characterization than average latency alone, particularly under higher concurrency.

Together, these experiments establish a reproducible single-database performance baseline for future work involving multiple databases, distributed transaction coordination, and two-phase commit protocols.
# Benchmarks Directory — File Taxonomy and Provenance Notes

All CSVs in this directory are semicolon-delimited (`;`) with a header row.
Numeric fields written by `run-benchmarks.ps1` use the decimal comma of the
author's locale (e.g. `299,29`); monitoring CSVs written by
`monitor-postgres.ps1` use a decimal point (e.g. `22.43`).

## File taxonomy

| Category | Pattern | Produced by | Description |
|---|---|---|---|
| Per-run results | `benchmark-results-<timestamp>.csv` | `run-benchmarks.ps1` | One row per measured run: `Timestamp;Mode;Run;Threads;Accounts;PoolSize;Attempts;Successful;Failed;DurationSeconds;ThroughputTPS;AverageLatencyMs;P50LatencyMs;P95LatencyMs;P99LatencyMs;LogFile`. The `<timestamp>` is the script-session start time, shared by every run of that invocation. |
| Summary | `benchmark-summary-<timestamp>.csv` | `run-benchmarks.ps1` | One row per (Mode, Threads, Accounts, PoolSize) configuration: `Mode;Threads;Accounts;PoolSize;Runs;AverageTPS;AverageLatencyMs;AverageP95Ms;AverageP99Ms`. |
| Per-run logs | `<timestamp>-<mode>-t<threads>-a<accounts>-p<pool>-r<run>.log` | `run-benchmarks.ps1` | Full Maven/test console output of one run, including the benchmark configuration block and correctness validation. Older logs (2026-11-02/08) use the shorter form `<timestamp>-<mode>-t<threads>-r<run>.log`. |
| Monitoring triplets | `postgres-activity-<timestamp>.csv`, `postgres-blocking-<timestamp>.csv`, `postgres-prepared-<timestamp>.csv` | `monitor-postgres.ps1` | Three CSVs sharing one session timestamp: session-state aggregates, blocking-pair samples, prepared-XA-transaction samples (1-second interval by default). |
| Legacy one-off results | `benchmark-results.csv`, `benchmark-10000-results.csv`, `thread-scaling-results.csv`, `thread-scaling-repeated-results.csv`, `pool-scaling-results.csv` | archived `run-thread-scaling.ps1` / `run-pool-scaling.ps1` and manual runs | Untimestamped single-purpose result files from the earliest experiments (single mode, `TransferPerformanceTest`, 100 accounts). Kept for provenance. |
| Archive | `archive\` | — | Superseded artifacts, kept unchanged for provenance (see below). |

## Archive contents (`archive\`)

| File | Reason |
|---|---|
| `postgres-monitor-20261111-204937.csv`, `postgres-monitor-20261111-205210.csv` | Superseded single-file monitor format (activity aggregation only), replaced by the three-CSV format of the current `monitor-postgres.ps1`. |
| `run-thread-scaling.ps1`, `run-pool-scaling.ps1` | Superseded hardcoded drivers (single mode via `TransferPerformanceTest`, fixed 100 accounts, fixed pool/thread arrays). `run-benchmarks.ps1` supersedes both; `BENCHMARKS.md` historical tables reference these scripts. |
| `tmlog8279.log` | Atomikos transaction-journal remnant (default TM settings, root output) moved out of the project root instead of being deleted. |

## Provenance notes

- **Failed run 2026-11-11 20:49:57 — no CSV by design.**
  `20261111-204957-distributed-t32-a1000-p20-r1.log` records a Spring
  `ApplicationContext` load failure at 20:50:07 (bean creation failure for
  `accountsDataSource` / `entityManagerFactory`). `run-benchmarks.ps1`
  aborts without writing a `benchmark-results-20261111-204957.csv`, so the
  absence of that CSV is expected, not lost data.
- **`PreparedUTC` defect affects only `postgres-prepared-20261111-211823.csv`.**
  Its `PreparedUTC` column contains malformed timestamps such as
  `2026-11-11THH24:18:59.125` (literal `THH24`) because the monitor script's
  `to_char` format string was wrong at that time. `PreparedAgeMs` in the same
  file is valid. The current `monitor-postgres.ps1` writes the corrected
  format; no other file is affected.

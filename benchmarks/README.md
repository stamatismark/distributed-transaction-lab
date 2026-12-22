# Benchmark Dataset

This directory contains the curated experimental dataset of the study.
Every file referenced by `BENCHMARKS.md` is stored here, organized by
artifact type and experiment block.

## Directory Layout

```
benchmarks/
├── README.md                     this file
├── environment/                  machine and server environment captures
├── results/                      per-block experiment output (CSV + logs)
│   ├── s1-single-postgresql/
│   ├── s2-single-postgresql-pool/
│   ├── d1-distributed-postgresql/
│   ├── d2-distributed-postgresql-cardinality/
│   ├── d3-distributed-postgresql-access-pattern/
│   ├── d4-distributed-postgresql-pool/
│   ├── d5-distributed-postgresql-monitored/
│   ├── s1-single-mysql/
│   ├── d1-distributed-mysql/
│   ├── d1-distributed-mixed/
│   ├── d5-distributed-mysql-monitored/
│   └── d5-distributed-mixed-monitored/
├── monitoring/                   D5 monitoring captures, one folder per session
│   ├── d5-postgresql-ring/
│   ├── d5-postgresql-random/
│   ├── d5-mysql-ring/
│   ├── d5-mysql-random/
│   ├── d5-mixed-ring/
│   └── d5-mixed-random/
└── phase-timings/                per-transaction 2PC phase-timing analysis
    ├── 2pc-phase-timings-postgresql.csv
    ├── 2pc-phase-timings-mysql.csv
    └── 2pc-phase-timings-mixed.csv
```

## Artifact Categories

| Category | Location | Producer | Description |
|---|---|---|---|
| Environment capture | `environment/` | `capture-environment.ps1`, `capture-mysql-environment.ps1` | Server versions, durability-relevant settings, hardware summary, schema dumps (`db/`). |
| Per-run results | `results/<block>/benchmark-results-<timestamp>.csv` | `run-benchmarks.ps1` | One row per measured run: `Timestamp;Mode;Run;Threads;Accounts;PoolSize;Pattern;Attempts;Successful;Failed;DurationSeconds;ThroughputTPS;AverageLatencyMs;P50LatencyMs;P95LatencyMs;P99LatencyMs;LogFile`. |
| Per-block summary | `results/<block>/benchmark-summary-<timestamp>.csv` | `run-benchmarks.ps1` | One row per configuration: `Mode;Threads;Accounts;PoolSize;Pattern;Runs;AverageTPS;AverageLatencyMs;AverageP95Ms;AverageP99Ms`. |
| Per-run logs | `results/<block>/logs/<timestamp>-<mode>-t<threads>-a<accounts>-p<pool>-r<run>.log` | `run-benchmarks.ps1` | Full Maven/test console output for one run (configuration, results, correctness validation). |
| Monitoring captures | `monitoring/<session>/postgres-*.csv`, `mysql-*.csv`, `pgstats-*.csv` | `monitor-postgres.ps1`, `monitor-mysql.ps1`, `collect-pgstats.ps1` | D5 diagnostic sampling at 1 s: PostgreSQL activity/blocking/prepared, MySQL activity/lock-waits/XA-transactions/status, PostgreSQL statistics deltas. |
| 2PC phase timings | `phase-timings/2pc-phase-timings-<engine>.csv` | `parse-2pc-phases.ps1` | Per-transaction timeline reconstructed from Atomikos DEBUG logs (5,500 transactions per engine pairing). |

The `s1`/`d1` block folders contain 25 per-run logs (5 thread counts x 5
repetitions); `s2`, `d2`, `d3`, `d4` and the `d5` block folders contain
between 1 and 15 logs each, corresponding to their repetitions and
anchors. `environment/` and `phase-timings/` files are analytical
summaries; the raw Atomikos DEBUG logs are not kept in version control
(see below).

## Conventions

- **Delimiters and decimal mark.** All CSVs use `;` as field delimiter.
  Result and summary CSVs written by `run-benchmarks.ps1` use the
  author's locale decimal comma (e.g. `299,29`); monitoring captures use
  a decimal point. When parsing results programmatically, replace `,`
  with `.` before a culture-invariant number parse (or parse with the
  `el-GR` locale). A bare invariant parse of `"6090,8"` would be
  misread as `60908` because the comma is taken as a group separator.
- **Correctness gate.** Every benchmark run is valid only if the
  benchmark test reports `Balance consistency: VERIFIED` with zero
  failed transfers. Runs that fail validation abort the driver and
  produce no result row.
- **Pattern column.** Every curated result/summary row includes
  `Pattern` (`ring` or `random`). `ring` is the default workload;
  `random` is used in the access-pattern experiments.
- **Reset.** Rows labelled with `ResetBetweenRuns` configurations were
  produced after a full test-data reset before every run.

## Known Caveats

- **Raw Atomikos DEBUG logs are not kept in version control.** `run-2pc-debug.cmd`
  writes ~40–55 MB raw logs into `benchmarks/debug-logs/`, which is
  gitignored. The durable analysis output for each run is the
  corresponding `phase-timings/2pc-phase-timings-<engine>.csv`.
- **PreparedUTC defect in the recorded PostgreSQL D5 prepared
  captures.** The `PreparedUTC` column of both PostgreSQL D5 captures
  contains malformed timestamps with a literal `HH24` fragment instead
  of the hour digits, because the SQL format string lost its quoting
  on the way through PowerShell to `psql`. `PreparedAgeMs` in the same
  files is valid. `monitor-postgres.ps1` was corrected to build the
  timestamp by concatenating two `to_char` calls; captures produced
  with the corrected script are well formed.
- **`mysql-status-*.csv` column order.** The four MySQL status capture
  files were written with each value immediately followed by its delta
  (interleaved), while the header lists all values first and all
  deltas second. The files were deterministically reordered to match
  the header (no values changed), and `monitor-mysql.ps1` now writes
  the columns in header order. `MysqldCpuSeconds` in these files is
  `0` because process CPU time could not be read for the `mysqld`
  service processes on this host.
- **`Com_commit` does not count XA commits.** In `mysql-status-*.csv`
  the `Com_commit` counter stays constant during distributed runs
  because the test transactions commit through XA (`XA COMMIT`), not
  through the plain `COMMIT` statement. `Innodb_row_lock_waits` deltas
  and the XA/lock-wait captures are the informative counters.
- **Validation-only smoke runs excluded.** Short smoke runs of the
  distributed MySQL and mixed configurations (1,000 transfers), used
  only to validate the integration, are not part of the curated
  dataset.

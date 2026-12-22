# Benchmark Dataset

This directory contains the curated experimental dataset of the study
(2026-12-05 to 2026-12-21). Every file referenced by `BENCHMARKS.md` is
stored here, organized by artifact type and experiment block.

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
│   ├── d5-postgresql-ring-20261214-002653/
│   ├── d5-postgresql-random-20261214-003810/
│   ├── d5-mysql-ring-20261221-004704/
│   ├── d5-mysql-random-20261221-012027/
│   ├── d5-mixed-ring-20261221-013506/
│   └── d5-mixed-random-20261221-014527/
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
  `Pattern` (`ring` or `random`). `ring` is the default historical
  workload; `random` is used in the access-pattern experiments.
- **Reset.** Rows labelled with `ResetBetweenRuns` configurations were
  produced after a full test-data reset before every run.

## Provenance Notes and Known Caveats

- **Historical data (pre-2026-12-04).** The 2026-11 result CSVs, logs,
  monitoring triplets, legacy one-off CSVs and superseded drivers live
  in git history at tag `baseline-2026-12-04` under `benchmarks/` (for
  example `git show baseline-2026-12-04:benchmarks/benchmark-results-20261108-104721.csv`).
  The pre-curation development history, including validation-only
  smoke-test outputs, is preserved at reference tag
  `archive/full-history-2026-12-21`.
- **Raw Atomikos DEBUG logs are not committed.** `run-2pc-debug.cmd`
  writes ~40–55 MB raw logs into `benchmarks/debug-logs/`, which is
  gitignored. The durable analysis output for each run is the
  corresponding `phase-timings/2pc-phase-timings-<engine>.csv`.
- **PreparedUTC defect in `postgres-prepared-20261214-*.csv`.** The
  `PreparedUTC` column of both PostgreSQL D5 captures contains
  malformed timestamps with a literal `HH24` fragment (for example
  `2026-12-13THH24:27:39.908`) because the SQL format string lost its
  quoting on the way through PowerShell to `psql`. `PreparedAgeMs` in
  the same files is valid. `monitor-postgres.ps1` was corrected
  afterwards to build the timestamp by concatenating two `to_char`
  calls; new captures are well formed.
- **`mysql-status-*.csv` column order.** The four MySQL status capture
  files were recorded by an earlier build of `monitor-mysql.ps1` that
  appended each value immediately followed by its delta (interleaved)
  while the header listed all values first and all deltas second. The
  files were deterministically reordered to match the header (no
  values changed), and the script was corrected. `MysqldCpuSeconds` in
  these files is `0` because process CPU time could not be read for the
  `mysqld` service processes on this host.
- **`Com_commit` does not count XA commits.** In `mysql-status-*.csv`
  the `Com_commit` counter stays constant during distributed runs
  because the test transactions commit through XA (`XA COMMIT`), not
  through the plain `COMMIT` statement. `Innodb_row_lock_waits` deltas
  and the XA/lock-wait captures are the informative counters.
- **Validation-only smoke runs excluded.** Two small smoke tests on
  2026-12-18 (distributed MySQL and mixed, 1,000 transfers) were used
  only to validate the MySQL integration and are not part of the
  curated dataset; they remain in the archived history.

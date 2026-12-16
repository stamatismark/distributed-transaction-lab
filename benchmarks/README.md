# Benchmarks Directory

This directory receives all new benchmark output (the post-2026-12-04
dataset). All pre-2026-12-04 raw data was removed from the working tree
on 2026-12-04 (clean-tree policy) and is preserved unchanged in git
history — nothing was lost.

## New files that will appear here

All CSVs are semicolon-delimited with a header row. Files written by
`run-benchmarks.ps1` use the decimal comma of the author's locale; the
monitoring/collector scripts write decimal points. When parsing the
`run-benchmarks.ps1` CSVs programmatically, replace `,` with `.` before
an invariant-culture parse (or parse with the el-GR locale). A bare
invariant-culture parse is wrong: `"6090,8"` is misread as 60908
(comma interpreted as group separator) — this trap produced phantom
outliers during the 2026-12-05 session and was corrected.

| Category | Pattern | Produced by |
|---|---|---|
| Per-run results | `benchmark-results-<timestamp>.csv` | `run-benchmarks.ps1` |
| Summary | `benchmark-summary-<timestamp>.csv` | `run-benchmarks.ps1` |
| Per-run logs | `<timestamp>-<mode>-t<threads>-a<accounts>-p<pool>-r<run>.log` | `run-benchmarks.ps1` |
| Monitoring triplets | `postgres-activity-<timestamp>.csv`, `postgres-blocking-<timestamp>.csv`, `postgres-prepared-<timestamp>.csv` | `monitor-postgres.ps1` |
| PostgreSQL statistics | `pgstats-<timestamp>.csv` | `collect-pgstats.ps1` |
| Environment capture | `environment-<date>.md` | `capture-environment.ps1` |
| Test DB schemas | `db\schema-<dbname>.sql` (project root `db\`, not this folder) | `capture-environment.ps1` |
| 2PC phase-timing log | `2pc-debug-t32-a1000-p20-r1.log` (**untracked** — gitignored, kept locally as parsing input; the committed phase-timing summary is the durable evidence) | `run-2pc-debug.cmd` |

Result and summary CSVs generated from 2026-12-04 onward include a
`Pattern` column (`ring` / `random` access pattern) and files produced
with `-ResetBetweenRuns` start from reset test data.

## Historical data (pre-2026-12-04) — git history only

The 2026-11-02 … 2026-11-11 result and summary CSVs, per-run logs,
monitoring triplets, the legacy one-off CSVs
(`thread-scaling-results.csv`, `thread-scaling-repeated-results.csv`,
`pool-scaling-results.csv`, `benchmark-10000-results.csv`,
`benchmark-results.csv`), the superseded drivers
(`run-thread-scaling.ps1`, `run-pool-scaling.ps1`), and the old
single-file monitor CSVs (`postgres-monitor-20261111-*.csv`) all live in
git history at tag `baseline-2026-12-04`, under `benchmarks\`.

Recovery:

``` powershell
# restore the whole historical folder into the working tree
git checkout baseline-2026-12-04 -- benchmarks/

# or view a single historical file on stdout
git show baseline-2026-12-04:benchmarks/benchmark-results-20261108-104721.csv
```

Exception: `benchmarks\archive\tmlog8279.log` (stray Atomikos
transaction-journal remnant) was never tracked at the baseline tag —
`.gitignore` excluded it at that time. It is preserved in git history at
commit `06e4c17` and can be recovered with
`git show 06e4c17:benchmarks/archive/tmlog8279.log`.

## Provenance notes for the historical files

- **Failed run 2026-11-11 20:49:57 — no CSV by design.**
  `20261111-204957-distributed-t32-a1000-p20-r1.log` (at the baseline
  tag) records a Spring `ApplicationContext` load failure at 20:50:07
  (bean creation failure for `accountsDataSource` /
  `entityManagerFactory`). `run-benchmarks.ps1` aborts without writing a
  `benchmark-results-20261111-204957.csv`, so the absence of that CSV is
  expected, not lost data.
- **`PreparedUTC` defect affects only
  `postgres-prepared-20261111-211823.csv`.** Its `PreparedUTC` column
  contains malformed timestamps such as
  `2026-11-11THH24:18:59.125` (literal `THH24`) because the monitor
  script's `to_char` format string was wrong at that time.
  `PreparedAgeMs` in the same file is valid. The current
  `monitor-postgres.ps1` writes the corrected format; no other file is
  affected.

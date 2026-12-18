# Performance Benchmarks

## Overview

This document presents the performance evaluation of the Distributed
Transaction Lab: a money-transfer workload executed against a single
PostgreSQL database (local JDBC transactions, HikariCP) and against two
PostgreSQL databases coordinated by Atomikos 2PC (XA).

The central question of the thesis is: **how much of the distributed
mode's throughput ceiling is caused by row-lock contention on
`bank_accounts`, and how much by XA/2PC coordination overhead?**

The clean-slate experiment matrix of 2026-12-05 … 2026-12-14 answers it:
row-lock contention, account cardinality, and connection pool size are
all **ruled out** as the binding constraint, while the 2PC coordinator
window is **confirmed** as the dominant cost. The full evidence chain is
documented below. All raw result files are committed under `benchmarks\`
(this dataset supersedes the pre-2026-12-04 results, which are preserved
in git history at tag `baseline-2026-12-04`).

## Technology Stack and Environment

- Java 21.0.12.1 (Temurin), Maven 3.10.0
- Spring Boot 4.0.8, Spring Data JPA / Hibernate 7.2.24
- Atomikos 6.0.1 (transactions-jdbc/jta jakarta, transactions-spring-boot4-starter)
- PostgreSQL 17.6, x86_64-windows; `fsync=on`, `synchronous_commit=on`,
  `max_prepared_transactions=100`, `shared_buffers=128 MB`,
  `work_mem=4 MB`, `wal_sync_method=open_datasync`
- Machine: HP Victus laptop, AMD Ryzen 7 8845HS (8 cores / 16 logical),
  15.3 GB RAM, Windows 11 — full capture in
  `benchmarks\environment-20261205.md` (including `pg_settings` and
  `pg_dump --schema-only` dumps of both distributed test databases)

## Benchmark Methodology

Each measured run executes concurrent money transfers between bank
accounts through the application's transactional service. The uniform
protocol across all blocks:

- 50,000 measured transfers per run, 2,000 warm-up transfers
- 1,000 accounts, fixed transfer amount of 10
- 5 repetitions per configuration (anchors use 1)
- `ring` access pattern by default (the historical workload:
  consecutive transfers always share an adjacent account pair);
  `random` where stated (two distinct accounts chosen uniformly)
- Correctness gate enforced by the driver on every run:
  attempts = transfers, zero failures, total balance unchanged
  (`Balance consistency: VERIFIED`)

Operational rules: the machine is otherwise idle; measured runs are
unmonitored (diagnostic collection only in D5); distributed runs reset
test data before every run (`reset-test-data.ps1`: deletes
benchmark-created users/accounts, `VACUUM ANALYZE`, `TRUNCATE
transfers`); single-database runs self-clean via `ddl-auto=create-drop`.
Anchor runs re-measure a reference configuration when blocks span
different sessions, quantifying machine-state drift.

Every run is validated and committed in its own git commit; result CSVs
use decimal commas (parse by replacing `,` with `.` before an
invariant-culture parse — see `benchmarks\README.md`).

## Single-Database Results

### S1 — Thread scaling (2026-12-05, 25 runs)

Pool size 20. Mean ± sample standard deviation over 5 runs.

| Threads | Mean TPS | Std | Mean latency | Mean P95 | Mean P99 |
|---|---:|---:|---:|---:|---:|
| 2 | 2,450.15 | 158.48 | 0.82 ms | 1.55 ms | 2.06 ms |
| 8 | 6,140.59 | 68.60 | 1.30 ms | 2.75 ms | 4.32 ms |
| 16 | 7,521.23 | 279.28 | 2.13 ms | 5.09 ms | 7.44 ms |
| 32 | **8,764.80** | 158.15 | 3.65 ms | 9.03 ms | 16.16 ms |
| 64 | 8,353.62 | 596.09 | 7.69 ms | 23.25 ms | 49.08 ms |

Throughput saturates at 32 threads (~8.8k TPS); 64 threads yield no
gain and double the latency tail (oversubscription).

### S2 — Pool scaling (2026-12-10, 10 runs + anchor)

32 threads. The p20 anchor re-measures S1's t32 configuration in the
same session as p10/p40.

| Pool | Mean TPS | Std | Mean latency |
|---|---:|---:|---:|
| 10 | 6,884.41 | 235.13 | 4.65 ms |
| 20 (anchor) | **8,149.89** | 295.93 | 3.93 ms |
| 40 | 7,956.83 | 134.58 | 4.02 ms |

Pool 20 is optimal in the 10–40 range. The S2 anchor (8,149.89) vs
S1's t32 five days earlier (8,764.80) quantifies **−7.0% cross-session
drift** — the reason every later comparison uses same-session anchors.

## Distributed XA Results

### D1 — Thread scaling (2026-12-10, 25 runs)

Distributed mode, pool 20, 1,000 accounts, reset before every run.

| Threads | Mean TPS | Std | Mean latency | Mean P95 | Mean P99 |
|---|---:|---:|---:|---:|---:|
| 2 | 255.68 | 4.20 | 7.81 ms | 8.93 ms | 15.35 ms |
| 8 | 317.05 | 4.18 | 25.23 ms | 36.64 ms | 47.52 ms |
| 16 | 319.39 | 0.26 | 50.08 ms | 78.24 ms | 103.52 ms |
| 32 | **320.06** | 0.42 | 99.95 ms | 134.54 ms | 170.32 ms |
| 64 | 319.40 | 0.37 | 200.25 ms | 238.84 ms | 272.07 ms |

A hard plateau at ~320 TPS from 8 threads onward, with near-zero
variance (std < 1 TPS at t16–t64) and latency scaling linearly with
thread count — Little's law holds exactly (32 / 0.100 s ≈ 320 TPS). This
is the signature of a fixed-rate serialization point, not of CPU
saturation. Compared to single-database t32 (8,764.80 TPS), the
distributed consistency tax is **~27×** (3.6% of single throughput).

### D2 — Account cardinality (2026-12-10, 10 runs)

32 threads, pool 20.

| Accounts | Mean TPS | Std | Mean latency |
|---|---:|---:|---:|
| 1,000 (from D1 t32) | 320.06 | 0.42 | 99.95 ms |
| 5,000 | 321.28 | 2.08 | 99.57 ms |
| 10,000 | 320.93 | 1.92 | 99.68 ms |

Ten times more accounts change nothing. Under the ring pattern the
convoy would be adjacency-driven anyway, but combined with D3 this row
completes the picture: contention is not the lever.

### D3 — Access pattern, the decisive test (2026-12-10, 1 anchor + 5 runs)

32 threads, pool 20, 1,000 accounts. `random` picks two distinct
accounts uniformly per transfer, eliminating the ring adjacency.

| Pattern | Mean TPS | Std | Mean latency |
|---|---:|---:|---:|
| ring (anchor, same hour) | 304.32 | — | 105.11 ms |
| **random** | **308.12** | 2.48 | 103.82 ms |

**Randomizing the access pattern does not break the plateau** (+1.2%
vs its own anchor). If row-lock contention were the binding
constraint, uncorrelated account pairs would raise throughput
substantially. They do not. The same-day drift between the D1 t32
measurement (320.06, 03:18) and the D3 anchor (304.32, 13:14) is −4.9%,
which is exactly why the anchor exists.

### D4 — Pool scaling (2026-12-13, 1 anchor + 10 runs)

32 threads, 1,000 accounts.

| Pool | Mean TPS | Std | Mean latency |
|---|---:|---:|---:|
| 10 | 321.98 | 1.30 | 99.35 ms |
| 20 (anchor, same session) | 324.28 | — | 98.65 ms |
| 40 | 319.15 | 8.77 | 100.30 ms |

Pool size does not move the plateau (total spread ~1.6%): the pool
queues workers behind the same serialization point rather than
becoming one itself.

### D5 — Monitored diagnostics (2026-12-14, 2 runs)

The only runs with monitoring attached
(`monitor-postgres.ps1` at 1 s + `collect-pgstats.ps1`).

| Pattern | TPS | Latency | Blocking rows | `transactionid` wait samples | Prepared obs. (mean/max age) |
|---|---:|---:|---:|---:|---|
| ring | 318.77 | 100.35 ms | 773 (771 with BlockingPID=0) | 169 | 2,396 (16.05 / 55.14 ms) |
| random | 320.55 | 99.79 ms | 57 (55 with BlockingPID=0) | 49 | 3,050 (21.32 / 68.79 ms) |

**13× more lock waiting under ring, identical throughput.** The
`BlockingPID = 0` rows identify prepared transactions (2PC phase 1) as
the blockers — that is, waiters queue behind the coordinator's window,
not behind user-row lock holders. `pgstats` collector samples
(`pg_stat_database` deltas, `pg_stat_wal`, PostgreSQL process CPU) are
committed alongside.

### 2PC phase timings (Atomikos DEBUG run, 2026-12-16)

A dedicated diagnostic run (`run-2pc-debug.cmd`: 5,000 transfers,
Atomikos DEBUG narrowed to the phase-relevant packages, native file
redirection; JTA timeout raised to 60 s for the diagnostic only) was
parsed per transaction by `parse-2pc-phases.ps1` into
`benchmarks\2pc-phase-timings.csv` (5,500 transactions joined;
4 branch enlistments, 2 resource prepares and 2 commits each).

| Phase (per transaction) | Median | Mean | P95 |
|---|---:|---:|---:|
| branch work end → JTA `commit()` invoked | 0 ms | 0.04 ms | 0 ms |
| `commit()` → first prepare | 0 ms | 0.29 ms | 1 ms |
| prepare span (both databases) | 0 ms | 0.25 ms | 1 ms |
| **coordinator window (last prepare → first commit)** | **20 ms** | **33.16 ms** | **43 ms** |
| commit span (both databases) | 0 ms | (heavy tail) | 1 ms |

Caveat: the DEBUG run itself is slowed by logging (effective ~19.5
TPS), so absolute magnitudes are inflated; the structural finding is
what matters — the PostgreSQL phases are sub-millisecond on this
machine, while the coordinator's window between prepare and commit
(journal write plus orchestration) accounts for essentially all of the
2PC time. At real load the same window is visible from the database
side as the prepared-transaction age measured in D5 (~16–21 ms mean).

## Verdict

| Hypothesis | Experiment | Result | Status |
|---|---|---|---|
| Row-lock contention (ring adjacency) dominates | D3: random vs ring anchor | 308.12 vs 304.32 TPS, same hour | **Rejected** |
| Contention is cardinality-driven | D2: accounts ×10 | flat 320–321 TPS | **Rejected** |
| Connection pool saturation | D4: pools 10/40 | flat 319–322 TPS | **Rejected** |
| More threads help | D1: t2→t64 | flat from t8, latency ∝ threads | **Rejected** |
| XA/2PC coordination overhead is the binding constraint | D3+D2+D4 invariance; D5: 13× more lock waits, same TPS; phase timings: sub-ms DB phases vs ~20 ms coordinator window; prepared age ~17 ms at real load | all consistent | **Confirmed** |

**Answer to the central question:** the ~320 TPS distributed ceiling is
**not** caused by row-lock contention on `bank_accounts`. It is the
price of the 2PC coordination path: each transaction pays a coordinator
window (~20 ms between the sub-millisecond database phases), capping
the completion rate at ~320 TPS; worker latency inflates linearly with
thread count as workers queue behind that point. Relative to the
single-database baseline the consistency tax is ~27× in throughput
(8,765 → 320 TPS at 32 threads) or ~96 ms of additional per-transaction
latency (3.65 → 99.95 ms).

**Future work:** pinpointing the exact step inside the coordination
window that consumes the time (candidate explanations include the
coordinator's journal write and transaction-manager internal locking)
is left as future investigation. The confirmed conclusion — that the
2PC coordination window is the binding constraint — does not depend on
that detail.

## Provenance

| Block | Date | Files | Commit |
|---|---|---|---|
| Environment + schemas | 2026-12-05 | `environment-20261205.md`, `db\schema-*.sql` | `4b7cbfd` |
| S1 | 2026-12-05 | `benchmark-results/summary-20261205-165200.csv` + 25 logs | `21ac7be` |
| S2 + anchor | 2026-12-10 | 3 result/summary pairs + 15 logs | `7246636` |
| D1 | 2026-12-10 | `benchmark-results/summary-20261210-015738.csv` + 25 logs | `b28d0fa` |
| D2 | 2026-12-10 | 2 result/summary pairs + 10 logs | `081fdaf` |
| D3 | 2026-12-10 | 2 result/summary pairs + 6 logs | `12429eb` |
| D4 + anchor | 2026-12-13 | 3 result/summary pairs + 11 logs | `4538258` |
| D5 + tooling | 2026-12-14/16 | 2 monitored runs, monitoring triplets, pgstats, `run-2pc-debug.cmd`, `transactions.properties` (diagnostic JTA timeout) | `6ef9dca` |
| Phase-timing analysis | 2026-12-16 | `parse-2pc-phases.ps1`, `2pc-phase-timings.csv` | `aee3729` |

Historical note: the failed 2026-12-10 benchmark blocks (wrong
application password entered in a new terminal) produced no CSVs by
design; those logs were discarded as non-data. The pre-2026-12-04
dataset (November runs) is preserved in git history at tag
`baseline-2026-12-04` and is superseded by this clean-slate matrix.

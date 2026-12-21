# Performance Benchmarks

## Overview

This document presents the performance evaluation of the Distributed
Transaction Lab: a money-transfer workload executed against single and
paired PostgreSQL and MySQL databases (local JDBC transactions with
HikariCP; distributed transactions with Atomikos 2PC/XA across
homogeneous PostgreSQL–PostgreSQL, MySQL–MySQL, and heterogeneous
MySQL–PostgreSQL pairs).

The central question of the thesis is: **how much of the distributed
mode's throughput ceiling is caused by row-lock contention on
`bank_accounts`, and how much by XA/2PC coordination overhead?**

The clean-slate experiment matrix of 2026-12-05 … 2026-12-14 answers it
for PostgreSQL: row-lock contention, account cardinality, and connection
pool size are all **ruled out** as the binding constraint, while the
2PC coordinator window is **confirmed** as the dominant cost. The
2026-12-18 multi-engine extension shows the finding generalizes: the
heterogeneous MySQL–PostgreSQL plateau sits exactly between the two
homogeneous ones, tracking the engines' commit-path costs. The full
evidence chain is documented below. All raw result files are committed
under `benchmarks\` (this dataset supersedes the pre-2026-12-04
results, which are preserved in git history at tag
`baseline-2026-12-04`).

## Technology Stack and Environment

- Java 21.0.12.1 (Temurin), Maven 3.10.0
- Spring Boot 4.0.8, Spring Data JPA / Hibernate 7.2.24
- Atomikos 6.0.1 (transactions-jdbc/jta jakarta, transactions-spring-boot4-starter)
- PostgreSQL 17.6, x86_64-windows; `fsync=on`, `synchronous_commit=on`,
  `max_prepared_transactions=100`, `shared_buffers=128 MB`,
  `work_mem=4 MB`, `wal_sync_method=open_datasync`
- MySQL 8.4.13 Community Server (Windows); full durability:
  `innodb_flush_log_at_trx_commit=1`, `sync_binlog=1`, `log_bin=ON`;
  full captures in `benchmarks\environment-20261205.md` and
  `benchmarks\environment-mysql-20261218.md` (including selected
  variables and `pg_dump`/`mysqldump` schema dumps of the test
  databases)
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

### Phase timings across engines (the identical procedure, MySQL and mixed)

The identical DEBUG+parse procedure was repeated for the MySQL–MySQL
and heterogeneous MySQL–PostgreSQL configurations
(`2pc-phase-timings-mysql.csv`, `2pc-phase-timings-mixed.csv`; 5,500
transactions joined in each). Medians of the measured phase:

| Phase (median) | PostgreSQL–PostgreSQL | MySQL–MySQL | MySQL+PostgreSQL |
|---|---:|---:|---:|
| branch work end → JTA `commit()` invoked | 0 ms | 0 ms | 0 ms |
| `commit()` → first prepare | 0 ms | 19 ms | 13 ms |
| prepare span (both databases) | 0 ms | 20 ms | 0 ms |
| coordinator window (last prepare → first commit) | 20 ms | 7 ms | 20 ms |
| commit span (both databases) | 0 ms | 20 ms | 15 ms |
| **total 2PC (`commit()` invoked → last commit)** | **21 ms** | **67 ms** | **50 ms** |

**The total per-transaction 2PC cost is monotonic across the three
configurations and inverted with respect to the plateau ordering**
(21 → 50 → 67 ms mirrors 320 → 201 → 149 TPS): the heavier the
coordination path, the lower the ceiling. The per-phase breakdown
localizes it — PostgreSQL's prepare and commit phases are
sub-millisecond, while every MySQL phase pays ~15–20 ms (its commit
path writes two durable logs per phase: InnoDB log + binlog). The
heterogeneous configuration sits in between: one heavy MySQL side plus
one light PostgreSQL side. Caveat as above: the DEBUG environment
inflates absolute magnitudes; the ordering across configurations is
the structural finding.

## Multi-Engine Comparison (2026-12-18)

The evaluation was extended from PostgreSQL-only to three additional
configurations on the same machine and protocol: single-database
MySQL, distributed MySQL–MySQL, and heterogeneous
MySQL(accounts)–PostgreSQL(transfers). MySQL Server 8.4.13 with full
durability (`innodb_flush_log_at_trx_commit=1`, `sync_binlog=1`,
`log_bin=ON`) — captured in `benchmarks\environment-mysql-20261218.md`,
the deliberate comparable of the PostgreSQL `synchronous_commit=on`
setting.

Engineering notes (part of the MySQL integration findings):

- **MySQL Connector/J does not support XA branch suspend/resume** the
  way Atomikos pooling exercises it (`XAER_INVAL` on resume). The fix:
  hold one physical connection per transaction for the MySQL side
  (`hibernate.connection.handling_mode=DELAYED_ACQUISITION_AND_RELEASE_AFTER_TRANSACTION`,
  applied only when the accounts URL is `jdbc:mysql://`).
- The benchmark's safety timeouts were raised (30/60-minute futures,
  5-minute JTA timeout): MySQL's XA path is several times slower per
  transaction than PostgreSQL's, and the PostgreSQL-sized limits
  aborted legitimately slow runs.
- `clean-mysql-xa.ps1` resolves in-doubt prepared transactions left by
  force-killed runs (their row locks block resets).

### S1-MYSQL — Single-database MySQL thread scaling (25 runs)

| Threads | Mean TPS | Std | Mean latency |
|---|---:|---:|---:|
| 2 | 224.66 | 1.81 | 8.9 ms |
| 8 | 629.48 | 41.79 | 12.8 ms |
| 16 | 958.95 | 10.16 | 16.7 ms |
| 32 | **1,463.01** | 23.22 | 21.9 ms |
| 64 | 1,530.25 | 24.36 | 41.8 ms |

MySQL saturates at ~1,500 TPS — **~6× below PostgreSQL's 8,765** under
equivalent durability: each MySQL commit pays two durable writes
(InnoDB log + binlog) where PostgreSQL pays one.

### D1-MYSQL — Distributed MySQL–MySQL thread scaling (25 runs)

| Threads | Mean TPS | Std | Mean latency |
|---|---:|---:|---:|
| 2 | 51.78 | 1.17 | 38.6 ms |
| 8 | 124.80 | 1.17 | 64.1 ms |
| 16 | 147.61 | 1.08 | 108.4 ms |
| 32 | **149.12** | 0.11 | 214.5 ms |
| 64 | 148.83 | 0.23 | 429.8 ms |

Same plateau signature as PostgreSQL–PostgreSQL, at half the level:
flat from t16 with razor-thin variance, latency linear in threads
(Little's law: 32 / 0.215 s ≈ 149 TPS).

### D1-MIXED — Heterogeneous MySQL–PostgreSQL thread scaling (25 runs)

Accounts on MySQL, transfers on PostgreSQL.

| Threads | Mean TPS | Std | Mean latency |
|---|---:|---:|---:|
| 2 | 94.96 | 0.89 | 21.1 ms |
| 8 | 178.08 | 0.15 | 44.9 ms |
| 16 | 200.06 | 0.34 | 80.0 ms |
| 32 | **201.28** | 0.04 | 158.9 ms |
| 64 | 201.41 | 0.14 | 317.6 ms |

### Cross-engine verdict

| Configuration | Single t32 baseline | Distributed plateau | 2PC tax | t32 latency |
|---|---:|---:|---:|---:|
| PostgreSQL–PostgreSQL | 8,764.80 | 320.06 | 27.4× | 100.0 ms |
| MySQL(accounts)–PostgreSQL(transfers) | — | 201.28 | — | 158.9 ms |
| MySQL–MySQL | 1,463.01 | 149.12 | 9.8× | 214.5 ms |

The heterogeneous plateau sits **between the two homogeneous ones** —
exactly where the coordination-window model predicts: the 2PC window
tracks the participating engines' commit paths, and the mixed
configuration pays the heavy MySQL commit on one side only. The
plateau ordering (320 → 201 → 149) and the latency ordering
(100 → 159 → 215 ms) are monotonic and consistent across every thread
count, confirming that the central finding — **the distributed ceiling
is the price of the 2PC coordination path, not of workload contention**
— generalizes across database engines and engine mixtures.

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
| Multi-engine smokes (MySQL, mixed) | 2026-12-18 | 2 result/summary pairs + 2 logs | `83e4b08` |
| S1-MYSQL | 2026-12-18 | `benchmark-results/summary-20261218-063339.csv` + 25 logs | `296e48d` |
| D1-MYSQL | 2026-12-18 | `benchmark-results/summary-20261218-080651.csv` + 25 logs | `63f355c` |
| D1-MIXED | 2026-12-18 | `benchmark-results/summary-20261218-180204.csv` + 25 logs | `97afb7a` |
| MySQL environment | 2026-12-18 | `environment-mysql-20261218.md`, server schema dumps | `bd5812e` |

Historical note: the failed 2026-12-10 benchmark blocks (wrong
application password entered in a new terminal) produced no CSVs by
design; those logs were discarded as non-data. The pre-2026-12-04
dataset (November runs) is preserved in git history at tag
`baseline-2026-12-04` and is superseded by this clean-slate matrix.

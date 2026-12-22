# Performance Evaluation — Benchmark Report

## 1. Scope

This report documents the performance evaluation of the Distributed
Transaction Lab: a money-transfer workload executed against single and
paired PostgreSQL and MySQL databases. Local JDBC transactions (with
HikariCP) serve as the single-database baseline; distributed
transactions are coordinated by Atomikos 2PC over XA across three
engine pairings:

- homogeneous PostgreSQL–PostgreSQL,
- homogeneous MySQL–MySQL,
- heterogeneous MySQL (accounts) – PostgreSQL (transfers).

The central research question is:

> **How much of the distributed transaction throughput ceiling is caused
> by row-lock contention on `bank_accounts`, and how much by XA/2PC
> coordination overhead?**

All raw result files cited here are stored under `benchmarks/` (see
`benchmarks/README.md` for the directory layout, formats and caveats).
The dataset was collected between 2026-12-05 and 2026-12-21. Every
experiment block is recorded in a dedicated git commit; the provenance
table is in Section 10.

## 2. Environment and Configuration

### 2.1 Hardware and software

| Item | Value |
|---|---|
| Machine | HP Victus Gaming Laptop 16-s1xxx |
| OS | Windows 11 Home (10.0.26200) |
| CPU | AMD Ryzen 7 8845HS, 8 cores / 16 logical processors, 3.8 GHz |
| RAM | 15.31 GB |
| Java | OpenJDK 21.0.12.1 (Eclipse Temurin) |
| Build | Apache Maven 3.10.0 (wrapper), Spring Boot 4.0.8, Hibernate 7.2.24 |
| Transaction manager | Atomikos 6.0.1 (`transactions-jdbc` / `transactions-jta` jakarta, `transactions-spring-boot4-starter`) |
| PostgreSQL | 17.6 (x86_64-windows) |
| MySQL | 8.4.13 Community Server (Windows) |

### 2.2 Database settings

PostgreSQL (from `benchmarks/environment/environment-postgresql-20261205.md`):

| Setting | Value |
|---|---|
| `fsync` | on |
| `synchronous_commit` | on |
| `max_prepared_transactions` | 100 |
| `max_connections` | 100 |
| `shared_buffers` | 16384 x 8 kB (128 MB) |
| `work_mem` | 4096 kB |
| `wal_sync_method` | open_datasync |

MySQL (from `benchmarks/environment/environment-mysql-20261218.md`):

| Setting | Value |
|---|---|
| `innodb_flush_log_at_trx_commit` | 1 |
| `sync_binlog` | 1 |
| `log_bin` | ON |
| `innodb_buffer_pool_size` | 134,217,728 bytes (128 MB) |
| `max_connections` | 151 |
| `transaction_isolation` | REPEATABLE-READ |
| `character_set_server` | utf8mb4 |

Both engines therefore run in their fully durable configurations
(one durable commit write in PostgreSQL; InnoDB redo log plus binary
log in MySQL). Schema-only dumps of the test databases are in `db/`.

### 2.3 Atomikos and test profiles

- `com.atomikos.icatch.max_actives=100` (`src/test/resources/transactions.properties`).
- `com.atomikos.icatch.default_jta_timeout`: library default 10 s
  during the PostgreSQL blocks; set to 300 s from 2026-12-18 onward
  (MySQL/mixed blocks and diagnostics) because MySQL XA transactions
  under the ring workload could exceed the shorter limit.
- `com.atomikos.icatch.serial_jta_transactions=true` is the Atomikos
  default and was not changed.
- Test transaction-manager id `transaction-lab-distributed-tests`.
  Atomikos journal files (`tmlog*.log`) are written to the project
  root (`log_base_dir` defaults to `./`).
- Test profiles (all under `src/test/resources/`):
  `application-test.properties` (PostgreSQL single),
  `application-mysql-test.properties` (MySQL single),
  `application-distributed-test.properties` (PostgreSQL–PostgreSQL),
  `application-mysql-distributed-test.properties` (MySQL–MySQL),
  `application-mixed-distributed-test.properties` (MySQL accounts,
  PostgreSQL transfers).
- MySQL and mixed profiles set
  `hibernate.connection.handling_mode=DELAYED_ACQUISITION_AND_RELEASE_AFTER_TRANSACTION`
  for the accounts persistence unit and
  `distributed.datasource.borrow-timeout=300` (default in code: 30 s).
  Both are required for MySQL (Section 9).

## 3. Workload and Measurement Design

### 3.1 Application workload

The benchmark executes money transfers between bank accounts through
the application's transactional service. Each transfer:

1. locks the sender and receiver rows (`SELECT ... FOR UPDATE` in
   ascending id order, through the JPA repository);
2. checks the sender balance and updates both balances;
3. inserts a `transfers` row.

In single-database mode all three steps run in one local transaction
on one database. In distributed mode the accounts live in the accounts
database (Hibernate/JPA, XA resource `accountsXA`) and the transfer
record in the transfers database (JdbcTemplate, XA resource
`transfersXA`), coordinated by one Atomikos XA transaction.

Account pairs are chosen in one of two access patterns:

- `ring` (default, the historical workload): transfer index `i` uses
  `fromIndex = i % accountCount` and `toIndex = (i + 1) % accountCount`.
  Consecutive transfers always share an adjacent account.
- `random`: two distinct accounts chosen uniformly at random per
  transfer.

### 3.2 Metrics and statistics

- **Throughput (TPS):** successful transfers divided by the measured
  duration of the transfer phase.
- **Latency:** per-transfer wall time measured around the transfer
  call; average latency and nearest-rank percentiles (P50, P95, P99)
  are computed per run.
- **Aggregation:** for each configuration with 5 repetitions, the
  report gives the mean and the sample standard deviation (n−1
  denominator) of the per-run throughput, and the mean of the per-run
  latency metrics. Anchors use a single run and show no standard
  deviation.
- **Little's law** is used as a consistency check: thread count divided
  by mean throughput gives the mean latency that the system should
  exhibit if workers are queueing behind a fixed-rate point.

### 3.3 Experimental protocol

Uniform protocol across all blocks unless stated otherwise:

- 50,000 measured transfers per run, 2,000 warm-up transfers;
- 1,000 accounts, fixed transfer amount 10.00;
- 5 repetitions per configuration (anchors: 1);
- `ring` access pattern (default) or `random` where stated;
- pool size 20, 32 threads for focused blocks; thread count varied
  across 2, 8, 16, 32, 64 in the scaling blocks.

Operational controls:

- **Idle machine.** Measured runs were executed with no other workload
  on the host.
- **Measured runs unmonitored.** Monitoring was active only in the D5
  diagnostic blocks.
- **Reset before every distributed run** (`-ResetBetweenRuns`):
  `reset-test-data.ps1` deletes benchmark-created users/accounts,
  runs `VACUUM ANALYZE` (PostgreSQL) or `ANALYZE TABLE` (MySQL), and
  truncates the `transfers` table. Single-database runs self-clean via
  Hibernate `ddl-auto=create-drop`.
- **Anchors.** Where blocks span different sessions, an anchor run
  re-measures a reference configuration in the same session to
  quantify machine-state drift. Anchors are single runs.
- **Safety limits.** Benchmark futures time out after 30 minutes
  (warm-up) and 60 minutes (measured phase); JTA timeout 300 s from
  2026-12-18.

### 3.4 Correctness gate and data hygiene

Every run is accepted only if the benchmark test reports:
attempts = 50,000, successful = 50,000, failed = 0, and
`Balance consistency: VERIFIED` (sum of account balances unchanged to
the cent after the run). A failure aborts the driver. Each completed
block was committed to git in its own commit. Result CSVs use a decimal
comma; the parse recipe and caveats are in `benchmarks/README.md`.

## 4. Results — PostgreSQL

### 4.1 S1 — Single-database thread scaling (2026-12-05, 25 runs)

Pool size 20, 1,000 accounts, 5 repetitions per thread count.

| Threads | Mean TPS | Std | Mean latency | Mean P50 | Mean P95 | Mean P99 |
|---:|---:|---:|---:|---:|---:|---:|
| 2 | 2,450.15 | 158.48 | 0.82 ms | 0.67 ms | 1.55 ms | 2.06 ms |
| 8 | 6,140.59 | 68.60 | 1.30 ms | 1.18 ms | 2.75 ms | 4.32 ms |
| 16 | 7,521.23 | 279.28 | 2.13 ms | 1.66 ms | 5.09 ms | 7.44 ms |
| 32 | **8,764.80** | 158.15 | 3.65 ms | 2.76 ms | 9.03 ms | 16.16 ms |
| 64 | 8,353.62 | 596.09 | 7.69 ms | 4.59 ms | 23.25 ms | 49.08 ms |

Throughput saturates at 32 threads (~8.8k TPS). At 64 threads
throughput does not increase while the latency tail widens
(oversubscription).

### 4.2 S2 — Single-database pool scaling (2026-12-10, 10 runs + anchor)

32 threads, 1,000 accounts. The p20 row is a same-session anchor.

| Pool | Mean TPS | Std | Mean latency | Mean P50 | Mean P95 | Mean P99 |
|---:|---:|---:|---:|---:|---:|---:|
| 10 | 6,884.41 | 235.13 | 4.65 ms | 3.81 ms | 11.21 ms | 17.22 ms |
| 20 (anchor) | **8,149.89** | 295.93 | 3.93 ms | 3.02 ms | 9.81 ms | 16.63 ms |
| 40 | 7,956.83 | 134.58 | 4.02 ms | 2.94 ms | 10.74 ms | 16.19 ms |

Pool size 20 is the best of the three in this range. The anchor
(8,149.89 TPS) against S1's t32 measured five days earlier (8,764.80)
quantifies **−7.0% cross-session drift**, which is why later blocks use
same-session anchors.

### 4.3 D1 — Distributed PostgreSQL thread scaling (2026-12-10, 25 runs)

Distributed PostgreSQL–PostgreSQL, pool 20, 1,000 accounts, reset
before every run.

| Threads | Mean TPS | Std | Mean latency | Mean P50 | Mean P95 | Mean P99 |
|---:|---:|---:|---:|---:|---:|---:|
| 2 | 255.68 | 4.20 | 7.81 ms | 7.53 ms | 8.93 ms | 15.35 ms |
| 8 | 317.05 | 4.18 | 25.23 ms | 26.29 ms | 36.64 ms | 47.52 ms |
| 16 | 319.39 | 0.26 | 50.08 ms | 48.64 ms | 78.24 ms | 103.52 ms |
| 32 | **320.06** | 0.42 | 99.95 ms | 95.43 ms | 134.54 ms | 170.32 ms |
| 64 | 319.40 | 0.37 | 200.25 ms | 195.40 ms | 238.84 ms | 272.07 ms |

A flat plateau at ~320 TPS from 8 threads onward, with variance below
1 TPS at 16–64 threads, while latency grows linearly with thread
count. Little's law fits at every point (e.g. 32 / 0.09995 s = 320.2
TPS). This is the signature of a fixed-rate serialization point, not
of CPU saturation. Against the single-database t32 baseline (8,764.80
TPS), distributed throughput is 27.4× lower (3.65% of the single
baseline), with ~96 ms of added per-transaction latency
(3.65 → 99.95 ms).

### 4.4 D2 — Account cardinality (2026-12-10, 10 runs)

32 threads, pool 20, ring pattern. The a1000 reference is D1's t32 row.

| Accounts | Mean TPS | Std | Mean latency | Mean P50 | Mean P95 | Mean P99 |
|---:|---:|---:|---:|---:|---:|---:|
| 1,000 (D1 t32) | 320.06 | 0.42 | 99.95 ms | 95.43 ms | 134.54 ms | 170.32 ms |
| 5,000 | 321.28 | 2.08 | 99.57 ms | 95.12 ms | 134.14 ms | 169.54 ms |
| 10,000 | 320.93 | 1.92 | 99.68 ms | 95.24 ms | 134.93 ms | 170.43 ms |

Ten times more accounts leave throughput unchanged.

### 4.5 D3 — Access pattern, the decisive test (2026-12-10, 1 anchor + 5 runs)

32 threads, pool 20, 1,000 accounts. `random` selects two distinct
accounts uniformly per transfer, removing the ring adjacency. The ring
anchor was measured in the same hour.

| Pattern | Runs | Mean TPS | Std | Mean latency | Mean P50 | Mean P95 | Mean P99 |
|---|---:|---:|---:|---:|---:|---:|---:|
| ring (anchor) | 1 | 304.32 | — | 105.11 ms | 100.95 ms | 141.85 ms | 179.27 ms |
| **random** | 5 | **308.12** | 2.48 | 103.82 ms | 99.40 ms | 154.17 ms | 168.42 ms |

Randomising the access pattern does not break the plateau (+1.2%
against its own anchor). If row-lock contention were the binding
constraint, uncorrelated account pairs would raise throughput
substantially; they do not. The same-day drift between D1's t32
(320.06 TPS, 03:18) and the D3 anchor (304.32 TPS, 13:14) is −4.9%,
justifying the same-session anchor.

### 4.6 D4 — Distributed pool scaling (2026-12-13, 1 anchor + 10 runs)

32 threads, 1,000 accounts, ring pattern. The p20 row is a same-session
anchor.

| Pool | Runs | Mean TPS | Std | Mean latency | Mean P50 | Mean P95 | Mean P99 |
|---:|---:|---:|---:|---:|---:|---:|---:|
| 10 | 5 | 321.98 | 1.30 | 99.35 ms | 101.28 ms | 118.32 ms | 135.53 ms |
| 20 (anchor) | 1 | 324.28 | — | 98.65 ms | 94.11 ms | 131.67 ms | 165.78 ms |
| 40 | 5 | 319.15 | 8.77 | 100.30 ms | 86.97 ms | 149.45 ms | 210.64 ms |

Pool size does not move the plateau (total spread ~1.6%).

### 4.7 D5 — Monitored PostgreSQL diagnostics (2026-12-14, 2 runs)

The only PostgreSQL runs with monitoring active (1 s sampling with
`monitor-postgres.ps1` and `collect-pgstats.ps1`).

| Pattern | TPS | Latency | Blocking rows (BlockingPID=0) | `transactionid` wait samples | Prepared observations | Prepared age mean / max |
|---|---:|---:|---:|---:|---:|---|
| ring | 318.77 | 100.35 ms | 773 (771) | 169 | 2,396 | 16.05 / 55.14 ms |
| random | 320.55 | 99.79 ms | 57 (55) | 49 | 3,050 | 21.32 / 68.79 ms |

**Thirteen times more lock waiting under ring, at identical
throughput.** The `BlockingPID=0` rows correspond to prepared
transactions (2PC phase 1) acting as blockers: waiters queue behind
the coordinator's window rather than behind user-row lock holders. The
`pgstats` captures (`pg_stat_database` deltas, `pg_stat_wal`,
PostgreSQL process CPU) are stored in
`benchmarks/monitoring/d5-postgresql-ring-20261214-002653/` and
`benchmarks/monitoring/d5-postgresql-random-20261214-003810/`.

### 4.8 PostgreSQL 2PC phase timings (DEBUG run, 2026-12-16)

A dedicated diagnostic run (`run-2pc-debug.cmd`: 5,000 transfers, 500
warm-up, 32 threads, pool 20, 1,000 accounts, Atomikos DEBUG narrowed
to the phase-relevant packages `icatch.imp` and `datasource.xa`, native
file redirection) was parsed per transaction by `parse-2pc-phases.ps1`
into `benchmarks/phase-timings/2pc-phase-timings-postgresql.csv` (5,500
transactions joined; 4 branch enlistments, 2 prepares and 2 commits per
transaction). Phase definitions:

- **end → commit() invoked:** end of the last branch work to the
  application's JTA `commit()` call;
- **commit() → first prepare:** from the commit call to the first
  `XAResource.prepare`;
- **prepare span:** between the two resource prepares;
- **coordinator window:** last prepare to first commit;
- **commit span:** between the two resource commits;
- **total 2PC:** commit call to last resource commit.

Measured phase statistics (ms):

| Phase | Median | Mean | P95 |
|---|---:|---:|---:|
| end → commit() invoked | 0 | 0.04 | 0 |
| commit() → first prepare | 0 | 0.29 | 1 |
| prepare span | 0 | 0.25 | 1 |
| **coordinator window** | **20** | **33.16** | **43** |
| commit span | 0 | heavy-tailed | 1 |
| **total 2PC** | **21** | 359.89 | 46 |

Caveat: the DEBUG logging slows the run itself (effective ~19.5 TPS)
and inflates absolute magnitudes. The structural finding is what
matters: PostgreSQL's prepare and commit phases are sub-millisecond on
this machine, while the coordinator window between the last prepare
and the first commit carries essentially all of the 2PC path time. At
real load the same window appears from the database side as the
prepared-transaction age measured in D5 (~16–21 ms mean).

## 5. Results — MySQL and Heterogeneous

MySQL Server 8.4.13 with full durability (Section 2.2) was added on
2026-12-18. Three configurations were measured on the same machine and
protocol: single MySQL, distributed MySQL–MySQL, and heterogeneous
MySQL (accounts) – PostgreSQL (transfers).

### 5.1 S1-MYSQL — Single-database MySQL thread scaling (2026-12-18, 25 runs)

Pool 20, 1,000 accounts, ring pattern.

| Threads | Mean TPS | Std | Mean latency | Mean P50 | Mean P95 | Mean P99 |
|---:|---:|---:|---:|---:|---:|---:|
| 2 | 224.66 | 1.81 | 8.90 ms | 8.63 ms | 9.90 ms | 15.34 ms |
| 8 | 629.48 | 41.79 | 12.75 ms | 11.96 ms | 23.38 ms | 31.60 ms |
| 16 | 958.95 | 10.16 | 16.68 ms | 14.32 ms | 34.59 ms | 45.52 ms |
| 32 | **1,463.01** | 23.22 | 21.86 ms | 19.05 ms | 48.18 ms | 68.30 ms |
| 64 | 1,530.25 | 24.36 | 41.79 ms | 32.53 ms | 119.96 ms | 187.99 ms |

Single-database MySQL reaches ~1,500 TPS, about 6× below PostgreSQL's
8,765 TPS under equivalent durability. Each MySQL commit pays two
durable writes (InnoDB redo log + binary log) where PostgreSQL pays
one.

### 5.2 D1-MYSQL — Distributed MySQL–MySQL thread scaling (2026-12-18, 25 runs)

Pool 20, 1,000 accounts, ring pattern, reset before every run.

| Threads | Mean TPS | Std | Mean latency | Mean P50 | Mean P95 | Mean P99 |
|---:|---:|---:|---:|---:|---:|---:|
| 2 | 51.78 | 1.17 | 38.64 ms | 31.33 ms | 59.31 ms | 64.44 ms |
| 8 | 124.80 | 1.17 | 64.09 ms | 64.06 ms | 93.55 ms | 108.21 ms |
| 16 | 147.61 | 1.08 | 108.38 ms | 111.55 ms | 155.20 ms | 175.26 ms |
| 32 | **149.12** | 0.11 | 214.53 ms | 218.19 ms | 272.24 ms | 294.29 ms |
| 64 | 148.83 | 0.23 | 429.77 ms | 432.61 ms | 493.65 ms | 518.86 ms |

The same plateau signature at half the level: flat from 16 threads
with minimal variance, latency linear in thread count (Little's law:
32 / 0.21453 s = 149.2 TPS). Against single-database MySQL t32
(1,463.01 TPS) the distributed tax is 9.8×.

### 5.3 D1-MIXED — Heterogeneous thread scaling (2026-12-18, 25 runs)

Accounts on MySQL, transfers on PostgreSQL. Pool 20, 1,000 accounts,
ring pattern, reset before every run.

| Threads | Mean TPS | Std | Mean latency | Mean P50 | Mean P95 | Mean P99 |
|---:|---:|---:|---:|---:|---:|---:|
| 2 | 94.96 | 0.89 | 21.05 ms | 20.69 ms | 23.97 ms | 31.37 ms |
| 8 | 178.08 | 0.15 | 44.91 ms | 44.34 ms | 68.86 ms | 79.44 ms |
| 16 | 200.06 | 0.34 | 79.96 ms | 80.20 ms | 120.56 ms | 137.50 ms |
| 32 | **201.28** | 0.04 | 158.93 ms | 156.51 ms | 213.86 ms | 233.49 ms |
| 64 | 201.41 | 0.14 | 317.56 ms | 315.84 ms | 374.68 ms | 399.53 ms |

### 5.4 D5-MYSQL and D5-MIXED — Monitored diagnostics (2026-12-21, 2 + 2 runs)

Diagnostic runs with monitoring active. MySQL captures used
`monitor-mysql.ps1` (activity, `sys.innodb_lock_waits` lock-wait pairs,
`XA RECOVER` and `information_schema.innodb_trx` snapshots, and global
status deltas). Mixed captures additionally ran `monitor-postgres.ps1`
and `collect-pgstats.ps1` on the PostgreSQL side.

**MySQL–MySQL:**

| Pattern | TPS | Latency | MySQL lock-wait rows (samples) | XA PREPARE blocker rows | XA prepared observations | InnoDB transaction observations | InnoDB row-lock-waits delta sum |
|---|---:|---:|---:|---:|---:|---:|---:|
| ring | 148.51 | 215.41 ms | 1,778 (347) | 352 | 5,143 | 9,444 (age mean 0.09 s, max 1 s) | 48,495 |
| random | 148.41 | 215.55 ms | 104 (93) | 10 | 6,805 | 10,203 (age mean 0.08 s, max 1 s) | 2,636 |

**Heterogeneous MySQL (accounts) – PostgreSQL (transfers):**

| Pattern | TPS | Latency | MySQL lock-wait rows (samples) | XA PREPARE blocker rows | MySQL XA prepared observations | PostgreSQL blocking rows | PostgreSQL prepared observations (mean / max age) |
|---|---:|---:|---:|---:|---:|---:|---|
| ring | 200.53 | 159.53 ms | 1,401 (256) | 249 | 1,888 | 0 | 1,912 (21.46 / 78.91 ms) |
| random | 201.49 | 158.77 ms | 94 (80) | 3 | 2,522 | 0 | 2,541 (29.26 / 106.16 ms) |

The same pattern as PostgreSQL repeats in both configurations: the
ring workload produces an order of magnitude more lock waiting (17×
more lock-wait rows in MySQL–MySQL, 15× in the mixed configuration,
with XA prepares among the blockers) at **unchanged throughput**.
In the mixed configuration the contention appears on the MySQL
(accounts) side; the PostgreSQL transfers side shows no blocking rows
and no `transactionid` waits. `MysqldCpuSeconds` in the status files
is 0 because process CPU time could not be read for the `mysqld`
service on this host; the MySQL status files' column-order repair is
noted in `benchmarks/README.md`.

### 5.5 Phase timings across engines (2026-12-21)

The identical DEBUG + `parse-2pc-phases.ps1` procedure was repeated
for MySQL–MySQL and heterogeneous MySQL–PostgreSQL. Each pairing
joined 5,500 transactions (5,000 measured). Median (and P95) values
in ms:

| Phase | PostgreSQL–PostgreSQL | MySQL–MySQL | MySQL–PostgreSQL |
|---|---:|---:|---:|
| end → commit() invoked | 0 (0) | 0 (1) | 0 (1) |
| commit() → first prepare | 0 (1) | 19 (29) | 13 (23) |
| prepare span | 0 (1) | 20 (29) | 0 (2) |
| coordinator window | 20 (43) | 7 (21) | 20 (39) |
| commit span | 0 (1) | 20 (31) | 15 (25) |
| **total 2PC** | **21 (46)** | **67 (87)** | **50 (73)** |

The total per-transaction 2PC cost is monotonic across the three
engine pairings and inverted with respect to the plateau ordering:
21 ms → 320 TPS (PostgreSQL–PostgreSQL), 50 ms → 201 TPS (mixed),
67 ms → 149 TPS (MySQL–MySQL). The per-phase breakdown localises the
difference: PostgreSQL's prepare and commit phases are
sub-millisecond, whereas MySQL's prepare and commit phases each cost
~20 ms (two durable log writes per commit path: InnoDB redo log +
binary log). The heterogeneous configuration sits between the two
homogeneous ones: one heavy MySQL side plus one light PostgreSQL side.
The same DEBUG caveat applies: absolute values are inflated by
logging; the cross-engine ordering is the structural finding.

## 6. Cross-Engine Synthesis

| Configuration | Single t32 baseline | Distributed plateau (t32) | 2PC tax | t32 mean latency | Total 2PC (median) |
|---|---:|---:|---:|---:|---:|
| PostgreSQL–PostgreSQL | 8,764.80 TPS | 320.06 TPS | 27.4× | 99.95 ms | 21 ms |
| MySQL(accounts)–PostgreSQL(transfers) | — | 201.28 TPS | — | 158.93 ms | 50 ms |
| MySQL–MySQL | 1,463.01 TPS | 149.12 TPS | 9.8× | 214.53 ms | 67 ms |

Three independent observations support the same conclusion:

1. **Plateau ordering mirrors 2PC cost ordering.** Throughput at the
   plateau (320 → 201 → 149 TPS) decreases as total 2PC phase time
   increases (21 → 50 → 67 ms).
2. **Lock waiting changes with workload, not with throughput.** D3 and
   D5 show 13–17× more row-lock waiting under ring than under random
   in every configuration, with throughput unchanged.
3. **Single-database engines themselves differ by 6×** (PostgreSQL
   8,765 TPS vs MySQL 1,463 TPS at t32), consistent with the number
   of durable writes per commit. Distributed operation then pays the
   multi-phase commit path on top of the per-engine commit cost.

## 7. Verdict

| Hypothesis | Experiment | Result | Status |
|---|---|---|---|
| Row-lock contention (ring adjacency) dominates | D3 random vs ring anchor | 308.12 vs 304.32 TPS, same hour | **Rejected** |
| Contention is cardinality-driven | D2: accounts ×10 | flat 320–321 TPS | **Rejected** |
| Connection-pool saturation | D4: pools 10/40 | flat 319–322 TPS | **Rejected** |
| More threads help | D1: t2→t64 | flat from t8; latency ∝ threads | **Rejected** |
| XA/2PC coordination overhead is the binding constraint | D3+D2+D4 invariance; D5: 13× more lock waits, same TPS; phase timings: sub-ms PostgreSQL phases vs ~20 ms coordinator window; prepared age ~17 ms at real load | all consistent | **Confirmed** |

**Answer to the central question.** The ~320 TPS distributed
PostgreSQL ceiling is **not** caused by row-lock contention on
`bank_accounts`. It is the price of the 2PC coordination path: each
transaction pays a coordinator window (~20 ms between sub-millisecond
database phases), capping completion at ~320 TPS; worker latency grows
linearly with thread count as workers queue behind that point.
Relative to the single-database baseline the consistency tax is 27.4×
in throughput (8,765 → 320 TPS at 32 threads) or ~96 ms of additional
per-transaction latency (3.65 → 99.95 ms). The same mechanism governs
the other engine pairings: the heterogeneous plateau (201 TPS) sits
between the two homogeneous ones (320 and 149 TPS), tracking the
engines' commit-path costs.

**Future work.** Pinpointing the exact step inside the coordination
window that consumes the time (candidate explanations include the
Atomikos journal write and transaction-manager internal locking) is
left to future investigation. The confirmed conclusion — that the 2PC
coordination window is the binding constraint — does not depend on
that detail.

## 8. Validity and Limitations

- **Single host.** All measurements come from one laptop (idle during
  measured runs). Cross-session drift was measured (S2 anchor: −7.0%;
  D3 anchor: −4.9%) and controlled with same-session anchors; absolute
  numbers should not be generalised to other hardware.
- **DEBUG overhead.** Phase timings come from Atomikos DEBUG logging,
  which slows the run (effective ~19.5 TPS for PostgreSQL). Only
  relative phase structure and cross-engine ordering are interpreted.
- **Monitoring overhead.** D5 runs had 1 s monitoring active (separate
  database sessions) and are diagnostic single runs; their throughput
  matches the unmonitored plateau (318.8–320.6 TPS PostgreSQL at t32),
  indicating negligible interference.
- **Values in `mysql-status-*.csv`.** Column-order repair (see
  `benchmarks/README.md`) reordered values deterministically; no
  values were changed. `Com_commit` does not count XA commits, so
  `Innodb_row_lock_waits` deltas and the lock-wait captures were used.
- **Anchors have n = 1.** They are reference measurements for drift
  only, not distributional estimates.
- **Interpretation of the mixed configuration.** The heterogeneous
  block places only the accounts on MySQL; no second heterogeneous
  direction (PostgreSQL accounts, MySQL transfers) was measured.

## 9. Engineering Notes from the MySQL Integration

These findings are part of the reproducibility record:

- **MySQL Connector/J and XA suspend/resume.** Connector/J does not
  support the XA branch suspend/resume that Atomikos pooling triggers
  when Hibernate releases a JDBC connection after each statement
  (`XAER_INVAL` on resume). Fix: for MySQL accounts hold one physical
  connection per transaction
  (`hibernate.connection.handling_mode=DELAYED_ACQUISITION_AND_RELEASE_AFTER_TRANSACTION`,
  applied in the entity-manager factory only when the accounts URL is
  `jdbc:mysql://`).
- **Pool borrow timeout.** Under the ring workload the MySQL XA path
  keeps connections busy longer than the default 30 s borrow timeout;
  waiting threads raised "Connection pool exhausted". The timeout is
  parameterised (`distributed.datasource.borrow-timeout`; 300 s in the
  MySQL and mixed profiles).
- **JTA and benchmark timeouts.** For the same reason the benchmark
  futures were raised to 30/60 minutes and the JTA timeout to 300 s
  from 2026-12-18 onward (PostgreSQL blocks used the 10 s Atomikos
  default).
- **In-doubt XA transactions after forced kills.** A force-killed JVM
  can leave prepared transactions holding row locks; `clean-mysql-xa.ps1`
  lists them with `XA RECOVER` and rolls them back. On PostgreSQL the
  equivalent manual procedure is `ROLLBACK PREPARED '<gid>'`.

## 10. Data Provenance and Artifact Index

Each block folder under `benchmarks/results/` holds the result and
summary CSVs plus a `logs/` subfolder; monitoring sessions live under
`benchmarks/monitoring/`; phase-timing CSVs under
`benchmarks/phase-timings/`.

| Block | Date | Artifact folder (under `benchmarks/`) | Commit |
|---|---|---|---|
| PostgreSQL environment + schemas | 2026-12-05 | `environment/environment-postgresql-20261205.md`, `db/` | `132f5d4` |
| S1 — single PostgreSQL threads | 2026-12-05 | `results/s1-single-postgresql/` | `02515e2` |
| S2 — single PostgreSQL pool + anchor | 2026-12-10 | `results/s2-single-postgresql-pool/` | `05f0451` |
| D1 — distributed PostgreSQL threads | 2026-12-10 | `results/d1-distributed-postgresql/` | `a217c20` |
| D2 — distributed PostgreSQL cardinality | 2026-12-10 | `results/d2-distributed-postgresql-cardinality/` | `94e22f7` |
| D3 — distributed PostgreSQL access pattern | 2026-12-10 | `results/d3-distributed-postgresql-access-pattern/` | `e3f97ad` |
| D4 — distributed PostgreSQL pool + anchor | 2026-12-13 | `results/d4-distributed-postgresql-pool/` | `99e061d` |
| D5 — monitored PostgreSQL diagnostics + debug runner | 2026-12-14 | `results/d5-distributed-postgresql-monitored/`, `monitoring/d5-postgresql-*` | `e6ec2ba` |
| 2PC phase-timing parser + PostgreSQL timings | 2026-12-16 | `phase-timings/2pc-phase-timings-postgresql.csv` | `bb7d762` |
| MySQL + mixed integration | 2026-12-18 | `src/`, `db/schema-mysql-*`, `setup-mysql.ps1` | `7a8655c` |
| MySQL environment + schemas | 2026-12-18 | `environment/environment-mysql-20261218.md` | `89bb853` |
| S1-MYSQL | 2026-12-18 | `results/s1-single-mysql/` | `1f0b415` |
| D1-MYSQL | 2026-12-18 | `results/d1-distributed-mysql/` | `cddd6bb` |
| D1-MIXED | 2026-12-18 | `results/d1-distributed-mixed/` | `f7595e5` |
| MySQL debugging tools + monitoring | 2026-12-18/19 | `clean-mysql-xa.ps1`, `monitor-mysql.ps1`, `run-2pc-debug.cmd` | `cb84d1b`, `9fe4c28` |
| D5-MYSQL + D5-MIXED runs and captures | 2026-12-21 | `results/d5-distributed-mysql-monitored/`, `results/d5-distributed-mixed-monitored/`, `monitoring/d5-mysql-*`, `monitoring/d5-mixed-*` | `27d11e7`, `fe79d8a` |
| MySQL + mixed phase timings | 2026-12-21 | `phase-timings/2pc-phase-timings-mysql.csv`, `phase-timings/2pc-phase-timings-mixed.csv` | `feb76d6` |
| Curated dataset layout | 2026-12-22 | folder reorganization, path alignment, documentation | `c37bfee`, `34e887b`, this document |

Historical note: the pre-2026-12-04 dataset (November runs) is
preserved in git history at tag `baseline-2026-12-04`; failed
validation attempts and obsolete outputs are documented in
`benchmarks/README.md`. The full pre-curation development history is
retained at reference tag `archive/full-history-2026-12-21`.

# Evaluation of Systems for Consistent Access to Multiple Databases

### Design and performance evaluation of two-phase-commit distributed transactions across PostgreSQL and MySQL

---

## Abstract

The need to update data held in more than one database while
preserving the atomicity of the operation is a recurring problem in
multi-database applications. Two-phase commit (2PC), coordinated
through the XA interface, is the standard technology for this
purpose, but it adds coordination work to every transaction. This
work designs, implements and evaluates a two-database money-transfer
system built on Spring Boot, Hibernate and Atomikos XA over PostgreSQL
and MySQL, using a single-database implementation of the same business
workload as the baseline.

A controlled measurement campaign was carried out on one machine under
a fixed protocol: two access patterns (a deterministic ring and a
uniform random pattern), four engine pairings (PostgreSQL, MySQL,
MySQL–PostgreSQL, with PostgreSQL single-database baselines), thread
scaling up to 64 threads, pool size variations, account cardinality
variations and instrumented diagnostic runs with database monitoring,
Atomikos transaction logging and per-transaction phase timestamps.

The central question is how much of the distributed transaction
ceiling is caused by row-lock contention on the `bank_accounts` table
and how much by XA/2PC coordination overhead. The answer is
unambiguous: the distributed ceiling is **not** caused by row-lock
contention. Under 32 threads and 1,000 accounts, distributed
PostgreSQL plateaus at ~320 TPS while the single-database baseline
reaches ~8,765 TPS (a 27× consistency tax). Replacing the ring access
pattern with random account pairs leaves the plateau unchanged
(308 vs 304 TPS) although it reduces lock waiting by an order of
magnitude; increasing account cardinality tenfold and changing pool
size also leave the plateau unchanged. Per-transaction phase timings
show sub-millisecond PostgreSQL prepare and commit phases and a ~20 ms
coordinator window between them, matching the prepared-transaction age
observed at real load (~16–21 ms). The same mechanism generalises
across engines: total 2PC phase time is 21 ms on
PostgreSQL–PostgreSQL (320 TPS plateau), 50 ms on heterogeneous
MySQL–PostgreSQL (201 TPS) and 67 ms on MySQL–MySQL (149 TPS). The
work identifies the 2PC coordination window as the binding constraint
and provides a complete, reproducible evidence chain for the
evaluation.

---

## Contents

1. **Introduction** — context and motivation, problem statement,
   hypotheses, research question and objectives, contributions,
   organization.
2. **Background** — transactions and ACID, two-phase commit, the XA
   interface, Atomikos, engine XA facilities, queueing perspective,
   position of this work.
3. **System Design and Implementation** — architecture, data model,
   transaction modes, multi-engine support, benchmark harness,
   instrumentation.
4. **Methodology** — environment, hypotheses and experiment design,
   protocol, statistics, controls, threats to validity,
   reproducibility.
5. **Results** — single-database baselines, distributed PostgreSQL,
   diagnostics, multi-engine comparison, summary.
6. **Discussion** — hypothesis verdicts, interpretation, engineering
   findings, practical implications, limitations and future work.
7. **Conclusion**.
- **Appendix A** — Repository and document map.
- **Appendix B** — Artifact map.
- **Appendix C** — Operational summary.
- **References**.

---

## 1. Introduction

### 1.1 Context and motivation

Consistency across multiple databases arises whenever an application's
data are partitioned over more than one database: a money transfer
debits an account stored in one database and inserts a record in
another, and both actions must either happen together or not at all.
A local database transaction cannot span two databases. The
application must therefore rely on a distributed transaction
protocol, typically Two-Phase Commit (2PC), implemented over the XA
interface and coordinated by a transaction manager.

Distributed transactions preserve atomicity and durability, but they
add round trips, state changes and journal writes. Measuring that
overhead, and identifying whether it is dominated by database
contention or by the coordination protocol itself, is the purpose of
this thesis.

### 1.2 Problem statement and hypotheses

The system at the center of this thesis exhibits a large and
initially unexplained performance gap: the identical money-transfer
workload completes at roughly 8,800 transfers per second as a single
local PostgreSQL transaction, but only at roughly 320 transfers per
second when the accounts and the transfer records are split over two
PostgreSQL databases coordinated by Atomikos 2PC. A throughput tax of
more than twentyfold for the same business work on the same hardware
demands an explanation. Two hypotheses compete:

1. **H1 — Row-lock contention dominates.** The benchmark accesses
   accounts in a deterministic ring: consecutive transfers always share
   one adjacent account. Under 2PC, row-level locks are held from the
   first statement until the commit phase completes, potentially
   creating a lock convoy that serialises the workers. *If H1 holds*,
   removing the adjacency, diluting the collision probability or
   freeing concurrency must raise throughput, and lock waiting must
   co-vary with throughput.

2. **H2 — XA/2PC coordination overhead dominates.** The distributed
   transaction manager performs a two-phase protocol for every
   transaction; even without lock contention, coordination work could
   cap the transaction rate. *If H2 holds*, throughput must be
   invariant to workload shape and resource sizing, latency must grow
   linearly with worker count at the fixed rate (Little's law), and
   the per-transaction 2PC path must be the dominant, rate-setting
   cost whose magnitude tracks the ceiling.

Both hypotheses are falsifiable, and they generate different
predictions for the same experiment: Section 4.2 maps every
prediction to the experiment block that tests it, and Section 6.1
returns the verdicts.

### 1.3 Research question and objectives

The thesis is organised around one central question:

> How much of the distributed transaction throughput ceiling is caused
> by row-lock contention on `bank_accounts`, and how much by XA/2PC
> coordination overhead?

The objectives are:

1. to design and implement the two-database distributed transaction
   system for homogeneous PostgreSQL, homogeneous MySQL and
   heterogeneous MySQL–PostgreSQL configurations;
2. to design a controlled benchmark protocol that can discriminate
   between the contention and coordination explanations;
3. to measure single-database and distributed behaviour across engine
   pairings with uniform hardware and settings;
4. to collect direct diagnostic evidence (monitoring, prepared
   transactions, per-phase timestamps) for the observed bottleneck;
5. to derive and document a falsifiable conclusion.

### 1.4 Contributions

- A working two-database transfer application with Atomikos 2PC/XA on
  PostgreSQL and MySQL, including a failed-transaction injection
  facility and correctness checks for commit and rollback.
- An engine-agnostic XA configuration that runs PostgreSQL–PostgreSQL,
  MySQL–MySQL and heterogeneous MySQL–PostgreSQL from one code base,
  with provisioning and environment capture scripts.
- A uniform, reproducible benchmark protocol (warm-up, repetition,
  anchors for cross-session drift, test-data reset, correctness gate).
- Quantitative evidence that rules out row-lock contention, cardinality
  and pool size as the binding constraints in the PostgreSQL
  configuration, and identifies the 2PC coordination window as the
  bottleneck.
- A cross-engine evaluation showing the plateau ordering
  320 → 201 → 149 TPS across PostgreSQL–PostgreSQL,
  MySQL–PostgreSQL and MySQL–MySQL, consistent with per-transaction
  2PC phase costs of 21 → 50 → 67 ms.
- A documented record of MySQL integration findings and fixes
  (XA suspend/resume limitation of MySQL Connector/J, timeouts,
  in-doubt transaction cleanup).

### 1.5 Organization

Section 2 introduces the background on transactions, 2PC, XA and the
two database engines. Section 3 describes the system design and
implementation. Section 4 defines the experimental methodology and
controls. Section 5 reports the results; Section 6 discusses them and
answers the research question; Section 7 concludes. Appendices map the
repository and its artifacts and summarise the operational protocol.

---

## 2. Background

### 2.1 Transactions and ACID

A database transaction groups operations so that they execute as a
single unit with the properties of atomicity, consistency, isolation
and durability (ACID). Isolation is implemented with locks or
multi-version concurrency control. In this work accounts are locked
with `SELECT ... FOR UPDATE` (pessimistic write) and the two account
rows are always locked in ascending identifier order to avoid trivial
deadlocks between opposing transfers.

### 2.2 Distributed transactions and two-phase commit

When a transaction spans multiple databases, participants must agree
on its outcome. Two-phase commit proceeds in two phases:

1. **Prepare (phase 1).** The coordinator asks each participant to
   prepare. A participant that can commit durably records that fact
   (for example a prepared transaction entry in its transaction log)
   and answers YES; otherwise it answers NO.
2. **Commit (phase 2).** If all participants answered YES the
   coordinator records the decision and tells every participant to
   commit. If any participant answered NO, or the decision times out,
   all participants roll back.

After phase 1, a prepared transaction survives a crash: it holds locks
and can only be completed by the coordinator or by a recovery
procedure. The protocol guarantees atomicity but adds: a prepare round
trip for every participant, durable writes for the prepare and commit
state, and a coordinator decision window between the phases.

### 2.3 The XA interface

XA standardises the interaction between a transaction manager and
resource managers (databases). A transaction manager enlists XA
resources with `XAResource.start(end)` and drives them through
`prepare`, `commit` and `rollback`. The application uses XA data
sources instead of plain JDBC data sources when the JTA transaction
manager is Atomikos.

### 2.4 Transaction managers: Atomikos

Atomikos 6.0.1 (jakarta editions of `transactions-jdbc` and
`transactions-jta`, with the Spring Boot 4 starter in the
`distributed` Maven profile) is the transaction manager used here. It
maintains a transaction journal for recovery (by default
`transactions-defaults.properties` sets `log_base_dir=./` and
`log_base_name=tmlog`, so journal files appear as `tmlog*.log` in the
working directory), and exposes `AtomikosDataSourceBean` pools around
XA data sources.

The configuration used in the experiments (detailed in Section 4) is
deliberately close to defaults:

- `com.atomikos.icatch.max_actives=100` (test
  `transactions.properties`);
- JTA transaction timeout: 10 s (the Atomikos default) in the
  PostgreSQL experiments; 300 s in the MySQL and mixed experiments and
  in diagnostic runs, where MySQL XA transactions under the ring
  workload can exceed the shorter limit;
- `serial_jta_transactions=true` (Atomikos default) left unchanged;
- test transaction-manager id `transaction-lab-distributed-tests`.

### 2.5 PostgreSQL and MySQL XA facilities

PostgreSQL implements XA through prepared transactions: a transaction
that has been prepared appears in `pg_prepared_xacts` and holds its
locks until `COMMIT PREPARED` or `ROLLBACK PREPARED`. The server
setting `max_prepared_transactions` (set to 100 here) must be positive.

MySQL (InnoDB) implements XA with `XA START`, `XA END`, `XA PREPARE`,
`XA COMMIT` and `XA ROLLBACK`; a prepared transaction is visible in
`XA RECOVER` and InnoDB's `information_schema.innodb_trx`. With
`innodb_flush_log_at_trx_commit=1` and `sync_binlog=1` and binary
logging enabled, each commit path performs durable writes to both the
InnoDB redo log and the binary log. In this work both engines are
configured for full durability, as documented in Section 4.

### 2.6 Queueing perspective

Little's law (`L = lambda W`) relates the average number of in-system
workers `L`, the completion rate `lambda` and the average time spent
`W`. With concurrency `L` fixed to the number of worker threads, a
measured throughput `lambda` predicts an average latency
`W = L / lambda`. If a single fixed-rate point limits completions,
doubling `L` doubles `W` while `lambda` stays constant. This
prediction is used as a consistency check of the measurements and to
reason about the plateau; applied inside a single processing stage, it
also yields the average number of transactions simultaneously inside
that stage (`L_stage = lambda W_stage`).

### 2.7 Position of this work

This is an experimental evaluation study: it does not propose a new
protocol or a new transaction manager. It implements a reference
two-database application over established technologies (Spring Boot,
Hibernate, Atomikos, XA, PostgreSQL, MySQL), and designs experiments
that isolate the source of the distributed overhead. The contribution
is the controlled evidence that distinguishes contention from
coordination, and the cross-engine comparison.

---

## 3. System Design and Implementation

### 3.1 Architecture overview

The application is a Spring Boot 4.0.8 application (Java 21) with
domain entities, repositories, services and REST controllers. The same
business logic runs in two transaction modes selected by Spring
profiles and the Maven `distributed` profile:

- **Single-database mode** (`test` profile in tests, default profile
  in the application): all data in one PostgreSQL or MySQL database
  with local JDBC transactions (HikariCP pool).
- **Distributed mode** (`distributed` profile plus a datasource
  profile): accounts in one database (JPA/Hibernate) and transfer
  records in a second database (JdbcTemplate), both XA resources
  coordinated by Atomikos.

The distributed datasource configuration is engine-agnostic:

| Profile | Accounts database | Transfers database |
|---|---|---|
| `distributed-test` | PostgreSQL | PostgreSQL |
| `mysql-distributed-test` | MySQL | MySQL |
| `mixed-distributed-test` | MySQL | PostgreSQL |

Single-database MySQL uses the `mysql-test` profile.

### 3.2 Data model

The relational model is identical in the two databases of the
distributed mode where appropriate (schema-only dumps in `db/`):

- `users(id, name, email)` with a unique constraint on `email`;
- `bank_accounts(id, balance NUMERIC/DECIMAL(19,2), user_id)` with a
  foreign key to `users`;
- `transfers(id, from_account_id, to_account_id, amount, created_at)`
  in the transfers database (no cross-database foreign key).

The accounts database holds `users` and `bank_accounts`; the transfers
database holds `transfers`. Account rows are locked with
`@Lock(PESSIMISTIC_WRITE)` in `BankAccountRepository.findByIdForUpdate`
and the service locks the smaller account identifier first.

### 3.3 Single-database mode

`TransferService` implements `TransferOperations` for the single
database: it verifies that source and destination differ, locks both
accounts in ascending id order, checks the balance, withdraws,
deposits and inserts a `Transfer` row via `TransferRepository`, all
inside one `@Transactional` method. A hook `afterDebit()` provides a
failure-injection point for rollback tests.

### 3.4 Distributed two-database mode (Atomikos)

`DistributedTransferService` (profile `distributed`) implements the
same interface. Its steps are:

1. validate distinct accounts and choose the ascending lock order;
2. read and lock both accounts through
   `accountRepository.findByIdForUpdate` (Hibernate, XA resource
   `accountsXA`);
3. validate the balance, apply withdrawal and deposit to the managed
   entities and call `EntityManager.flush()` to push the updates to
   the accounts database;
4. optionally call `failureInjector.afterAccountsUpdated()`;
5. insert a row into `transfers` with a `JdbcTemplate` on the
   transfers `DataSource` (`transfersXA`), using a generated-key
   `PreparedStatement`;
6. optionally call `failureInjector.afterTransferInserted()`;
7. return a `TransferResponse`. The Atomikos transaction manager
   commits the single JTA transaction at method completion.

The JTA transaction manager is verified at start-up by
`DistributedTransactionVerifier`, which asserts that the configured
transaction manager is a Spring `JtaTransactionManager` and prints
`JTA Transaction Manager: VERIFIED`.

#### 3.4.1 Datasources

`DistributedDataSourceConfig` (profile `distributed`) defines two
`AtomikosDataSourceBean` instances:

- `accountsDataSource` (primary, unique resource name `accountsXA`);
- `transfersDataSource` (unique resource name `transfersXA`).

Each wraps an XA data source returned by the factory
`createXaDataSource(url, username, password)`: `MysqlXADataSource` when
the JDBC URL starts with `jdbc:mysql://`, otherwise
`PGXADataSource`. Pool settings: `minPoolSize = min(5, poolSize)`,
`maxPoolSize = poolSize`, `borrowConnectionTimeout` from
`distributed.datasource.borrow-timeout` (default 30 s; 300 s in the
MySQL and mixed profiles).

#### 3.4.2 Accounts persistence and JPA configuration

`DistributedJpaConfig` builds the `entityManagerFactory` manually with
the accounts data source as JTA data source, a
`HibernateJpaVendorAdapter` whose database platform comes from
`distributed.datasource.accounts.dialect` (default
`org.hibernate.dialect.PostgreSQLDialect`), and the entities `User`
and `BankAccount` in a persistence unit named `accounts`. Hibernate
property customisers are applied, and when the accounts URL is MySQL
the property
`hibernate.connection.handling_mode = DELAYED_ACQUISITION_AND_RELEASE_AFTER_TRANSACTION`
is set (see Section 6.3 for the reason).

#### 3.4.3 Failure injection and correctness semantics

`DistributedFailureInjector` defines two hooks:
`afterAccountsUpdated()` and `afterTransferInserted()`. The production
implementation is a no-op. The test implementation
`TestDistributedFailureInjector` (profile `distributed-test`) can
throw at either point, allowing `DistributedTransferIntegrationTest`
to assert:

- a normal transfer commits changes in both databases (balances
  1000→900, 500→600 and one transfer row);
- a failure after the accounts update leaves both balances unchanged
  and inserts no transfer (rollback of the accounts work);
- a failure after the transfer insert rolls back both the accounts
  update and the inserted transfer.

Single-database rollback is checked by
`TransferRollbackIntegrationTest` (failure after debit) and
double-spend prevention by `TransferConcurrencyIntegrationTest` (two
concurrent transfers of 700 from a 1000 balance: exactly one succeeds).

### 3.5 Multi-engine support

Supporting MySQL and heterogeneous pairs rests on three changes:

1. **Engine-agnostic XA data source factory.** The JDBC URL scheme
   selects `PGXADataSource` or `MysqlXADataSource` (Section 3.4.1).
2. **Dialect selected by property.**
   `distributed.datasource.accounts.dialect`
   (`PostgreSQLDialect` default; `MySQLDialect` in the MySQL/mixed
   test profiles). The transfers side is plain SQL (JdbcTemplate) and
   works on both engines unchanged.
3. **Profiles and MySQL integration fixes**:
   - `application-mysql-test.properties` for single MySQL;
   - `application-mysql-distributed-test.properties` for
     MySQL–MySQL;
   - `application-mixed-distributed-test.properties` for MySQL
     accounts plus PostgreSQL transfers;
   - the per-transaction connection handling and 300 s borrow timeout
     in the MySQL/mixed profiles;
   - `setup-mysql.ps1` for one-time provisioning;
   - engine-aware test-data reset (`reset-test-data.ps1` with
     `-AccountsEngine` / `-TransfersEngine` options; `VACUUM ANALYZE`
     on PostgreSQL, `ANALYZE TABLE` on MySQL).

`run-benchmarks.ps1` exposes the configurations as modes `single`,
`single-mysql`, `distributed`, `distributed-mysql` and
`distributed-mixed`, selects the Spring profiles automatically, and
invokes the reset script with the matching engines.

### 3.6 Benchmark harness

`TransferPerformanceBenchmark` (a JUnit test run through Maven Surefire
by `run-benchmarks.ps1`) measures the transactional service directly
without HTTP:

- creates one benchmark user (`benchmark-<uuid>@example.com`) and
  `accountCount` accounts with balance 10,000.00;
- runs `warmupCount` transfers on a thread pool of `threadCount`
  threads;
- runs `transferCount` measured transfers on a new fixed thread pool
  and records per-transfer latency with `System.nanoTime()`;
- computes throughput as successful transfers divided by the measured
  duration, and mean latency and P50/P95/P99 (nearest rank) from the
  per-transfer latencies;
- verifies the correctness gate: all attempts accounted for, zero
  failures, and the sum of all account balances equal to the initial
  total (`Balance consistency: VERIFIED`).

Benchmark arguments (system properties): `benchmark.threads`,
`benchmark.transfers`, `benchmark.accounts`, `benchmark.warmup`,
`benchmark.pool-size`, `benchmark.pattern` (`ring` default or
`random`). The pair selection is implemented in `selectAccountPair`:

- `ring`: `from = i % accountCount`, `to = (i + 1) % accountCount`;
- `random`: `from` uniform over all accounts, `to` uniform over the
  remaining `accountCount − 1` accounts (two distinct accounts).

The mode-specific datasource assertions verify that the XA pool
maximum size equals the requested pool size.

### 3.7 Instrumentation

All tools are in the repository root (details in `COMMANDS.md`):

- `monitor-postgres.ps1` — 1 s sampling of `pg_stat_activity` into
  activity, blocking-pairs (via `pg_blocking_pids`, with a `LEFT JOIN`
  preserving blocker pid 0 for prepared transactions) and prepared
  transaction CSVs;
- `monitor-mysql.ps1` — 1 s sampling of MySQL activity
  (`information_schema.processlist`), lock waits
  (`sys.innodb_lock_waits`), `XA RECOVER` and `innodb_trx` rows, and
  global-status deltas;
- `collect-pgstats.ps1` — `pg_stat_database` and `pg_stat_wal`
  cumulative counters and deltas plus PostgreSQL process CPU;
- `run-2pc-debug.cmd` and `parse-2pc-phases.ps1` — an Atomikos DEBUG
  run with native file redirection, then per-transaction reconstruction
  of 2PC phases from the log (5,500 transactions joined per engine
  pairing);
- `capture-environment.ps1`, `capture-mysql-environment.ps1` — server
  version, settings and schema dumps.

---

## 4. Methodology

### 4.1 Environment

All measurements were performed on one machine: HP Victus laptop,
AMD Ryzen 7 8845HS (8 cores / 16 logical, 3.8 GHz), 15.31 GB RAM,
Windows 11 Home (10.0.26200). Software: Java 21.0.12.1 (Temurin),
Maven 3.10.0, Spring Boot 4.0.8, Hibernate 7.2.24, Atomikos 6.0.1,
PostgreSQL 17.6, MySQL 8.4.13.

Durability settings are listed in Section 2.5 and in `BENCHMARKS.md`;
they are recorded in the environment captures
`benchmarks/environment/environment-postgresql.md` and
`benchmarks/environment/environment-mysql.md`.

### 4.2 Hypotheses, predictions and experiment design

The evaluation is organised as twelve experiment blocks. Each block
varies exactly one factor; together the blocks cover every prediction
that distinguishes H1 from H2:

| Block | Mode | Configuration | Purpose |
|---|---|---|---|
| S1 | single | PostgreSQL, threads 2–64 | single baseline and thread scaling |
| S2 | single | PostgreSQL, t32, pool 10/20/40 (p20 anchor) | pool scaling |
| D1 | distributed | PostgreSQL, threads 2–64 | distributed plateau |
| D2 | distributed | PostgreSQL, t32, accounts 5,000/10,000 (1,000 from D1) | cardinality control |
| D3 | distributed | PostgreSQL, t32, ring anchor vs random | decisive access-pattern test |
| D4 | distributed | PostgreSQL, t32, pool 10/20/40 (p20 anchor) | pool control |
| D5 | distributed | PostgreSQL, t32, ring and random with monitoring | diagnostic locks/prepared |
| S1-MYSQL | single | MySQL, threads 2–64 | MySQL single baseline |
| D1-MYSQL | distributed | MySQL–MySQL, threads 2–64 | MySQL homogeneous plateau |
| D1-MIXED | distributed | MySQL accounts + PostgreSQL transfers, threads 2–64 | heterogeneous plateau |
| D5-MYSQL | distributed | MySQL–MySQL, t32, ring and random with monitoring | MySQL diagnostics |
| D5-MIXED | distributed | mixed, t32, ring and random with monitoring on both sides | heterogeneous diagnostics |

Auxiliary experiments: 2PC phase-timing runs with Atomikos DEBUG for
each of the three pairings (5,000 measured transfers each).

The predictions and their tests:

| Hypothesis | Prediction | Test | Outcome (Section 5) |
|---|---|---|---|
| H1 | Removing ring adjacency (random pairs) raises throughput | D3 | Plateau unchanged: random 308.12 vs ring anchor 304.32 TPS — **rejected** |
| H1 | Diluting collisions (accounts ×10) raises throughput | D2 | Plateau unchanged: 320–321 TPS — **rejected** |
| H1 | Freeing concurrency (pool 10–40) raises throughput | D4 | Plateau unchanged: 319–324 TPS — **rejected** |
| H1 | Lock waiting co-varies with throughput | D5, D5-MYSQL, D5-MIXED | Lock waiting changes 13–17× between patterns; throughput does not change — **rejected** |
| H2 | Throughput invariant to workload shape and sizing | D3, D2, D4 | Invariant — **supported** |
| H2 | Latency grows linearly with threads at the fixed rate (Little's law) | D1, D1-MYSQL, D1-MIXED | Exact fits at every plateau point — **supported** |
| H2 | The 2PC path is the rate-setting cost; cross-engine 2PC cost ordering mirrors plateau ordering | Phase timings, all blocks | 21 → 50 → 67 ms vs 320 → 201 → 149 TPS — **supported** |
| H2 | The coordinator window is visible from the database side | D5 | Prepared transactions continuously present, ~16–21 ms each — **supported** |

### 4.3 Experimental protocol

Unless stated otherwise every measured run uses:

- 50,000 measured transfers, 2,000 warm-up transfers;
- 1,000 accounts and transfer amount 10.00;
- 5 repetitions per configuration (anchors: 1);
- distributed runs: test data reset before every run
  (`-ResetBetweenRuns`); single runs rely on `create-drop`;
- measured runs without monitoring; monitoring only in the D5 blocks.

### 4.4 Statistical treatment

Per configuration: mean and sample standard deviation (n−1) of the
five per-run throughput values; mean of the per-run average latency
and percentiles. Anchors are single runs. The result CSVs contain all
per-run values; `BENCHMARKS.md` and the analysis tables contain the
aggregates.

### 4.5 Experimental controls

- **One variable at a time.** Each block changes a single factor
  (threads, pool, accounts, access pattern) with the remaining
  parameters at the protocol values.
- **Same-session anchors.** S2 re-measures p20 in the same session as
  p10/p40; D3 has a same-session ring anchor; D4 a same-session p20
  anchor. Observed cross-session drift: −7.0% (S2 anchor vs S1 t32),
  −4.9% (D3 anchor vs D1 t32); the D4 anchor (324.28 TPS) stays
  within the D1 plateau range.
- **Unmonitored measurement.** Monitoring is enabled only in D5; the
  D5 PostgreSQL TPS (318.8–320.6) matches the unmonitored plateau.
- **Reset before each distributed run** removes accumulated test data.
- **Correctness gate** on every run (zero failures, balance
  conservation).
- **Order-of-magnitude replication.** 5 repeats per configuration;
  D1–D4 show standard deviations of the same order as session
  variation, which is reported alongside means.

### 4.6 Threats to validity

- **Single machine.** Results are absolute only for this laptop; the
  reported comparison is valid because all configurations share the
  same host. Cross-session drift is measured and was controlled with
  anchors.
- **Small sample.** Five repetitions per configuration suffice to
  distinguish the plateau (320 vs 304–324 TPS across sessions) from
  single-database throughput (8,765 TPS), but fine-grained effects
  under a few percent are within noise.
- **DEBUG overhead.** Atomikos DEBUG slows the phase-timing runs
  drastically; only the relative phase structure and ordering across
  engine pairings are used.
- **Thread scheduling.** Maven/Surefire run on a laptop with power
  management and background OS activity; measured variance includes
  these effects.
- **One heterogeneous direction.** Only MySQL accounts + PostgreSQL
  transfers was measured; the reverse pairing is not covered.

### 4.7 Reproducibility

The repository contains the complete source, the experiment matrix,
the driver and analysis scripts, and the curated dataset. Environment
captures (`benchmarks/environment/`), schema dumps (`db/`) and the
dataset layout with file formats and known caveats
(`benchmarks/README.md`) document everything required to re-run or
audit the evaluation. The full result tables with per-run statistics
are in `BENCHMARKS.md`; the operational commands are in `COMMANDS.md`.

---

## 5. Results

All numbers below are aggregated from the curated dataset;
`BENCHMARKS.md` contains the full tables and caveats. Values are mean
± sample standard deviation over five runs unless marked "anchor"
(one run).

### 5.1 Single-database baselines

#### 5.1.1 PostgreSQL (S1, S2)

| Threads | Mean TPS | Std | Mean latency | Mean P95 | Mean P99 |
|---:|---:|---:|---:|---:|---:|
| 2 | 2,450.15 | 158.48 | 0.82 ms | 1.55 ms | 2.06 ms |
| 8 | 6,140.59 | 68.60 | 1.30 ms | 2.75 ms | 4.32 ms |
| 16 | 7,521.23 | 279.28 | 2.13 ms | 5.09 ms | 7.44 ms |
| 32 | **8,764.80** | 158.15 | 3.65 ms | 9.03 ms | 16.16 ms |
| 64 | 8,353.62 | 596.09 | 7.69 ms | 23.25 ms | 49.08 ms |

Pool scaling at 32 threads: p10 6,884.41 ± 235.13 TPS; p20 anchor
8,149.89 ± 295.93 TPS; p40 7,956.83 ± 134.58 TPS. Pool 20 is optimal
in this range; the p20 anchor versus S1 t32 measures −7.0% drift.

#### 5.1.2 MySQL (S1-MYSQL)

| Threads | Mean TPS | Std | Mean latency | Mean P95 | Mean P99 |
|---:|---:|---:|---:|---:|---:|
| 2 | 224.66 | 1.81 | 8.90 ms | 9.90 ms | 15.34 ms |
| 8 | 629.48 | 41.79 | 12.75 ms | 23.38 ms | 31.60 ms |
| 16 | 958.95 | 10.16 | 16.68 ms | 34.59 ms | 45.52 ms |
| 32 | **1,463.01** | 23.22 | 21.86 ms | 48.18 ms | 68.30 ms |
| 64 | 1,530.25 | 24.36 | 41.79 ms | 119.96 ms | 187.99 ms |

Single-database MySQL reaches ~1,500 TPS, about 6× lower than
PostgreSQL's 8,765 TPS on the same host and protocol.

### 5.2 Distributed PostgreSQL (D1–D4)

**D1 — thread scaling (25 runs).**

| Threads | Mean TPS | Std | Mean latency | Mean P95 | Mean P99 |
|---:|---:|---:|---:|---:|---:|
| 2 | 255.68 | 4.20 | 7.81 ms | 8.93 ms | 15.35 ms |
| 8 | 317.05 | 4.18 | 25.23 ms | 36.64 ms | 47.52 ms |
| 16 | 319.39 | 0.26 | 50.08 ms | 78.24 ms | 103.52 ms |
| 32 | **320.06** | 0.42 | 99.95 ms | 134.54 ms | 170.32 ms |
| 64 | 319.40 | 0.37 | 200.25 ms | 238.84 ms | 272.07 ms |

The plateau is flat at ~320 TPS from 8 threads onward (variance below
1 TPS at 16–64 threads) and latency is proportional to thread count.
Little's law fits: 32 / 0.09995 s = 320.2 TPS. The distributed tax
relative to the single-database t32 baseline is 27.4× in throughput
(8,764.80 → 320.06 TPS) and ~96 ms of added latency (3.65 → 99.95 ms).

**D2 — account cardinality (10 runs, 32 threads).**

| Accounts | Mean TPS | Std | Mean latency |
|---:|---:|---:|---:|
| 1,000 (D1 t32) | 320.06 | 0.42 | 99.95 ms |
| 5,000 | 321.28 | 2.08 | 99.57 ms |
| 10,000 | 320.93 | 1.92 | 99.68 ms |

Ten times more accounts leave the plateau unchanged.

**D3 — access pattern (1 ring anchor + 5 random runs, 32 threads).**

| Pattern | Mean TPS | Std | Mean latency |
|---|---:|---:|---:|
| ring (anchor, same session) | 304.32 | — | 105.11 ms |
| **random** | **308.12** | 2.48 | 103.82 ms |

Randomising the access pattern does not break the plateau (+1.2%
against its anchor). The ring workload does produce more lock
contention, as D5 shows, but contention is not the throughput limit.

**D4 — pool scaling (1 anchor + 10 runs, 32 threads).**

| Pool | Mean TPS | Std | Mean latency |
|---:|---:|---:|---:|
| 10 | 321.98 | 1.30 | 99.35 ms |
| 20 (anchor, same session) | 324.28 | — | 98.65 ms |
| 40 | 319.15 | 8.77 | 100.30 ms |

Pool size does not move the plateau (spread ~1.6%).

### 5.3 Diagnostics for PostgreSQL (D5 and phase timings)

**D5 — monitored runs (one ring and one random run).**

| Pattern | TPS | Latency | Blocking rows (BlockingPID=0) | `transactionid` wait samples | Prepared observations | Prepared age mean / max |
|---|---:|---:|---:|---:|---:|---|
| ring | 318.77 | 100.35 ms | 773 (771) | 169 | 2,396 | 16.05 / 55.14 ms |
| random | 320.55 | 99.79 ms | 57 (55) | 49 | 3,050 | 21.32 / 68.79 ms |

The ring run shows **13× more blocking rows** than the random run at
identical throughput. Blockers with `BlockingPID = 0` are prepared
transactions: workers wait behind the 2PC coordinator rather than
behind user-row lock holders. Prepared transactions last ~16–21 ms on
average, short-lived but continuously present.

**2PC phase timings (Atomikos DEBUG, 5,500 transactions joined).**

| Phase | Median | Mean | P95 |
|---|---:|---:|---:|
| end of branch work → `commit()` invoked | 0 ms | 0.04 ms | 0 ms |
| `commit()` → first prepare | 0 ms | 0.29 ms | 1 ms |
| prepare span | 0 ms | 0.25 ms | 1 ms |
| **coordinator window (last prepare → first commit)** | **20 ms** | **33.16 ms** | **43 ms** |
| commit span | 0 ms | heavy-tailed | 1 ms |
| **total 2PC** | **21 ms** | 359.89 ms | 46 ms |

PostgreSQL's prepare and commit phases are sub-millisecond; the ~20 ms
coordinator window between the two database phases accounts for
essentially all of the 2PC path time. The same window is visible from
the database side as the prepared-transaction age in D5. (Absolute
values in the DEBUG run are inflated by logging; the structural
conclusion is what matters.)

### 5.4 Multi-engine results

**D1-MYSQL — MySQL–MySQL thread scaling (25 runs).**

| Threads | Mean TPS | Std | Mean latency | Mean P95 | Mean P99 |
|---:|---:|---:|---:|---:|---:|
| 2 | 51.78 | 1.17 | 38.64 ms | 59.31 ms | 64.44 ms |
| 8 | 124.80 | 1.17 | 64.09 ms | 93.55 ms | 108.21 ms |
| 16 | 147.61 | 1.08 | 108.38 ms | 155.20 ms | 175.26 ms |
| 32 | **149.12** | 0.11 | 214.53 ms | 272.24 ms | 294.29 ms |
| 64 | 148.83 | 0.23 | 429.77 ms | 493.65 ms | 518.86 ms |

Flat from 16 threads at ~149 TPS; Little's law: 32 / 0.21453 s = 149.2
TPS. Against single MySQL t32 (1,463.01 TPS) the tax is 9.8×.

**D1-MIXED — heterogeneous MySQL (accounts) – PostgreSQL (transfers)
(25 runs).**

| Threads | Mean TPS | Std | Mean latency | Mean P95 | Mean P99 |
|---:|---:|---:|---:|---:|---:|
| 2 | 94.96 | 0.89 | 21.05 ms | 23.97 ms | 31.37 ms |
| 8 | 178.08 | 0.15 | 44.91 ms | 68.86 ms | 79.44 ms |
| 16 | 200.06 | 0.34 | 79.96 ms | 120.56 ms | 137.50 ms |
| 32 | **201.28** | 0.04 | 158.93 ms | 213.86 ms | 233.49 ms |
| 64 | 201.41 | 0.14 | 317.56 ms | 374.68 ms | 399.53 ms |

**D5-MYSQL and D5-MIXED — monitored diagnostics (one ring and one
random run each).**

| Configuration | Pattern | TPS | Latency | MySQL lock-wait rows (samples) | XA PREPARE blocker rows | XA prepared observations | Other-side prepared observations |
|---|---|---:|---:|---:|---:|---:|---|
| MySQL–MySQL | ring | 148.51 | 215.41 ms | 1,778 (347) | 352 | 5,143 | — |
| MySQL–MySQL | random | 148.41 | 215.55 ms | 104 (93) | 10 | 6,805 | — |
| MySQL + PostgreSQL | ring | 200.53 | 159.53 ms | 1,401 (256) | 249 | 1,888 | 1,912 (PostgreSQL; mean 21.46, max 78.91 ms) |
| MySQL + PostgreSQL | random | 201.49 | 158.77 ms | 94 (80) | 3 | 2,522 | 2,541 (PostgreSQL; mean 29.26, max 106.16 ms) |

The ring pattern again produces an order of magnitude more lock
waiting (17× more lock-wait rows in MySQL–MySQL, 15× in the mixed
configuration) with the same throughput. In the mixed configuration,
waiting occurs on the MySQL accounts side (XA prepares among the
blockers); the PostgreSQL transfers side shows no blocking rows. The
InnoDB row-lock-waits delta sum in the status capture is 48,495 for
MySQL ring versus 2,636 for random, and 40,620 versus 2,477 in the
mixed block.

**Phase timings across engines (medians, ms; 5,500 transactions per
pairing).**

| Phase | PostgreSQL–PostgreSQL | MySQL–MySQL | MySQL–PostgreSQL |
|---|---:|---:|---:|
| end → `commit()` invoked | 0 | 0 | 0 |
| `commit()` → first prepare | 0 | 19 | 13 |
| prepare span | 0 | 20 | 0 |
| coordinator window | 20 | 7 | 20 |
| commit span | 0 | 20 | 15 |
| **total 2PC** | **21** | **67** | **50** |

The total per-transaction 2PC cost is monotonic across engine pairings
and inverted with respect to the throughput plateau: 21 ms → 320 TPS
(PostgreSQL–PostgreSQL), 50 ms → 201 TPS (mixed), 67 ms → 149 TPS
(MySQL–MySQL). The per-phase breakdown localises the difference:
PostgreSQL phases are sub-millisecond, whereas every MySQL prepare and
commit phase costs ~20 ms (InnoDB redo log + binary log durable
writes). The heterogeneous configuration sits between the two
homogeneous ones — one heavy MySQL side plus one light PostgreSQL
side.

### 5.5 Summary of results

| Configuration | Single t32 | Distributed plateau (t32) | 2PC tax | t32 mean latency | Total 2PC (median) |
|---|---:|---:|---:|---:|---:|
| PostgreSQL–PostgreSQL | 8,764.80 TPS | 320.06 TPS | 27.4× | 99.95 ms | 21 ms |
| MySQL(accounts)–PostgreSQL(transfers) | — | 201.28 TPS | — | 158.93 ms | 50 ms |
| MySQL–MySQL | 1,463.01 TPS | 149.12 TPS | 9.8× | 214.53 ms | 67 ms |

Independent of engine pairing, the plateau is flat from 8–16 threads
onward, latency grows linearly with thread count, and Little's law
holds exactly at 32 threads.

---

## 6. Discussion

### 6.1 Answer to the research question

The empirical answer, hypothesis by hypothesis:

- **H1 (row-lock contention) is rejected.** Changing the access
  pattern from ring to random does not change throughput (308.1 vs
  304.3 TPS in D3; 320.6 vs 318.8 TPS under monitoring in D5;
  148.4 vs 148.5 TPS in D5-MYSQL; 201.5 vs 200.5 TPS in D5-MIXED),
  even though lock waiting drops by an order of magnitude. The
  remaining workload factors — account cardinality ×10, pool size
  10–40, thread count 8–64 — also leave the plateau unchanged.
  Contention is real (the ring pattern does create lock convoys), but
  it is not the rate-limiting step.

- **H2 (XA/2PC coordination overhead) is confirmed.** Every
  transaction resides in a coordinator window of ~16–21 ms on
  PostgreSQL–PostgreSQL (DEBUG-measured median 20 ms; database-side
  prepared age at real load 16–21 ms), between sub-millisecond
  prepare and commit phases. All workers serialise through this stage:
  the plateau of 320.06 TPS implies an effective serial service of
  1 / 320.06 ≈ 3.1 ms per transaction, and workers queue behind it, so
  latency grows linearly with thread count while the rate stays fixed.
  Little's law applied inside the stage is consistent: a residence
  time of ~16–21 ms at 320 TPS implies ~5–7 transactions inside the
  coordination stage on average, with the remaining workers queued in
  front of it. The same mechanism explains the other pairings: the
  heavier the 2PC commit path (MySQL's double durable writes), the
  lower the ceiling and the larger the total 2PC phase time.

### 6.2 Interpretation

The evidence fits the picture of a fixed-rate coordination point.
Under 32 threads the PostgreSQL–PostgreSQL plateau is 320.06 ± 0.42
TPS; the workers' mean latency (99.95 ms) is exactly 32 / 320.06,
meaning that workers spend almost all of their time waiting behind
the coordinator rather than doing database work. Under the ring
pattern the number of waiting-lock observations is higher, but that
queue is not the rate-limiting step: replacing the ring with random
pairs moves the waiting and not the throughput.

Across engines the ranking is consistent throughout: PostgreSQL
phases cost sub-millisecond, MySQL prepare/commit phases cost ~20 ms
each, and the mixed configuration pays the heavy side once. The
plateau ordering (320 → 201 → 149 TPS) is the mirror image of the
per-transaction 2PC cost ordering (21 → 50 → 67 ms).

### 6.3 Engineering findings

Running XA transactions through MySQL required non-obvious
configuration, documented here for reproducibility:

1. **No XA suspend/resume in MySQL Connector/J.** With Hibernate's
   default per-statement connection release, Atomikos suspends and
   resumes XA branches; MySQL Connector/J raises `XAER_INVAL` on
   resume. The fix holds one physical connection per transaction for
   MySQL accounts
   (`hibernate.connection.handling_mode = DELAYED_ACQUISITION_AND_RELEASE_AFTER_TRANSACTION`,
   applied only for `jdbc:mysql://` accounts URLs).
2. **Borrow timeout.** Under the ring workload MySQL XA sessions hold
   connections longer than the 30 s default borrow timeout; the
   MySQL/mixed profiles raise it to 300 s
   (`distributed.datasource.borrow-timeout`).
3. **JTA and benchmark timeouts.** The default JTA timeout of 10 s
   was exceeded by MySQL transactions under diagnostic logging; the
   MySQL and mixed profiles set it to 300 s. Benchmark futures wait
   30/60 minutes.
4. **In-doubt transactions after force-killed runs.** A killed JVM can
   leave prepared transactions holding row locks, blocking resets
   (`ERROR 1205` on MySQL, hanging resets on PostgreSQL).
   `clean-mysql-xa.ps1` lists and rolls back in-doubt MySQL XA
   transactions; PostgreSQL in-doubt transactions are rolled back the
   same way manually with `ROLLBACK PREPARED`. Stale Atomikos journals
   (`tmlog*`) are removed together with this cleanup before re-running.
5. **Monitoring timestamp defect (PostgreSQL).** The `PreparedUTC`
   column of the recorded D5 PostgreSQL prepared captures has a
   malformed `HH24` fragment; `PreparedAgeMs` is valid and
   `monitor-postgres.ps1` builds the timestamp correctly with two
   concatenated `to_char` calls.

### 6.4 Practical implications

- Under a fully durable configuration, engine choice affects the
  single-database baseline by ~6× on this machine; the distributed
  consistency tax then multiplies on top (27.4× for PostgreSQL, 9.8×
  for MySQL).
- Tuning thread count and connection pool size does not move the
  distributed ceiling beyond the coordination rate; it only changes
  queueing latency.
- Access-pattern design (ring vs random) changes lock-wait statistics
  but not throughput when the coordination window is the limiting
  factor.

### 6.5 Limitations and future work

- The exact step inside the coordinator window was not isolated.
  Candidate explanations include Atomikos journal writes and internal
  transaction-manager locking; profiling the transaction manager
  during a plateau run, or isolating the journal write, is future
  work. The confirmed verdict does not depend on that detail.
- Only one heterogeneous direction was measured (MySQL accounts,
  PostgreSQL transfers).
- All measurements come from one laptop; the relative comparisons are
  controlled with anchors and a uniform protocol, but absolute numbers
  are machine-specific.
- The 5-repetition protocol makes small differences (a few percent)
  indistinguishable from noise.
- Future work could extend the evaluation to other database engines,
  different consistency/isolation configurations, and fault injection
  at scale (crash/network faults during the prepared phase).

---

## 7. Conclusion

This thesis evaluated consistent access to multiple databases using
two-phase-commit distributed transactions in a real application over
PostgreSQL and MySQL. The controlled experiment matrix rejects the
hypothesis that row-lock contention explains the distributed
throughput ceiling and confirms that the XA/2PC coordination window is
the binding constraint. On PostgreSQL–PostgreSQL the plateau is
320 TPS versus 8,765 TPS in single-database mode; on
MySQL–PostgreSQL it is 201 TPS; on MySQL–MySQL 149 TPS. The ordering
is mirrored by the per-transaction 2PC phase cost (21, 50 and 67 ms),
and the within-configuration evidence (D3/D5 and their MySQL/mixed
counterparts) shows that changing the lock pattern removes the waiting
without changing the ceiling.

The work also contributes a reproducible implementation and dataset:
an engine-agnostic Atomikos XA configuration, a uniform benchmark
protocol with correctness gates, monitoring and phase-timing
instrumentation, and a curated data chain from raw captures to the
verdict.

---

## Appendix A — Repository and Document Map

The repository is self-contained: application source, correctness and
benchmark code, provisioning and measurement scripts, schema dumps and
the curated dataset.

| Item | Content |
|---|---|
| `src/` | Java 21 / Spring Boot application, integration and correctness tests, benchmark harness, engine profiles |
| `db/` | schema-only dumps of the PostgreSQL and MySQL test databases |
| `benchmarks/` | curated dataset: environment captures, per-block results and logs, D5 monitoring captures, 2PC phase-timing CSVs |
| `*.ps1`, `run-2pc-debug.cmd` | benchmark driver, monitoring, environment capture, reset and recovery scripts |
| `THESIS.md` | this document |
| `BENCHMARKS.md` | full benchmark report: all result tables, cross-engine synthesis, verdict, artifact index |
| `COMMANDS.md` | operational reference: setup, benchmark protocol, diagnostics, recovery |
| `benchmarks/README.md` | dataset layout, file formats, reading conventions and known caveats |
| `README.md` | repository overview |

## Appendix B — Artifact Map

| Artifact | Location under `benchmarks/` |
|---|---|
| PostgreSQL environment | `environment/environment-postgresql.md` |
| MySQL environment | `environment/environment-mysql.md` |
| Per-block results and logs | `results/<block>/` (12 block folders; see `benchmarks/README.md`) |
| D5 monitoring captures | `monitoring/<session>/` (6 session folders) |
| Phase timings | `phase-timings/2pc-phase-timings-{postgresql,mysql,mixed}.csv` |
| Test database schemas | `../db/schema-*.sql` |

## Appendix C — Operational Summary

- Always set `DB_PASSWORD` and verify `OK: transaction_lab_test`
  before benchmarks (`COMMANDS.md` Section 3).
- Measured runs are unmonitored; D5 runs carry the monitors.
- After any force-killed run: resolve in-doubt XA transactions
  (`clean-mysql-xa.ps1` for MySQL; `ROLLBACK PREPARED` for
  PostgreSQL) and remove stale `tmlog*` journals before re-running.
- Raw Atomikos DEBUG logs live in `benchmarks/debug-logs/` (gitignored)
  and are regenerated with `run-2pc-debug.cmd`; the `phase-timings/`
  CSVs in this repository are the durable analysis outputs.

## References

- P. A. Bernstein, V. Hadzilacos, N. Goodman. *Concurrency Control and
  Recovery in Database Systems*. Addison-Wesley, 1987.
- J. Gray, A. Reuter. *Transaction Processing: Concepts and Techniques*.
  Morgan Kaufmann, 1993.
- X/Open Company. *Distributed Transaction Processing: The XA
  Specification*. X/Open CAE Specification, 1991.
- J. D. C. Little. A Proof for the Queuing Formula: L = lambda W.
  *Operations Research*, 9(3):383–387, 1961.
- PostgreSQL Global Development Group. *PostgreSQL 17 Documentation*
  (prepared transactions / two-phase commit).
- Oracle Corporation. *MySQL 8.4 Reference Manual* (XA transactions and
  InnoDB durability settings).
- Atomikos. *Transactions 6.0.1 documentation and default transaction
  properties*.

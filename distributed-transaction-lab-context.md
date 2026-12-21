# Distributed Transaction Lab --- Context Export for Other LLMs

**Export purpose:** Portable project/conversation context for continuing
work with another LLM.\
**Prepared:** 2026-12-01\
**Language:** Greek user-facing explanations are preferred; technical
identifiers and code remain in English.\
**Status:** Working research/benchmark project; the current
investigation is focused on the throughput plateau of the distributed
PostgreSQL + Atomikos implementation.

> **Important provenance rule:** This document combines user-provided
> facts, conversation outputs, remembered project context, and
> hypotheses. Each claim is labelled where useful. Do not treat
> assistant-generated interpretations as verified measurements unless
> the corresponding raw CSV/log/code is available.

------------------------------------------------------------------------

## 1. User's goal and working preferences

-   The user is developing a project related to a bachelor's thesis on
    consistent access to multiple databases using distributed
    transactions.
-   The thesis topic is **«Αξιολόγηση συστημάτων συνεπούς προσπέλασης
    πολλαπλών βάσεων δεδομένων»** (Evaluation of systems for consistent
    access to multiple databases).
-   Core themes: consistency, reliability, distributed transactions,
    Two-Phase Commit (2PC), XA, performance overhead, concurrency,
    failures and rollback.
-   The user wants to understand and improve the system scientifically,
    not merely tune parameters blindly.
-   Preferred assistance:
    -   Respond in Greek unless asked otherwise.
    -   Give detailed, practical, copy-paste-ready commands and code.
    -   Explain what each experiment proves and what it does not prove.
    -   Distinguish evidence from hypotheses; do not overstate
        conclusions.
    -   Preserve exact project names, paths, command arguments,
        schema/table names, and benchmark conditions.
    -   When editing a script, provide the complete working file rather
        than isolated fragments if requested.
-   User works in Windows PowerShell and uses PostgreSQL, Java, Spring
    Boot, Maven, and Atomikos.

------------------------------------------------------------------------

## 2. Project identity and environment

### Project

-   Name: `distributed-transaction-lab`
-   Local path:
    `C:\Users\stama\Documents\thesis-production\distributed-transaction-lab`
    (parent folder renamed from `Διπλωματικη-production` on 2026-12-04)
-   Version control (2026-12-04): local git repository; tag
    `baseline-2026-12-04` (commit `23ad8eb`) anchors the as-found state
    that produced all 2026-11-02 … 2026-11-11 results.
-   The project is used to benchmark distributed money-transfer-like
    transactions across two PostgreSQL databases.
-   Git/repository URL was not confirmed in the current conversation. Do
    not invent it.

### Technology stack (remembered project context)

-   Java 21 — **confirmed via `pom.xml` (2026-12-04)**
-   Spring Boot 4.0.8 — **confirmed via `pom.xml` (2026-12-04)**
-   Atomikos 6.0.1 — **confirmed via `pom.xml` (2026-12-04)**
-   PostgreSQL 17.6 (x86_64-windows, compiled by msvc-19.44.35213) —
    **confirmed via `SELECT version()` on 2026-12-05**
    (`benchmarks\environment-20261205.md`).
-   Spring Data JPA / Hibernate
-   Maven
-   JUnit
-   JDBC / XA data sources
-   PowerShell scripts for benchmark orchestration and monitoring

**Caution (updated 2026-12-05):** Java / Spring Boot / Atomikos versions
are confirmed from `pom.xml` (2026-12-04); the PostgreSQL server version
(17.6) and selected `pg_settings` were captured on 2026-12-05 into
`benchmarks\environment-20261205.md`.

### Effective Atomikos settings (distributed tests)

-   `com.atomikos.icatch.max_actives=100` — set in
    `src/test/resources/transactions.properties` (the Atomikos 6.0.1
    default is 50).
-   `com.atomikos.icatch.default_jta_timeout` — the Atomikos 6.0.1
    default (10000 ms) was effective for all measured blocks (D1–D5).
    On 2026-12-16 `src/test/resources/transactions.properties` added
    `com.atomikos.icatch.default_jta_timeout=60000` for the Atomikos
    DEBUG diagnostic run only (full-package DEBUG pushed individual
    transactions past the 10 s limit and aborted the run).
-   `com.atomikos.icatch.serial_jta_transactions=true` — Atomikos 6.0.1
    default, not overridden by the project (documented for
    reproducibility; see §11).
-   `spring.jta.transaction-manager-id=transaction-lab-distributed-tests`
    and `spring.jta.log-dir=target/atomikos-distributed-tests` — from
    `src/test/resources/application-distributed-test.properties`
    (dedicated test TM identity and transaction-log directory).

### Databases

The distributed test setup uses two PostgreSQL databases:

1.  `transaction_lab_distributed_test_accounts`
2.  `transaction_lab_distributed_test_transfers`

Other remembered database names in the wider project: -
`transaction_lab` - `transaction_lab_test` -
`transaction_lab_distributed`

The exact current schema/table layout must be checked against the SQL
migrations/entities. The principal tables discussed are: -
`bank_accounts` - `users` - `transfers`

The accounts database holds account-related data; the transfers database
holds transfer records. Treat this as the intended logical split and
verify exact schema ownership from current source code.

------------------------------------------------------------------------

## 3. Benchmark command and parameters

The repeated benchmark command is:

``` powershell
.\run-benchmarks.ps1 -Modes distributed -Threads 32 -Repetitions 1 -Transfers 50000 -Warmup 2000 -PoolSize 20 -Accounts 1000
```

Parameters: - Mode: `distributed` - Threads: `32` - Repetitions: `1` -
Transfers: `50,000` - Warm-up: `2,000` - Pool size: `20` - Accounts:
`1,000`

The script reports: - Throughput (TPS) - Average latency - P95 latency -
P99 latency - Failed transactions - Per-run CSV - Summary CSV

**Data location note (updated 2026-12-04):** all pre-2026-12-04 raw
result/monitoring files referenced throughout this document were
inspected on 2026-12-04 and then removed from the working tree
(clean-tree policy) — they are preserved unchanged in git history.
Retrieve the whole historical folder with
`git checkout baseline-2026-12-04 -- benchmarks/`, or view a single file
with `git show baseline-2026-12-04:benchmarks/<file>`. One exception:
`benchmarks\archive\tmlog8279.log` was never tracked at the baseline tag
(it was ignored at that time) and is preserved at commit `06e4c17`.

Latest known benchmark outputs supplied by the user:

### Run A --- 2026-11-11 20:52:29 (remembered earlier result)

-   Throughput: 297.36 TPS
-   Average latency: 107.58 ms
-   P95: 148.06 ms
-   P99: 184.70 ms
-   Failed: 0

### Run B --- 2026-11-11 21:01:43 (remembered earlier result)

-   Throughput: 299.58 TPS
-   Average latency: 106.77 ms
-   P95: 144.99 ms
-   P99: 182.38 ms
-   Failed: 0

### Run C --- 2026-11-11 21:09:50 (user-provided console output)

-   Throughput: 293.50 TPS
-   Average latency: 108.99 ms
-   P95: 149.92 ms
-   P99: 188.45 ms
-   Failed: 0
-   Results: `benchmarks\benchmark-results-20261111-210950.csv`
-   Summary: `benchmarks\benchmark-summary-20261111-210950.csv`

### Run D --- 2026-11-11 21:18:34 (user-provided console output)

-   Throughput: 299.29 TPS
-   Average latency: 106.88 ms
-   P95: 145.56 ms
-   P99: 184.13 ms
-   Failed: 0
-   Results: `benchmarks\benchmark-results-20261111-211834.csv`
-   Summary: `benchmarks\benchmark-summary-20261111-211834.csv`

### Interpretation of repeated results

Across these four 32-thread runs: - TPS range: approximately
293.50--299.58 - Mean TPS: approximately 297.43 - Average latency:
approximately 106.77--108.99 ms - P95: approximately 144.99--149.92 ms -
P99: approximately 182.38--188.45 ms - Failed transactions: zero in all
four reported runs.

This is a repeatable plateau near 300 TPS under the stated
configuration. It is not yet proof of one particular bottleneck. A
single repetition per run is insufficient for formal statistical
confidence; repeat runs and report variance/standard deviation.

### Failed run — 2026-11-11 20:49:57 (Confirmed from the log on disk, 2026-12-04)

`benchmarks\20261111-204957-distributed-t32-a1000-p20-r1.log` records an
`ApplicationContext` load failure at 20:50:07 (bean creation failure for
`accountsDataSource` / `entityManagerFactory`). The run produced no
result CSV by design — `run-benchmarks.ps1` aborts without writing a
`benchmark-results-20261111-204957.csv` — so the absence of that CSV is
expected, not lost data.

### Earlier broader benchmark (Confirmed by raw CSVs — re-analyzed 2026-12-04)

The 30-run comparison maps to
`benchmarks\benchmark-results-20261108-104721.csv` (single t2–t64 and
distributed t2–t32, 3 repetitions each) plus
`benchmarks\benchmark-results-20261108-114326.csv` (distributed t64):
- Threads: 2, 8, 16, 32, 64 - 50,000 transfers per run - 3 repetitions -
Pool size: 20 - All 1,500,000 transfers succeeded.

Mean TPS, single DB vs distributed: - 2 threads: 1,865 vs 246 -
8 threads: 4,223 vs 302 - 16 threads: 5,041 vs 299 - 32 threads: 5,930
vs 304 (single mean corrected from the previously mis-transcribed 5,937) -
64 threads: 6,099 vs 308 (distributed t64 mean 308.39 comes from the
114326 CSV)

Reported mean latency (ms), single DB vs distributed: - 2 threads: 1.08
vs 8.13 - 8 threads: 1.90 vs 26.53 - Remaining latency figures were not
available in the retrieved context. Do not reconstruct or invent them.

The TPS figures above were re-verified against the two 2026-11-08 CSVs
on 2026-12-04; the latency figures remain as previously transcribed.

------------------------------------------------------------------------

## 4. Monitoring script --- intended behavior and known issues

A PowerShell monitoring script named `monitor-postgres.ps1` has been
used/iterated on.

Intended invocation:

``` powershell
.\monitor-postgres.ps1 -IntervalSeconds 1
```

The script should: - Find `psql.exe` from PATH or a PostgreSQL
installation. - Connect to each of the two databases on localhost:5432
as PostgreSQL user `postgres`. - Prompt for the PostgreSQL password /
use `PGPASSWORD`. - Sample every one second. - Write CSVs under the
project's `benchmarks` directory.

Intended CSV outputs: 1. `postgres-activity-<timestamp>.csv` 2.
`postgres-blocking-<timestamp>.csv` 3.
`postgres-prepared-<timestamp>.csv`

### Activity CSV

Earlier expected columns:
`Timestamp;Database;State;WaitEventType;WaitEvent;Connections`

Purpose: - Aggregate sessions by database, state, and wait event. -
Track active, idle, idle-in-transaction sessions and lock/IO waits.

### Blocking CSV

Real columns (verified in the CSVs on disk, 2026-12-04):
`Timestamp;Database;WaitingPID;WaitingState;WaitEventType;WaitEvent;WaitingQueryAgeMs;WaitingQuery;BlockingPID;BlockingState;BlockingTransactionAgeMs;BlockingQuery`

Note: the real header adds `WaitingState` (the waiting session's state)
immediately after `WaitingPID`, compared to the earlier expected layout.

Purpose: - Use `pg_blocking_pids()` to identify blocked sessions and
their blockers. - Capture waiting SQL and blocker SQL/state/transaction
age.

Important PostgreSQL behavior: - `pg_blocking_pids(waiting_pid)` can
return PID `0` for a prepared transaction blocker. - A plain
`JOIN pg_stat_activity` on blocker PID drops such rows because prepared
transactions do not have a normal active backend PID. - Use
`LEFT JOIN pg_stat_activity` to preserve PID 0 rows. - Label PID 0 as a
possible prepared-transaction blocker, but do not assume every PID 0
observation is conclusively identified without corroboration from
`pg_prepared_xacts` and transaction lock details.

A prior combined query used a materialized activity CTE and lateral
unnesting of `pg_blocking_pids()`:

``` sql
WITH activity AS MATERIALIZED (
    SELECT
        pid,
        state,
        wait_event_type,
        wait_event,
        query_start,
        xact_start,
        query,
        pg_blocking_pids(pid) AS blocking_pids
    FROM pg_stat_activity
    WHERE datname = current_database()
      AND pid <> pg_backend_pid()
)
SELECT
    a.pid AS waiting_pid,
    COALESCE(a.wait_event_type, 'none'),
    COALESCE(a.wait_event, 'none'),
    COALESCE(
        ROUND(EXTRACT(EPOCH FROM (clock_timestamp() - a.query_start))::numeric * 1000, 2),
        0
    ),
    LEFT(
        REPLACE(REPLACE(REPLACE(COALESCE(a.query, ''), ';', ' '), E'\n', ' '), E'\r', ' '),
        200
    ),
    blocker.pid AS blocking_pid,
    COALESCE(b.state, 'unknown'),
    COALESCE(
        ROUND(EXTRACT(EPOCH FROM (clock_timestamp() - b.xact_start))::numeric * 1000, 2),
        0
    ),
    LEFT(
        REPLACE(REPLACE(REPLACE(COALESCE(b.query, ''), ';', ' '), E'\n', ' '), E'\r', ' '),
        200
    )
FROM activity a
CROSS JOIN LATERAL unnest(a.blocking_pids) AS blocker(pid)
LEFT JOIN pg_stat_activity b ON b.pid = blocker.pid
WHERE cardinality(a.blocking_pids) > 0
ORDER BY a.pid;
```

Caveats: - This query captures waiting sessions and blockers in one SQL
statement, but it does not automatically make the separate activity
aggregation and prepared-transaction sampling atomic with it. - A
one-second polling interval can still miss short-lived waits and
prepared transactions. - The query's exact output format must match the
PowerShell CSV parser. Do not assume the script is correct without
reviewing the actual file. - If CSV output uses semicolon separators,
SQL text must have semicolons/newlines sanitized or CSV quoting must be
implemented correctly.

### Prepared transactions CSV

Real columns (verified in the CSVs on disk, 2026-12-04):
`Timestamp;Database;GID;Owner;PreparedUTC;PreparedAgeMs`

Known defect in one historical file:
`postgres-prepared-20261111-211823.csv` has a malformed `PreparedUTC`
column (literal `THH24`, e.g. `2026-11-11THH24:18:59.125`) produced by
a wrong `to_char` format string in the monitor script at that time.
`PreparedAgeMs` in the same file is valid. The current
`monitor-postgres.ps1` writes the corrected format; no other file is
affected.

A direct SQL diagnostic query:

``` sql
SELECT
    gid,
    database,
    prepared,
    clock_timestamp() - prepared AS prepared_age,
    owner
FROM pg_prepared_xacts
ORDER BY prepared;
```

Run it during the benchmark, not only after it, because prepared
transactions may be short-lived.

### Monitoring startup bug encountered

User ran:

``` powershell
.\monitor-postgres.ps1 -IntervalSeconds 1
```

and got:

``` text
Monitoring files:  ;  ;
Exception calling ".ctor" with "3" argument(s): "Δεν επιτρέπεται κενό όνομα διαδρομής."
At ...\monitor-postgres.ps1:32 char:5
$activityWriter = [System.IO.StreamWriter]::new($activityPath, ...)
```

Meaning: - `$activityPath`, `$blockingPath`, and `$preparedPath` were
empty at the time `StreamWriter` was constructed. - This is a script
initialization/path construction bug, not evidence of a PostgreSQL
failure.

**Resolved (verified 2026-12-04):** the current
`monitor-postgres.ps1` on disk was reviewed. It resolves its output
paths from `$PSScriptRoot` and validates them before opening any CSV
writer, so the empty-path failure described above is fixed. The same
review confirmed the corrected `PreparedUTC` format string (see the
prepared-transactions CSV section above); the historical
`postgres-prepared-20261111-211823.csv` keeps the defective timestamps
because it was produced before the fix.

**Very important:** Previous assistant messages included sandbox
download links for `monitor-postgres.ps1`, but the file path was not
independently verified in this context. Do not reuse or claim those
links work. If the user asks for a file, generate it in the active
environment and verify the path before linking.

------------------------------------------------------------------------

## 5. Monitoring observations and interpretation

### Earlier activity CSV (2026-11-11, approximately 21:01:29--21:05:13)

A previous analysis of an uploaded activity CSV described: - Accounts DB
during the benchmark frequently showed: `active;Lock;transactionid` with
approximately 3--7 sessions in sampled observations. - Many sessions
were idle / `ClientRead`. - Occasional `idle in transaction`. -
Transfers DB mostly showed idle `ClientRead` sessions, with occasional
active and WAL-related IO waits. - One sample showed
`idle in transaction;LWLock;TwoPhaseState;1`. - The blocking CSV at that
time contained only the header, so no blocker identities were available
from that sample.

These are historical observations from an earlier monitoring run. They
are not necessarily from the latest 21:18 benchmark.

### SQL pattern identified

A blocking CSV analysis in a later assistant response reported a waiting
Hibernate query similar to:

``` sql
select ba1_0.id, ba1_0.balance, ba1_0.user_id
from bank_accounts ba1_0
where ba1_0.id = $1
for no key update of ba1_0
```

This is a row-locking read. It requests a row-level lock and can wait if
another transaction holds a conflicting lock on the same row.

The same response reported a blocker whose last query resembled:

``` sql
update bank_accounts
set balance = $1, user_id = $2
where id = $3
```

and whose backend was `idle in transaction`.

This suggests contention on `bank_accounts` rows. It is consistent with
concurrent transfers accessing overlapping accounts, but exact causal
attribution requires raw CSV and code review.

### Prepared transaction and blocking analysis --- Confirmed by raw CSVs (re-analyzed 2026-12-04)

The raw monitoring CSVs from runs C and D were re-analyzed on 2026-12-04
directly from the files in `benchmarks\`:

| Metric | Accounts DB | Transfers DB |
|---|---:|---:|
| Blocking records, run C (`postgres-blocking-20261111-210940.csv`) | 840 (all blocking rows are accounts-DB rows) | 0 |
| — of which `BlockingPID = 0` (run C) | 833 | — |
| — of which nonzero blocker PID (run C) | 7 | — |
| Blocking records, run D (`postgres-blocking-20261111-211823.csv`) | 864 (all blocking rows are accounts-DB rows) | 0 |
| — of which `BlockingPID = 0` (run D) | 852 | — |
| — of which nonzero blocker PID (run D) | 12 | — |
| Prepared transaction observations (`postgres-prepared-20261111-211823.csv`) | 1,274 | 1,276 |
| Mean observed prepared age | 17.27 ms | 17.04 ms |
| Maximum observed prepared age | 63.02 ms | 55.98 ms |

Prepared-age histogram (both databases pooled, 2,550 observations): 888
observations under 10 ms, none above 100 ms. The
`postgres-prepared-20261111-211823.csv` `PreparedUTC` column is
malformed (`THH24` literal, that file only); `PreparedAgeMs` is valid.

The nonzero blocker PIDs in runs C/D belonged to `idle in transaction`
or `active` accounts-DB backends holding row locks for up to ~735 ms.
`BlockingPID = 0` remains a plausible indicator of a prepared
transaction as the blocker, but matching an individual wait to a
specific prepared transaction still needs stronger evidence (correlate
`pg_prepared_xacts` GIDs and lock rows as per §6 Step 2).

### Ring access pattern --- Hypothesis (2026-12-04)

**Confirmed in source (2026-12-04):** both benchmark classes generate
transfer pairs deterministically:

``` java
fromIndex = index % accountCount;
toIndex   = (index + 1) % accountCount;
```

(in `TransferPerformanceBenchmark`, measured loop and warm-up, and in
the legacy `TransferPerformanceTest`). Consecutive transfers therefore
always share exactly one account, producing an inherent adjacency lock
convoy on `bank_accounts` that is independent of account cardinality.

**Confirmed by raw CSVs:** the already-collected cardinality probe is
flat — `benchmark-results-20261111-202318/-202625/-203000.csv`
(a100 / a1000 / a5000, 3 repetitions, 10,000 transfers each) all sit at
approximately 294--300 TPS. This is consistent with the convoy
explanation: contention is driven by adjacency, not by cardinality.

**Hypothesis (2026-12-04; tested 2026-12-10):** the ~107 ms average
latency and the ~300 TPS distributed ceiling are the ring convoy
amplified by 2PC — row locks on the shared adjacent account are held
until phase-2 commit. Little's law is consistent: 32 threads / 0.107 s
≈ 299 TPS. The decisive test was the D3 experiment: the same benchmark
with the `-Pattern random` access pattern (two distinct accounts chosen
uniformly per transfer) instead of the `ring` default.

**Verdict (2026-12-10, D3 + D5; full evidence in `BENCHMARKS.md`):**
the hypothesis is **rejected as the dominant factor**. Randomizing the
access pattern did not move the plateau (308.12 ± 2.48 TPS vs a 304.32
ring anchor in the same hour; D5 repeated it under monitoring: 320.55
random vs 318.77 ring). The adjacency convoy is real but not
throughput-limiting: in D5 the ring run produced 773 blocking rows vs
the random run's 57 — 13× more lock waiting — at identical throughput.
The ceiling is set by the XA/2PC coordination window, not by
`bank_accounts` row locks.

### What can safely be concluded now

-   The distributed benchmark repeatedly achieves about 293--300 TPS at
    32 threads under the specified configuration.
-   It reports zero failed transfers in the supplied runs.
-   Prior monitoring found `transactionid` lock waits in the accounts
    database.
-   A Hibernate `SELECT ... FOR NO KEY UPDATE` pattern was reported in
    blocking data.
-   The system uses Atomikos/XA/2PC (remembered project context), and
    prepared transactions were reportedly observed.
-   These facts make row-lock contention and distributed transaction
    overhead both plausible contributors.
-   It is not yet established whether the primary throughput limit is
    row contention, Atomikos coordination, PostgreSQL WAL/commit
    latency, connection pool behavior, CPU, or another bottleneck.

------------------------------------------------------------------------

## 6. Recommended next investigation steps

Do not change several variables at once. Preserve reproducibility.

### Step 1 --- Verify actual monitoring output

During a benchmark: - Confirm all three CSV files are created and
growing. - Check sample timestamps are correct. - Confirm
`PreparedAgeMs` is numeric and `PreparedUTC` is correctly formatted. -
Confirm the script records database names and GIDs. - Inspect raw rows,
not just summary counts.

### Step 2 --- Inspect prepared transactions during load

Run against each relevant database while benchmark is running:

``` sql
SELECT
    gid,
    database,
    prepared,
    clock_timestamp() - prepared AS prepared_age,
    owner
FROM pg_prepared_xacts
ORDER BY prepared;
```

Also inspect PostgreSQL locks:

``` sql
SELECT
    l.pid,
    l.locktype,
    l.database,
    l.relation::regclass AS relation,
    l.page,
    l.tuple,
    l.virtualxid,
    l.transactionid,
    l.mode,
    l.granted,
    a.datname,
    a.usename,
    a.state,
    a.wait_event_type,
    a.wait_event,
    a.query
FROM pg_locks l
LEFT JOIN pg_stat_activity a ON a.pid = l.pid
WHERE NOT l.granted
   OR l.locktype IN ('transactionid', 'tuple')
ORDER BY l.granted, a.query_start;
```

Note: prepared transactions may have lock rows with `pid IS NULL`.
Correlate carefully; inspect PostgreSQL version-specific lock fields and
avoid assuming every NULL PID row is an XA blocker.

### Step 3 --- Cardinality probe: already run and flat (updated 2026-12-04)

A short-scale cardinality probe was run on 2026-11-11 before this
document was updated: distributed mode, 32 threads, 10,000 transfers,
2,000 warm-up, pool size 20, 3 repetitions per cardinality, varying only
accounts (100 / 1,000 / 5,000). Results in
`benchmark-results-20261111-202318/-202625/-203000.csv`: all
configurations ≈ 294--300 TPS — flat.

Interpretation: under the ring access pattern (see the §5 hypothesis)
cardinality does not control contention, because consecutive transfers
always share an adjacent account regardless of how many accounts exist.
**Status (updated 2026-12-16): completed and superseded.** The full-scale
repetitions ran as D2 (a5000/a10000, 50,000 transfers × 5 reps: flat at
320–321 TPS) and the decisive access-pattern test ran as D3 (random vs
ring: flat) — both recorded in `BENCHMARKS.md`. This line of
investigation is closed; see §11 for the final verdict.

### Step 4 --- Separate 2PC overhead from row contention

Potential controlled comparisons: - Single-database baseline vs
distributed XA, with equivalent business work and equivalent account
contention. - Same distributed transaction with different account
cardinality. - Carefully controlled test of transaction manager/DB
latency. - Avoid bypassing 2PC in a way that changes the consistency
guarantees and then presenting it as an equivalent implementation.

### Step 5 --- Measure system-level resource usage

Collect during benchmark: - PostgreSQL CPU and process CPU - machine CPU
and memory - disk IOPS/latency - WAL generation/flush and commit
statistics - connection pool active/idle/pending counts - Atomikos
transaction timings and logs - application thread states

Potential PostgreSQL stats (check permissions and PostgreSQL version):

``` sql
SELECT * FROM pg_stat_database
WHERE datname IN (
    'transaction_lab_distributed_test_accounts',
    'transaction_lab_distributed_test_transfers'
);
```

For PostgreSQL 17, inspect relevant columns such as `xact_commit`,
`xact_rollback`, `blks_hit`, `blks_read`, `deadlocks`, `temp_files`,
`temp_bytes`, `blk_read_time`, `blk_write_time`, and `stats_reset`.

### Step 6 --- Improve experimental method

-   Use at least 3--5 repetitions per configuration.
-   Run a warm-up consistently.
-   Ensure no other workload runs during tests.
-   Record PostgreSQL configuration, hardware, JVM options, pool size,
    and app commit/hash.
-   Report mean, standard deviation, median, P95/P99, throughput and
    failure count.
-   Use identical test data distribution/seeds where possible.
-   Save raw CSVs and scripts alongside a README describing each run.

------------------------------------------------------------------------

## 7. Other relevant thesis implementation context

Remembered thesis implementation details: - Java/Eclipse/Maven, without
Spring in the original thesis implementation. - Atomikos JTA/XA/2PC. -
Faker-generated test data. - `ExecutorService` for concurrent workload
generation. - Clumsy used for fault simulation. - `RollbackTimeCounter`
with 5,000 trials for each failure timing category. - Failure
scenarios: - `AFTER_FIRST_UPDATE` - `DURING_SECOND_UPDATE` -
`BEFORE_COMMIT` - `ParallelTransactionGenerator` performs balance
checks, debit/credit updates, and inserts a transfer record. -
`MainAppParallel` remembered settings: - 256 threads - thread pool
capped at 64 - duration 180,000 ms (3 minutes) - atomic counters for
attempts/success/latency - A data generator used JavaFaker,
UUID-generated unique test emails, 5,000 users, `maxAccountsPerUser=1`,
and a data source pool size 2 in a prior implementation. - Two Java
projects in original thesis code: - `TransactionSystem` -
`TransactionSystem2` - Original schema variants included: -
`TransactionsDB` (`Users`, `BankAccounts`, `Transactions`) -
`TransactionsDB1` (`Users`, `BankAccounts`) - `TransactionsDB2`
(`Transactions`) - PostgreSQL variant with `Transactions`, `SERIAL`,
`NUMERIC(10,2)`.

These details may describe an earlier thesis implementation rather than
the current Spring Boot benchmark. Keep the two implementations distinct
unless source code confirms they are the same.

------------------------------------------------------------------------

## 8. Other career/portfolio context (only if useful)

The user is building a software engineering portfolio and wants to
strengthen knowledge/projects in: - software development and web
technologies - cloud - IoT - AI - geospatial data - distributed
systems - reliability and scalability

Bachelor thesis portfolio description: - middleware for consistent
access to multiple homogeneous/heterogeneous databases - Atomikos and
distributed transactions via 2PC - performance comparison of single
database vs two databases, homogeneous/heterogeneous cases,
failures/errors - consistency, reliability and performance overhead

Current/previous work context: - University of Ioannina, Greek Living
Earth (GLE), Research Software Engineer, 09/2025--04/2026. - GLE focuses
on Earth observation data, AI-driven analysis and geospatial
infrastructure for sustainable environmental/agricultural management. -
Stack tags: .NET/C#, Angular, PostgreSQL, AI, OpenDataCube. - Q BASE R&D
internship, 06/2024--07/2024, web/cloud/IoT applications, Java/PHP/SQL.

This section is background only; prioritize the distributed transaction
lab when continuing this conversation.

------------------------------------------------------------------------

## 9. File inventory (updated 2026-12-04)

The project is now a local git repository (baseline tag
`baseline-2026-12-04`, commit `23ad8eb`), so the files previously
requested from the user no longer need to be requested — they were all
inspected on 2026-12-04 and are preserved in the repository (current
files in the working tree, historical raw data in git history — see the
data-location note in §3):

1.  `monitor-postgres.ps1` --- current version; startup-path bug and
    `PreparedUTC` format fixed (verified).
2.  `run-benchmarks.ps1` --- current benchmark driver.
3.  Benchmark implementation source (`TransferPerformanceBenchmark`,
    transfer services, Atomikos configuration).
4.  `pom.xml`.
5.  `application*.properties` for both data sources and Atomikos
    (`src\main\resources`, `src\test\resources`).
6.  Raw monitoring triplets: `postgres-activity-*.csv`,
    `postgres-blocking-*.csv`, `postgres-prepared-*.csv` --- in git
    history at the baseline tag.
7.  Latest benchmark result and summary CSVs --- in git history at the
    baseline tag.
8.  `benchmarks\README.md` --- file taxonomy, historical-data recovery
    instructions, and provenance notes for everything under
    `benchmarks\`.
9.  Superseded artifacts --- in git history only: old single-file
    monitor CSVs, `run-thread-scaling.ps1`, `run-pool-scaling.ps1`
    (baseline tag); `tmlog8279.log` (commit `06e4c17`, never tracked at
    the tag).
10. Diagnostic tooling (2026-12-16): `run-2pc-debug.cmd` (2PC
    phase-timing run with narrowed Atomikos DEBUG and native file
    redirection), `parse-2pc-phases.ps1` (per-transaction phase-timing
    parser), `benchmarks\2pc-phase-timings.csv` (5,500 joined
    transactions). The raw 52 MB DEBUG log
    (`benchmarks\2pc-debug-t32-a1000-p20-r1.log`) is deliberately
    untracked (gitignored); the committed CSV is the durable evidence.

Files that do not exist yet and are created at the start of the next
benchmark session: - `benchmarks\environment-<date>.md` --- generated by
`capture-environment.ps1` (Java / Maven / PostgreSQL versions, relevant
`pg_settings`, CPU/RAM notes). - `db\schema-<dbname>.sql` ---
`pg_dump --schema-only` of both distributed test databases, generated by
the same script.

PostgreSQL DDL for the accounts and transfers databases is otherwise not
stored in the repository; rely on the schema dumps above once they are
generated.

Do not rely on prior assistant-generated download links; verify files
and their contents.

------------------------------------------------------------------------

## 10. Instructions for a local LLM continuing this project

You are acting as a technical research assistant for the user's
Distributed Transaction Lab.

1.  Answer in Greek by default.
2.  Keep technical terms, SQL, Java, PowerShell and identifiers in
    English.
3.  Do not invent file contents, benchmark results, code behavior, or
    tool outputs.
4.  Clearly label:
    -   **Confirmed by user output**
    -   **Observed in uploaded data**
    -   **Remembered context --- verify**
    -   **Hypothesis**
5.  Before recommending code changes, inspect the actual current
    source/script.
6.  When providing a replacement PowerShell script, provide the entire
    file and explain how to run it in two terminals.
7.  Do not claim a sandbox/download file exists unless it has actually
    been generated and verified.
8.  Preserve experimental controls: change one variable at a time.
9.  Treat the \~300 TPS plateau as an observation to explain, not a
    predetermined diagnosis.
10. The central open question is: **How much of the distributed-mode
    throughput ceiling is caused by row-lock contention on
    `bank_accounts`, and how much by XA/2PC/Atomikos/PostgreSQL
    coordination overhead?**
11. Use account-cardinality experiments (1,000 / 5,000 / 10,000
    accounts) as a next controlled test, with repeated runs.
12. Correlate `pg_blocking_pids()`, `pg_locks`, `pg_prepared_xacts`,
    application transaction logs and timestamps before making causal
    claims.

------------------------------------------------------------------------

## 11. Compact current-state summary (updated 2026-12-16)

**Central question answered** (full verdict, tables, and provenance in
`BENCHMARKS.md`): the distributed plateau is ~320 TPS at 32 threads
(pool 20, 1,000 accounts, ~100 ms latency) — ~27× below the
single-database baseline (8,765 TPS at the same protocol). The
clean-slate matrix (2026-12-05 … 2026-12-14, commits `21ac7be` …
`6ef9dca`) rules out every workload-side explanation:

-   Row-lock contention: D3 random pattern flat (308.12 ± 2.48 vs
    304.32 ring anchor, same hour); D5 confirmed under monitoring —
    ring produced 773 blocking rows vs random's 57 at identical
    throughput.
-   Cardinality: D2 flat at a1000/a5000/a10000 (320–321 TPS).
-   Connection pool: D4 flat at p10/p20/p40 (319–324 TPS).
-   Thread scaling: D1 flat from t8 with latency linear in threads
    (Little's law: 32 / 0.100 s ≈ 320 TPS).

**Confirmed:** the binding constraint is the XA/2PC coordination
window. Per-transaction phase timings
(`benchmarks\2pc-phase-timings.csv`, parsed by `parse-2pc-phases.ps1`)
show sub-millisecond PostgreSQL prepare and commit phases on both
databases and a ~20 ms median coordinator window between them; at real
load the same window appears from the database side as the
prepared-transaction age (~16–21 ms mean, D5 monitoring).

**Symmetric across engines (2026-12-21):** the identical DEBUG+parse
procedure was repeated for MySQL–MySQL and heterogeneous
MySQL–PostgreSQL (`2pc-phase-timings-mysql.csv`,
`2pc-phase-timings-mixed.csv`; 5,500 transactions joined in each). The
per-transaction 2PC cost is monotonic and inverted with the plateau:
PostgreSQL–PostgreSQL 21 ms → 320 TPS, mixed 50 ms → 201 TPS,
MySQL–MySQL 67 ms → 149 TPS. The per-phase breakdown localizes the
difference: PostgreSQL phases are sub-millisecond while every MySQL
phase pays ~15–20 ms (double durable write per phase: InnoDB log +
binlog). The heterogeneous configuration sits between, as the
coordination-window model predicts.

**Not pinpointed (future work):** the exact step inside the
coordination window that consumes the time — candidate explanations
include the coordinator's journal write and transaction-manager
internal locking. This detail does not affect the confirmed verdict:
the 2PC coordination window is the binding constraint behind the
~320 TPS plateau.

**Operational notes (2026-12):** new-terminal startup procedure and all
benchmark blocks are documented in `COMMANDS.md` (English). Result CSVs
use decimal commas (parse recipe in `benchmarks\README.md`). Interrupted
DEBUG-run attempts leave stale Atomikos journals (`tmlog*.log` at the
project root) and possibly in-doubt prepared transactions — clean the
journal and the database side **together** before re-running, otherwise
the transaction manager enters a recovery loop (`clean-mysql-xa.ps1`
resolves in-doubt XA transactions on MySQL). The diagnostic JTA timeout
is 300 s (`src/test/resources/transactions.properties`); the PostgreSQL
measured blocks ran with the Atomikos 10 s default and the MySQL/mixed
blocks with the 300 s override (MySQL XA transactions occasionally
exceed 60 s under the ring convoy).

**Most important next action:** thesis writing from `BENCHMARKS.md`,
which now covers the complete homogeneous and heterogeneous evaluation:
single and distributed PostgreSQL/MySQL configurations, the cross-engine
plateau ordering (320 → 201 → 149 TPS), and the confirmed central
finding that the 2PC coordination window — not workload contention —
sets the distributed ceiling on every engine pairing tested.

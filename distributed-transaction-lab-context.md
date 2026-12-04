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
    `C:\Users\stama\Documents\Διπλωματικη-production\distributed-transaction-lab`
-   The project is used to benchmark distributed money-transfer-like
    transactions across two PostgreSQL databases.
-   Git/repository URL was not confirmed in the current conversation. Do
    not invent it.

### Technology stack (remembered project context)

-   Java 21
-   Spring Boot 4.0.8
-   Atomikos 6.0.1
-   PostgreSQL 17
-   Spring Data JPA / Hibernate
-   Maven
-   JUnit
-   JDBC / XA data sources
-   PowerShell scripts for benchmark orchestration and monitoring

**Caution:** Confirm exact versions from `pom.xml`, `java -version`, and
`SELECT version()` before publishing a reproducibility report. These
versions come from remembered project context, not from the latest
benchmark console output.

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

### Earlier broader benchmark (remembered context; validate against original result files)

A prior 30-run comparison was described as: - Threads: 2, 8, 16, 32,
64 - 50,000 transfers per run - 3 repetitions - Pool size: 20 - All
1,500,000 transfers succeeded.

Reported mean TPS, single DB vs distributed: - 2 threads: 1,865 vs 246 -
8 threads: 4,223 vs 302 - 16 threads: 5,041 vs 299 - 32 threads: 5,937
vs 304 - 64 threads: 6,099 vs 308

Reported mean latency (ms), single DB vs distributed: - 2 threads: 1.08
vs 8.13 - 8 threads: 1.90 vs 26.53 - Remaining latency figures were not
available in the retrieved context. Do not reconstruct or invent them.

Treat the broader benchmark figures as prior assistant/context summary
until original CSVs are inspected.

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

Earlier expected columns:
`Timestamp;Database;WaitingPID;WaitEventType;WaitEvent;WaitingQueryAgeMs;WaitingQuery;BlockingPID;BlockingState;BlockingTransactionAgeMs;BlockingQuery`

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

Intended to capture rows from `pg_prepared_xacts`, with fields such
as: - sample timestamp - database - `gid` - `prepared` - prepared age in
milliseconds - owner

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

A subsequent assistant claimed to provide a corrected file and user
later successfully ran the benchmark, but the user did not explicitly
paste the monitor's successful startup output in the latest exchange. Do
not assume the current local `monitor-postgres.ps1` is valid. Ask
for/review its actual contents if further script debugging is needed.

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

### Later prepared transaction analysis --- provenance caution

A later assistant claimed to have inspected two uploaded CSVs and
reported:

  Metric                                        Accounts DB   Transfers DB
  ------------------------------------------- ------------- --------------
  Prepared transaction observations                   1,274          1,276
  Mean observed prepared age                       17.27 ms       17.04 ms
  Maximum observed prepared age                    63.02 ms       55.98 ms
  Samples with `transactionid` waits                    177              0
  Mean waiting connections in those samples            4.88            ---
  Maximum waiting connections                             9            ---

It also claimed: - 840 blocking records total. - 833 records with
`BlockingPID = 0`. - 7 records with a nonzero blocker PID. - The
`PreparedUTC` timestamp column appeared malformed (`THH24` literal)
while `PreparedAgeMs` looked numeric.

**Do not treat these values as verified unless the original CSVs are
available and re-analysed.** The current user message did not include
the CSV contents. The assistant's interpretation that PID 0 means
prepared transaction is a plausible PostgreSQL explanation, but matching
an individual wait to a specific prepared transaction needs stronger
evidence.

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

### Step 3 --- Test row contention by changing account cardinality only

Keep all other benchmark parameters fixed: - distributed mode - 32
threads - 50,000 transfers - 2,000 warm-up - pool size 20 - one
repetition initially, then repeat for statistical reliability

Vary accounts: - 1,000 (baseline) - 5,000 - 10,000

Hypothesis: - If throughput improves and `transactionid` waits fall as
accounts increase, contention from overlapping account access is likely
significant. - If throughput remains flat, investigate other bottlenecks
(XA coordination, database commit/WAL, CPU, connection pool,
Hibernate/JDBC overhead).

Do not claim this is a definitive test without repeating runs and
comparing distributions.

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

## 9. Files and evidence the next LLM should request

To continue accurately, ask the user to provide the following current
files (or inspect them if attached): 1. `monitor-postgres.ps1` ---
actual current version. 2. `run-benchmarks.ps1`. 3. Benchmark
implementation source, especially transfer service and transaction
manager configuration. 4. `pom.xml`. 5. Relevant `application*.yml` /
properties for both data sources and Atomikos. 6. Raw
`postgres-activity-*.csv`. 7. Raw `postgres-blocking-*.csv`. 8. Raw
`postgres-prepared-*.csv`. 9. Latest benchmark result and summary CSV.
10. PostgreSQL schema/migrations for accounts and transfers.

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

## 11. Compact current-state summary

**Current baseline:** distributed mode, 32 threads, 50,000 transfers,
2,000 warm-up, pool size 20, 1,000 accounts. Four reported runs cluster
around 297 TPS with zero failures.

**Main lead:** Accounts DB shows `transactionid` lock waits. A Hibernate
query using `SELECT ... FOR NO KEY UPDATE` on `bank_accounts` was
reported among waiting statements. Prepared XA transactions were
reportedly observed in both databases.

**Unproven:** Whether PID 0 blockers map to prepared transactions in
each sampled case; whether prepared transaction duration materially
causes the throughput plateau; whether lock contention is the dominant
rather than merely one bottleneck.

**Next experiment:** keep all benchmark settings fixed and vary only
account count (1,000 → 5,000 → 10,000), collecting reliable monitoring
and multiple repetitions.

**Most important next action:** inspect the actual current
`monitor-postgres.ps1` and raw CSVs before drawing further conclusions
or generating another replacement script.

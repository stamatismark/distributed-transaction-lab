# Command Reference — Distributed Transaction Lab

This document is the operational guide to the project: one-time setup,
per-session preparation, application and test commands, the full
benchmark protocol, diagnostic procedures and recovery steps. Commands
are PowerShell unless stated otherwise; all paths are relative to the
repository root.

---

## 1. Conventions

- **Working directory.** Start every terminal with
  `Set-Location` to the repository root.
- **Credentials.** The database passwords are never stored in the
  repository. They are supplied per terminal session through
  environment variables (Section 3).
- **Generated output.** Benchmark results go to `benchmarks/results/`;
  monitoring captures to `benchmarks/monitoring/`; environment captures
  to `benchmarks/environment/`; phase-timing CSVs to
  `benchmarks/phase-timings/`; schema dumps to `db/`. See
  `benchmarks/README.md`.
- **Persistence of results.** A benchmark run is valid only if it
  prints `RUN COMPLETED SUCCESSFULLY` and `Balance consistency: VERIFIED`.
  Failed or interrupted runs produce no result row.

---

## 2. Prerequisites and One-Time Setup

### 2.1 Required software

| Component | Version used | Notes |
|---|---|---|
| Java | OpenJDK 21 (Temurin) | `JAVA_HOME` set; Maven wrapper downloads Maven automatically. |
| Maven | Wrapper (`mvnw.cmd`), Maven 3.10.0 | Do not install a separate Maven. |
| PostgreSQL | 17.6 | Server running on `localhost:5432`. |
| MySQL | 8.4.13 Community Server | Server running on `localhost:3306`; needed only for MySQL/mixed modes. |

The client tools are located automatically by the scripts (PATH first,
then `C:\Program Files\PostgreSQL` / `C:\Program Files\MySQL`).

### 2.2 PostgreSQL databases and privileges

The PostgreSQL test databases must exist and be accessible to the
application user `transaction_app`:

| Database | Purpose |
|---|---|
| `transaction_lab_test` | single-database tests and benchmarks (`test` profile) |
| `transaction_lab_distributed_test_accounts` | distributed accounts (schema: `users`, `bank_accounts`) |
| `transaction_lab_distributed_test_transfers` | distributed transfers (schema: `transfers`) |

Schema-only dumps of the distributed test databases (with the required
privileges) are in `db/schema-transaction_lab_distributed_test_*.sql`.
The reset script needs `VACUUM ANALYZE` on accounts and `TRUNCATE` on
transfers; if the tables were created by another role, grant these as
`postgres` (one time):

```powershell
$env:PGPASSWORD = Read-Host "PostgreSQL password (postgres)"
& "C:\Program Files\PostgreSQL\17\bin\psql.exe" -h localhost -U postgres -d transaction_lab_distributed_test_accounts `
  -c "GRANT MAINTAIN ON TABLE public.bank_accounts, public.users TO transaction_app;"
& "C:\Program Files\PostgreSQL\17\bin\psql.exe" -h localhost -U postgres -d transaction_lab_distributed_test_transfers `
  -c "GRANT TRUNCATE, MAINTAIN ON TABLE public.transfers TO transaction_app;"
Remove-Item Env:\PGPASSWORD
```

### 2.3 MySQL provisioning (one time)

After installing MySQL Server (Community 8.4 LTS recommended, not
MariaDB):

```powershell
.\setup-mysql.ps1
```

The script prompts for the MySQL **root** password and asks for the
password of the new MySQL user `transaction_app`. Use the **same
password as the PostgreSQL `transaction_app` user**: the benchmark
profiles pass a single `${DB_PASSWORD}` to both engines. The script
creates:

- databases `transaction_lab_test_mysql`,
  `transaction_lab_distributed_test_accounts_mysql`,
  `transaction_lab_distributed_test_transfers_mysql`;
- user `transaction_app@localhost` and its privileges, including
  `XA_RECOVER_ADMIN` (needed by Atomikos recovery);
- the schemas in `db/schema-mysql-*.sql`.

The script is idempotent and finishes with a connection check for all
three databases plus an `XA RECOVER` privilege check.

### 2.4 Repository secrets

No password is stored in the repository or in tracked files. The
single `${DB_PASSWORD}` environment variable is used by the Spring
profiles; the auxiliary scripts read `DB_PASSWORD`, `PGPASSWORD` or
`MYSQL_PWD` as described in Section 3.

---

## 3. Per-Session Preparation (every new terminal)

Environment variables live only in the current terminal session.

```powershell
Set-Location "C:\Users\stama\Documents\thesis-production\distributed-transaction-lab"
$env:DB_PASSWORD = Read-Host "Enter PostgreSQL password (transaction_app)"
```

### 3.1 Verify PostgreSQL connectivity (5 seconds)

```powershell
$env:PGPASSWORD = $env:DB_PASSWORD
& "C:\Program Files\PostgreSQL\17\pgAdmin 4\runtime\psql.exe" -h localhost -p 5432 -U transaction_app -d transaction_lab_test -t -A -c "SELECT 'OK: ' || current_database();"
Remove-Item Env:\PGPASSWORD
```

Expected output: `OK: transaction_lab_test`. If the command reports
`FATAL: password authentication failed`, stop and correct the password
before running anything. To set a new password for the application
user (as `postgres`):

```powershell
$np = Read-Host "New password for transaction_app"
& "C:\Program Files\PostgreSQL\17\pgAdmin 4\runtime\psql.exe" -h localhost -p 5432 -U postgres -d postgres -c "ALTER USER transaction_app WITH PASSWORD '$np';"
```

### 3.2 Verify MySQL connectivity (optional; MySQL/mixed modes only)

```powershell
$env:MYSQL_PWD = $env:DB_PASSWORD
& "C:\Program Files\MySQL\MySQL Server 8.4\bin\mysql.exe" -h localhost -P 3306 -u transaction_app -D transaction_lab_test_mysql -N -B -e "SELECT 'OK';"
Remove-Item Env:\MYSQL_PWD
```

Expected output: `OK` (the client may print a harmless `Unknown OS
character set` warning on Greek Windows; the scripts filter it).

### 3.3 Environment capture (once per session / machine change)

```powershell
.\capture-environment.ps1          # PostgreSQL: asks for the postgres password
.\capture-mysql-environment.ps1    # MySQL: asks for the root password
```

`capture-environment.ps1` writes
`benchmarks/environment/environment-postgresql.md` (Java/Maven
versions, `SELECT version()`, selected `pg_settings`, hardware) and
dumps both PostgreSQL distributed test schemas into `db/`.
`capture-mysql-environment.ps1` writes
`benchmarks/environment/environment-mysql.md` (version,
durability/XA variables) and dumps the MySQL schemas into `db/`.

### 3.4 Superuser passwords for monitoring

The monitoring and environment scripts connect as `postgres` /
`root`, not as `transaction_app`. They prompt for those passwords
themselves. **Do not leave `PGPASSWORD` or `MYSQL_PWD` set to the
application password in a terminal that will start a monitoring
script**; clear them first (`Remove-Item Env:\PGPASSWORD`,
`Remove-Item Env:\MYSQL_PWD`).

---

## 4. Running the Application

### 4.1 Single-database mode (PostgreSQL)

```powershell
.\mvnw.cmd spring-boot:run
```

### 4.2 Distributed mode (Atomikos 2PC, PostgreSQL–PostgreSQL)

```powershell
.\mvnw.cmd spring-boot:run "-Pdistributed" "-Dspring-boot.run.profiles=distributed" "-Dspring-boot.run.arguments=--server.port=8081"
```

Stop a running application with `Ctrl+C`.

---

## 5. Test Suites

### 5.1 All tests (single + distributed)

```powershell
.\mvnw.cmd clean test "-Pdistributed"
```

Note: this runs every test discovered by Maven, including the
distributed integration tests (which require the distributed test
databases).

### 5.2 Single-database tests only

```powershell
.\mvnw.cmd test "-Dtest=TransferServiceIntegrationTest,TransferRollbackIntegrationTest,TransferConcurrencyIntegrationTest,TransferPerformanceTest"
```

### 5.3 Distributed integration test (PostgreSQL–PostgreSQL)

```powershell
.\mvnw.cmd test "-Pdistributed" "-Dtest=DistributedTransferIntegrationTest"
```

The distributed integration test checks commit and both rollback
directions using the failure injector (`AFTER_ACCOUNTS_UPDATE`,
`AFTER_TRANSFER_INSERT`).

---

## 6. Benchmark Experiments

### 6.1 Benchmark driver

`run-benchmarks.ps1` runs the benchmark test
(`TransferPerformanceBenchmark`) through Maven for one or more modes
and writes result CSVs, summary CSVs and per-run logs to
`benchmarks/results/`.

| Parameter | Default | Meaning |
|---|---|---|
| `-Modes` | `single,distributed` | one or more of `single`, `distributed`, `single-mysql`, `distributed-mysql`, `distributed-mixed` |
| `-Threads` | `2,8,16,32,64` | worker thread counts (`-Threads 32,64` selects a subset) |
| `-Repetitions` | `3` | runs per configuration |
| `-Transfers` | `50000` | measured transfers per run |
| `-Warmup` | `2000` | warm-up transfers per run |
| `-PoolSize` | `20` | HikariCP / Atomikos maximum pool size |
| `-Accounts` | `100` | number of benchmark accounts |
| `-Pattern` | `ring` | `ring` or `random` access pattern |
| `-ResetBetweenRuns` | off | reset the distributed test databases before every run |

Mode-to-profile mapping (automatic):

| Mode | Spring profiles |
|---|---|
| `single` | `test` |
| `single-mysql` | `mysql-test` |
| `distributed` | `distributed,distributed-test` |
| `distributed-mysql` | `distributed,mysql-distributed-test` |
| `distributed-mixed` | `distributed,mixed-distributed-test` |

### 6.2 Experimental protocol (rules)

- Keep the machine otherwise idle during a benchmark block.
- Uniform protocol: 50,000 transfers, 2,000 warm-up, 1,000 accounts,
  pool size 20, `ring` default, 5 repetitions per configuration
  (anchors: 1 repetition).
- Measured runs are **unmonitored**; monitoring is enabled only for
  the D5 diagnostic runs.
- `-ResetBetweenRuns` is used for every distributed mode; single modes
  clean themselves (`ddl-auto=create-drop`).
- Do not interrupt a running benchmark. Every run is validated by the
  correctness gate before its CSV row is written.

### 6.3 PostgreSQL blocks

**S1 — single thread scaling (baseline):**

```powershell
.\run-benchmarks.ps1 -Modes single -Threads 2,8,16,32,64 -Repetitions 5 -Transfers 50000 -Warmup 2000 -PoolSize 20 -Accounts 1000
```

**S2 — single pool scaling with same-session p20 anchor:**

```powershell
.\run-benchmarks.ps1 -Modes single -Threads 32 -Repetitions 5 -Transfers 50000 -Warmup 2000 -PoolSize 10 -Accounts 1000
.\run-benchmarks.ps1 -Modes single -Threads 32 -Repetitions 5 -Transfers 50000 -Warmup 2000 -PoolSize 20 -Accounts 1000
.\run-benchmarks.ps1 -Modes single -Threads 32 -Repetitions 5 -Transfers 50000 -Warmup 2000 -PoolSize 40 -Accounts 1000
```

The middle command is the anchor; the p20 result from S1, measured in
a different session, serves only as the cross-session reference.

**D1 — distributed thread scaling:**

```powershell
.\run-benchmarks.ps1 -Modes distributed -Threads 2,8,16,32,64 -Repetitions 5 -Transfers 50000 -Warmup 2000 -PoolSize 20 -Accounts 1000 -ResetBetweenRuns
```

**D2 — account cardinality (a1000 is D1's t32):**

```powershell
.\run-benchmarks.ps1 -Modes distributed -Threads 32 -Repetitions 5 -Transfers 50000 -Warmup 2000 -PoolSize 20 -Accounts 5000 -ResetBetweenRuns
.\run-benchmarks.ps1 -Modes distributed -Threads 32 -Repetitions 5 -Transfers 50000 -Warmup 2000 -PoolSize 20 -Accounts 10000 -ResetBetweenRuns
```

**D3 — access pattern, ring anchor then random:**

```powershell
.\run-benchmarks.ps1 -Modes distributed -Threads 32 -Repetitions 1 -Transfers 50000 -Warmup 2000 -PoolSize 20 -Accounts 1000 -ResetBetweenRuns
.\run-benchmarks.ps1 -Modes distributed -Threads 32 -Repetitions 5 -Transfers 50000 -Warmup 2000 -PoolSize 20 -Accounts 1000 -Pattern random -ResetBetweenRuns
```

**D4 — pool scaling with p20 anchor:**

```powershell
.\run-benchmarks.ps1 -Modes distributed -Threads 32 -Repetitions 1 -Transfers 50000 -Warmup 2000 -PoolSize 20 -Accounts 1000 -ResetBetweenRuns
.\run-benchmarks.ps1 -Modes distributed -Threads 32 -Repetitions 5 -Transfers 50000 -Warmup 2000 -PoolSize 10 -Accounts 1000 -ResetBetweenRuns
.\run-benchmarks.ps1 -Modes distributed -Threads 32 -Repetitions 5 -Transfers 50000 -Warmup 2000 -PoolSize 40 -Accounts 1000 -ResetBetweenRuns
```

**D5 — monitored PostgreSQL diagnostics** (only runs with monitoring):

1. **Terminal 2** — monitor (connects as `postgres`; enters its own
   password; clear any leftover `PGPASSWORD` first):

   ```powershell
   .\monitor-postgres.ps1 -IntervalSeconds 1
   ```

2. **Terminal 3** — PostgreSQL statistics collector:

   ```powershell
   .\collect-pgstats.ps1
   ```

3. **Terminal 1** — ring run:

   ```powershell
   .\run-benchmarks.ps1 -Modes distributed -Threads 32 -Repetitions 1 -Transfers 50000 -Warmup 2000 -PoolSize 20 -Accounts 1000 -ResetBetweenRuns
   ```

4. After `RUN COMPLETED SUCCESSFULLY`, press `Ctrl+C` in Terminals 2
   and 3, restart both scripts (new output files), then run the random
   variant:

   ```powershell
   .\run-benchmarks.ps1 -Modes distributed -Threads 32 -Repetitions 1 -Transfers 50000 -Warmup 2000 -PoolSize 20 -Accounts 1000 -Pattern random -ResetBetweenRuns
   ```

5. Press `Ctrl+C` in Terminals 2 and 3 after the second run.

### 6.4 Multi-engine blocks (MySQL and heterogeneous)

**S1-MYSQL — single MySQL thread scaling:**

```powershell
.\run-benchmarks.ps1 -Modes single-mysql -Threads 2,8,16,32,64 -Repetitions 5 -Transfers 50000 -Warmup 2000 -PoolSize 20 -Accounts 1000
```

**D1-MYSQL — distributed MySQL–MySQL thread scaling:**

```powershell
.\run-benchmarks.ps1 -Modes distributed-mysql -Threads 2,8,16,32,64 -Repetitions 5 -Transfers 50000 -Warmup 2000 -PoolSize 20 -Accounts 1000 -ResetBetweenRuns
```

**D1-MIXED — heterogeneous MySQL (accounts) – PostgreSQL (transfers):**

```powershell
.\run-benchmarks.ps1 -Modes distributed-mixed -Threads 2,8,16,32,64 -Repetitions 5 -Transfers 50000 -Warmup 2000 -PoolSize 20 -Accounts 1000 -ResetBetweenRuns
```

**D5-MYSQL — monitored MySQL diagnostics:**

```powershell
# Terminal 2 (MySQL root password is prompted by the script)
.\monitor-mysql.ps1 -IntervalSeconds 1
# Terminal 1: ring
.\run-benchmarks.ps1 -Modes distributed-mysql -Threads 32 -Repetitions 1 -Transfers 50000 -Warmup 2000 -PoolSize 20 -Accounts 1000 -ResetBetweenRuns
# stop monitor (Ctrl+C), restart it, then random
.\run-benchmarks.ps1 -Modes distributed-mysql -Threads 32 -Repetitions 1 -Transfers 50000 -Warmup 2000 -PoolSize 20 -Accounts 1000 -Pattern random -ResetBetweenRuns
```

**D5-MIXED — monitored heterogeneous diagnostics (both sides
monitored):**

```powershell
# Terminal 2: .\monitor-mysql.ps1 -IntervalSeconds 1
# Terminal 3: .\monitor-postgres.ps1 -IntervalSeconds 1
# Terminal 4: .\collect-pgstats.ps1
# Terminal 1: ring
.\run-benchmarks.ps1 -Modes distributed-mixed -Threads 32 -Repetitions 1 -Transfers 50000 -Warmup 2000 -PoolSize 20 -Accounts 1000 -ResetBetweenRuns
# Ctrl+C in Terminals 2-4, restart all three, then random
.\run-benchmarks.ps1 -Modes distributed-mixed -Threads 32 -Repetitions 1 -Transfers 50000 -Warmup 2000 -PoolSize 20 -Accounts 1000 -Pattern random -ResetBetweenRuns
```

### 6.5 2PC phase-timing diagnostic runs (Atomikos DEBUG)

`run-2pc-debug.cmd` runs 5,000 transfers (500 warm-up, 32 threads,
pool 20, 1,000 accounts) with Atomikos DEBUG limited to the
phase-relevant packages and writes the raw log to
`benchmarks/debug-logs/`. It takes **two separate profile arguments**
(never one comma-joined argument) and an optional tag:

| Pairing | Command |
|---|---|
| PostgreSQL–PostgreSQL | `.\run-2pc-debug.cmd distributed distributed-test pg` |
| MySQL–MySQL | `.\run-2pc-debug.cmd distributed mysql-distributed-test mysql` |
| Heterogeneous | `.\run-2pc-debug.cmd distributed mixed-distributed-test mixed` |

The command prints the resolved profiles first (for example
`DEBUG run: profiles=distributed,mysql-distributed-test tag=mysql`);
the console stays silent during the run (about 10–25 minutes) and
prints `EXITCODE=0` on success. `DB_PASSWORD` must be set (Section 3);
reset the distributed test data first if needed:

```powershell
.\reset-test-data.ps1 -AccountsEngine mysql -TransfersEngine pg   # or pg/pg, mysql/mysql
```

Parse a raw log into per-transaction phase timings:

```powershell
.\parse-2pc-phases.ps1 -LogPath "benchmarks\debug-logs\2pc-debug-t32-a1000-p20-r1.log" -OutCsv "benchmarks\phase-timings\2pc-phase-timings-postgresql.csv"
.\parse-2pc-phases.ps1 -LogPath "benchmarks\debug-logs\2pc-debug-t32-a1000-p20-r1-mysql.log" -OutCsv "benchmarks\phase-timings\2pc-phase-timings-mysql.csv"
.\parse-2pc-phases.ps1 -LogPath "benchmarks\debug-logs\2pc-debug-t32-a1000-p20-r1-mixed.log" -OutCsv "benchmarks\phase-timings\2pc-phase-timings-mixed.csv"
```

The parser is engine-agnostic: it reconstructs each transaction's
timeline from the Atomikos events (`XAResource.start/end/prepare/commit`,
`commit() done (by application)`) and writes one row per transaction.

---

## 7. Maintenance and Recovery

### 7.1 Test-data reset (manual)

`run-benchmarks.ps1` calls `reset-test-data.ps1` automatically when
`-ResetBetweenRuns` is given in a distributed mode. To run it manually:

```powershell
.\reset-test-data.ps1                                   # PostgreSQL–PostgreSQL
.\reset-test-data.ps1 -AccountsEngine mysql -TransfersEngine mysql
.\reset-test-data.ps1 -AccountsEngine mysql -TransfersEngine pg
```

It deletes benchmark-created users and accounts (logins `benchmark-%`
or `performance-%`) from the accounts database, runs `VACUUM ANALYZE`
(PostgreSQL) or `ANALYZE TABLE` (MySQL), and truncates `transfers` on
the transfers database. It uses `DB_PASSWORD` / `PGPASSWORD` /
`MYSQL_PWD`, or prompts if none is present.

### 7.2 In-doubt XA transactions after an interrupted run

A force-killed benchmark JVM can leave prepared transactions that hold
row locks and block later resets (`ERROR 1205 Lock wait timeout
exceeded` on MySQL; a hanging `DELETE`/`TRUNCATE` on PostgreSQL).

**MySQL** — list and roll back all in-doubt transactions (run as root):

```powershell
$env:MYSQL_PWD = Read-Host "MySQL ROOT password"
.\clean-mysql-xa.ps1
Remove-Item Env:\MYSQL_PWD
```

**PostgreSQL** — list as `postgres` and roll back each `gid` in the
database shown in the `database` column:

```powershell
$env:PGPASSWORD = Read-Host "PostgreSQL password (postgres)"
& "C:\Program Files\PostgreSQL\17\bin\psql.exe" -h localhost -U postgres -d postgres -c "SELECT gid, prepared, owner, database FROM pg_prepared_xacts;"
& "C:\Program Files\PostgreSQL\17\bin\psql.exe" -h localhost -U postgres -d <database> -c "ROLLBACK PREPARED '<gid>';"
Remove-Item Env:\PGPASSWORD
```

### 7.3 Atomikos journals

Atomikos writes journal files (`tmlog*.log`, `tmlog.lck`) into the
repository root. After killing a run, remove stale journals **after**
resolving in-doubt transactions:

```powershell
Remove-Item "tmlog*" -ErrorAction SilentlyContinue
```

A stale journal combined with a different database state can trigger a
recovery loop; always clean both sides together before re-running.

### 7.4 Clean state before re-running

1. confirm no benchmark process is running;
2. resolve in-doubt XA transactions (Section 7.2);
3. remove stale journals (Section 7.3);
4. start the run.

---

## 8. Repository Structure

```
distributed-transaction-lab/
├── pom.xml, mvnw, mvnw.cmd, .gitignore, .gitattributes
├── src/
│   ├── main/java/gr/distributed/transactionlab/      application, config, services, entities
│   ├── main/resources/                               application properties (single, distributed)
│   └── test/                                         benchmark, integration tests, test profiles
├── db/                                               schema-only dumps (PostgreSQL, MySQL)
├── benchmarks/
│   ├── README.md                                     dataset layout and conventions
│   ├── environment/                                  environment captures
│   ├── results/                                      per-block CSVs and logs
│   ├── monitoring/                                   D5 monitoring captures
│   └── phase-timings/                                per-transaction 2PC timings
├── COMMANDS.md                                       this document
├── BENCHMARKS.md                                     performance report and verdict
├── README.md                                         repository overview
├── THESIS.md                                         thesis master document
├── run-benchmarks.ps1                                benchmark driver
├── run-2pc-debug.cmd                                 Atomikos DEBUG phase-timing run
├── reset-test-data.ps1                               test-data reset
├── setup-mysql.ps1                                   MySQL provisioning
├── clean-mysql-xa.ps1                                in-doubt XA cleanup (MySQL)
├── capture-environment.ps1                           PostgreSQL environment capture
├── capture-mysql-environment.ps1                     MySQL environment capture
├── monitor-postgres.ps1                              PostgreSQL monitor
├── monitor-mysql.ps1                                 MySQL monitor
├── collect-pgstats.ps1                               PostgreSQL statistics collector
└── parse-2pc-phases.ps1                              2PC DEBUG log parser
```

---

## 9. Troubleshooting

| Symptom | Cause and action |
|---|---|
| `FATAL: password authentication failed for user "transaction_app"` | Wrong `DB_PASSWORD` in the current terminal. Re-enter it and repeat the Section 3.1 check. To reset the application password see Section 3.1. |
| `Could not resolve placeholder 'DB_PASSWORD'` | `$env:DB_PASSWORD` is not set in this terminal. Run the Section 3 block first. |
| `mysql: Unknown OS character set 'cp737'` | Cosmetic MySQL client warning on Greek Windows; the project scripts filter it. It can be ignored in manual commands. |
| `ERROR 1205 ... Lock wait timeout exceeded` during MySQL reset | In-doubt prepared transactions hold row locks (interrupted earlier run). Run `clean-mysql-xa.ps1` (Section 7.2). |
| PostgreSQL `DELETE` or `TRUNCATE` during reset hangs | In-doubt PostgreSQL prepared transactions. List and roll back `pg_prepared_xacts` (Section 7.2). |
| Benchmark abort with `Connection pool exhausted` | Connections held longer than the borrow timeout; MySQL/mixed profiles use 300 s (`distributed.datasource.borrow-timeout`). Check for a stuck XA transaction first. |
| `XAER_INVAL` on XA resume | Known MySQL Connector/J limitation; fixed by the per-transaction connection handling configured for `jdbc:mysql://` accounts (see `BENCHMARKS.md`, Section 9). |
| `The syntax of the command is incorrect` when starting `run-2pc-debug.cmd` | Use two separate profile arguments, without quotes or commas: `.\run-2pc-debug.cmd distributed mysql-distributed-test mysql`. |
| Debug run `EXITCODE=1` immediately | Usually `DB_PASSWORD` missing (placeholder error) or wrong profile name. Open the raw log in `benchmarks/debug-logs/`. |
| `Access denied for user 'root'@'localhost'` when running monitoring | A stale `MYSQL_PWD` (or `PGPASSWORD`) holding the application password is still set. `Remove-Item Env:\MYSQL_PWD` / `Env:\PGPASSWORD` and retry; monitoring scripts prompt for the superuser password themselves. |
| Result CSV numbers have decimal commas (`299,29`) | Locale format of the driver output. Parse with `Replace(',', '.')` and invariant culture; see `benchmarks/README.md`. |

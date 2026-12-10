# Distributed Transaction Lab — Useful Commands

## 1. PostgreSQL Credentials (every new terminal)

The application user is `transaction_app` (the same user for the
single-database test database and both distributed test databases).
Its password lives **only** in session environment variables — a new
terminal means entering it again.

```powershell
Set-Location "C:\Users\stama\Documents\thesis-production\distributed-transaction-lab"
$env:DB_PASSWORD = Read-Host "Enter PostgreSQL password (transaction_app)"
```

**5-second verification — do not run any benchmark without seeing `OK`:**

```powershell
$env:PGPASSWORD = $env:DB_PASSWORD
& "C:\Program Files\PostgreSQL\17\pgAdmin 4\runtime\psql.exe" -h localhost -p 5432 -U transaction_app -d transaction_lab_test -t -A -c "SELECT 'OK: ' || current_database();"
```

Expected answer: `OK: transaction_lab_test` (this simultaneously proves
the PostgreSQL service is running). If it prints
`FATAL: password authentication failed`, stop — two failed benchmark
blocks on 2026-12-10 paid for skipping this check. To set a new
password for the application user:

```powershell
$np = Read-Host "New password for transaction_app"
& "C:\Program Files\PostgreSQL\17\pgAdmin 4\runtime\psql.exe" -h localhost -p 5432 -U postgres -d postgres -c "ALTER USER transaction_app WITH PASSWORD '$np';"
```

(The `postgres` user has a **different** password from `transaction_app`
— only the monitoring/environment scripts use it, and they prompt for
it themselves.)

## 2. Run Single-Database Application

```powershell
.\mvnw.cmd spring-boot:run
```

## 3. Run Distributed Application (Atomikos 2PC)

```powershell
.\mvnw.cmd spring-boot:run "-Pdistributed" "-Dspring-boot.run.profiles=distributed" "-Dspring-boot.run.arguments=--server.port=8081"
```

## 4. Run All Tests (single + distributed)

```powershell
.\mvnw.cmd clean test "-Pdistributed"
```

**Note:** with the current setup this command executes every test
discovered by Maven, including the distributed tests.

## 5. Run Single-Database Tests Only

```powershell
.\mvnw.cmd test "-Dtest=TransferServiceIntegrationTest,TransferRollbackIntegrationTest,TransferConcurrencyIntegrationTest,TransferPerformanceTest"
```

## 6. Run Distributed Integration Tests

```powershell
.\mvnw.cmd test "-Pdistributed" "-Dtest=DistributedTransferIntegrationTest"
```

## 7. Benchmark Blocks (Part B matrix)

Rules: keep the machine otherwise idle; measured runs run **without**
monitoring; `-ResetBetweenRuns` applies to distributed mode only (single
mode cleans itself via `ddl-auto=create-drop`); every completed block is
committed in its own git commit. Uniform protocol everywhere: 50,000
transfers, 2,000 warm-up, 1,000 accounts, `ring` access pattern
(default) unless stated otherwise.

### S1 — Single thread scaling (baseline of the comparison)

```powershell
.\run-benchmarks.ps1 -Modes single -Threads 2,8,16,32,64 -Repetitions 5 -Transfers 50000 -Warmup 2000 -PoolSize 20 -Accounts 1000
```

Measures how single-database throughput scales with concurrency; also
serves as the p20 reference for S2.

### S2 — Single pool scaling (+ p20 anchor)

```powershell
.\run-benchmarks.ps1 -Modes single -Threads 32 -Repetitions 5 -Transfers 50000 -Warmup 2000 -PoolSize 10 -Accounts 1000
.\run-benchmarks.ps1 -Modes single -Threads 32 -Repetitions 5 -Transfers 50000 -Warmup 2000 -PoolSize 20 -Accounts 1000
.\run-benchmarks.ps1 -Modes single -Threads 32 -Repetitions 5 -Transfers 50000 -Warmup 2000 -PoolSize 40 -Accounts 1000
```

The middle command (p20) is an **anchor**: if significant time has
passed since S1, the p10/p20/p40 comparison stays within one session.

### D1 — Distributed thread scaling (the plateau)

```powershell
.\run-benchmarks.ps1 -Modes distributed -Threads 2,8,16,32,64 -Repetitions 5 -Transfers 50000 -Warmup 2000 -PoolSize 20 -Accounts 1000 -ResetBetweenRuns
```

Measures the distributed throughput plateau across thread counts
(expected: flat ~300+ TPS from 8 threads onward, latency scaling
linearly with threads).

### D2 — Cardinality (tests whether contention depends on account count)

```powershell
.\run-benchmarks.ps1 -Modes distributed -Threads 32 -Repetitions 5 -Transfers 50000 -Warmup 2000 -PoolSize 20 -Accounts 5000 -ResetBetweenRuns
.\run-benchmarks.ps1 -Modes distributed -Threads 32 -Repetitions 5 -Transfers 50000 -Warmup 2000 -PoolSize 20 -Accounts 10000 -ResetBetweenRuns
```

(a1000 is covered by D1's t32 block.) A flat result means the lock
convoy is adjacency-driven, not cardinality-driven.

### D3 — Access pattern (the decisive test)

```powershell
.\run-benchmarks.ps1 -Modes distributed -Threads 32 -Repetitions 1 -Transfers 50000 -Warmup 2000 -PoolSize 20 -Accounts 1000 -ResetBetweenRuns
.\run-benchmarks.ps1 -Modes distributed -Threads 32 -Repetitions 5 -Transfers 50000 -Warmup 2000 -PoolSize 20 -Accounts 1000 -Pattern random -ResetBetweenRuns
```

The `random` pattern picks two distinct accounts uniformly at random per
transfer. If it breaks the plateau → the ring lock convoy is the
culprit; if it stays flat → XA/2PC coordination overhead is the
culprit. The first run is an anchor for session drift.

### D4 — Distributed pool scaling

```powershell
.\run-benchmarks.ps1 -Modes distributed -Threads 32 -Repetitions 1 -Transfers 50000 -Warmup 2000 -PoolSize 20 -Accounts 1000 -ResetBetweenRuns
.\run-benchmarks.ps1 -Modes distributed -Threads 32 -Repetitions 5 -Transfers 50000 -Warmup 2000 -PoolSize 10 -Accounts 1000 -ResetBetweenRuns
.\run-benchmarks.ps1 -Modes distributed -Threads 32 -Repetitions 5 -Transfers 50000 -Warmup 2000 -PoolSize 40 -Accounts 1000 -ResetBetweenRuns
```

(First run is an anchor, same as in D3.)

### D5 — Diagnostics (the ONLY runs with monitoring)

**Terminal 2** (connects as user `postgres` — the script prompts for the
password itself; do NOT set `PGPASSWORD` here):

```powershell
.\monitor-postgres.ps1 -IntervalSeconds 1
```

**Terminal 3** (same rule):

```powershell
.\collect-pgstats.ps1
```

**Terminal 1** (two runs; stop monitor/collector between them and after):

```powershell
.\run-benchmarks.ps1 -Modes distributed -Threads 32 -Repetitions 1 -Transfers 50000 -Warmup 2000 -PoolSize 20 -Accounts 1000 -ResetBetweenRuns
.\run-benchmarks.ps1 -Modes distributed -Threads 32 -Repetitions 1 -Transfers 50000 -Warmup 2000 -PoolSize 20 -Accounts 1000 -Pattern random -ResetBetweenRuns
```

Last, the 2PC phase-timing run (keep its DEBUG log):

```powershell
.\mvnw.cmd test "-Dtest=TransferPerformanceBenchmark" "-Pdistributed" "-Dspring.profiles.active=distributed,distributed-test" "-Dbenchmark.threads=32" "-Dbenchmark.transfers=50000" "-Dbenchmark.warmup=2000" "-Dbenchmark.pool-size=20" "-Dbenchmark.accounts=1000" "-Dlogging.level.com.atomikos=DEBUG"
```

## 8. Reset Test Data (manual — rarely needed)

```powershell
.\reset-test-data.ps1
```

Deletes the users and bank accounts whose email matches
`benchmark-%` / `performance-%` from the accounts database (followed by
`VACUUM ANALYZE`), and runs `TRUNCATE transfers` on the transfers
database. Not needed before single-mode runs.

## Notes

- The database password is never stored in GitHub or in project files.
- To stop the application, press `Ctrl + C`.
- Environment capture (versions, `pg_settings`, schema dumps):
  `.\capture-environment.ps1` — it asks for the **postgres** password.
- Script and result documentation: see `benchmarks\README.md`.

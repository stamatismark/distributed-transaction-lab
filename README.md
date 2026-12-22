# Distributed Transaction Lab

Experimental evaluation of consistent access to multiple databases:
a money-transfer application running on a single PostgreSQL or MySQL
database (local transactions) or across two databases coordinated by
Atomikos 6.0.1 two-phase commit (XA).

The evaluated configurations are PostgreSQL–PostgreSQL, MySQL–MySQL
and heterogeneous MySQL (accounts) – PostgreSQL (transfers).

## Document Index

| Document | Purpose |
|---|---|
| `distributed-transaction-lab-context.md` | Thesis master document: problem statement, background, design, methodology, results, discussion, conclusion. |
| `BENCHMARKS.md` | Benchmark report: full result tables, cross-engine comparison, verdict, data provenance. |
| `COMMANDS.md` | Operational reference: one-time setup, per-session preparation, application/tests, benchmark protocol, diagnostics, recovery. |
| `benchmarks/README.md` | Benchmark dataset layout, formats and known caveats. |

## Repository Layout

```
src/                  Java 21 / Spring Boot 4.0.8 application, tests and profiles
db/                   schema-only dumps of the PostgreSQL and MySQL test databases
benchmarks/           curated dataset (environment, results, monitoring, phase-timings)
*.ps1, run-2pc-debug.cmd   experiment, monitoring, capture and recovery scripts
```

## Key Results

| Configuration | Single-database baseline (t32) | Distributed plateau (t32) | Mean latency (t32) | Total 2PC phase time |
|---|---:|---:|---:|---:|
| PostgreSQL–PostgreSQL | 8,764.80 TPS | 320.06 TPS | 99.95 ms | 21 ms |
| MySQL(accounts)–PostgreSQL(transfers) | — | 201.28 TPS | 158.93 ms | 50 ms |
| MySQL–MySQL | 1,463.01 TPS | 149.12 TPS | 214.53 ms | 67 ms |

The distributed ceiling is the price of the 2PC coordination window, not
row-lock contention: the random access pattern removes most lock
waiting without changing throughput. Full evidence and provenance are in
`BENCHMARKS.md`.

## Quick Start

1. Prepare databases and credentials as described in `COMMANDS.md`
   Sections 2–3.
2. Run a benchmark block, for example:

   ```powershell
   .\run-benchmarks.ps1 -Modes distributed -Threads 32 -Repetitions 5 -Transfers 50000 -Warmup 2000 -PoolSize 20 -Accounts 1000 -ResetBetweenRuns
   ```

3. Results are written to `benchmarks/results/`.

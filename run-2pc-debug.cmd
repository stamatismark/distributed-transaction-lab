@echo off
rem 2PC phase-timing run (Atomikos DEBUG) with NATIVE file redirection.
rem Output goes straight to the log file at disk speed - the console
rem stays silent until the run finishes, then prints the exit code.
rem Reduced size (5,000 transfers / 500 warm-up): the purpose is phase
rem timings, not throughput comparison.
rem DEBUG is narrowed to the phase-relevant packages only
rem (icatch.imp = coordinator state transitions, datasource.xa =
rem XAResource start/end/prepare/commit). Full com.atomikos=DEBUG logs
rem ~200+ lines per transaction, which pushed individual transactions
rem past the JTA timeout and aborted the run.
rem
rem Usage:  run-2pc-debug.cmd [spring-profiles] [tag]
rem   default: distributed,distributed-test  (PostgreSQL-PostgreSQL)
rem   MySQL:   run-2pc-debug.cmd "distributed,mysql-distributed-test" mysql
rem   Mixed:   run-2pc-debug.cmd "distributed,mixed-distributed-test" mixed
set "PROFILES=%~1"
if "%PROFILES%"=="" set "PROFILES=distributed,distributed-test"
set "TAG=%~2"
if "%TAG%"=="" set "TAG=pg"
cd /d "%~dp0"
call mvnw.cmd test "-Dtest=TransferPerformanceBenchmark" "-Pdistributed" "-Dspring.profiles.active=%PROFILES%" "-Dbenchmark.threads=32" "-Dbenchmark.transfers=5000" "-Dbenchmark.warmup=500" "-Dbenchmark.pool-size=20" "-Dbenchmark.accounts=1000" "-Dlogging.level.com.atomikos.icatch.imp=DEBUG" "-Dlogging.level.com.atomikos.datasource.xa=DEBUG" 1>"benchmarks\2pc-debug-t32-a1000-p20-r1-%TAG%.log" 2>&1
echo EXITCODE=%ERRORLEVEL%

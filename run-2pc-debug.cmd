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
rem Usage:  run-2pc-debug.cmd <profile1> <profile2> [tag]
rem   PostgreSQL: run-2pc-debug.cmd distributed distributed-test pg
rem   MySQL:      run-2pc-debug.cmd distributed mysql-distributed-test mysql
rem   Mixed:      run-2pc-debug.cmd distributed mixed-distributed-test mixed
rem
rem NOTE: the two profiles are passed as TWO separate arguments
rem (never one comma-joined string): cmd.exe treats commas as
rem argument separators, which split a comma-joined profiles string
rem and silently ran the wrong database configuration.
rem
rem The raw log goes to benchmarks\debug-logs\, which is gitignored;
rem the committed analysis output is produced from it by
rem parse-2pc-phases.ps1.
set "P1=%~1"
set "P2=%~2"
set "TAG=%~3"
if "%TAG%"=="" set "TAG=pg"
if "%P2%"=="" (
    echo ERROR: two profile arguments are required.
    echo Example: run-2pc-debug.cmd distributed mysql-distributed-test mysql
    exit /b 1
)
echo DEBUG run: profiles=%P1%,%P2%  tag=%TAG%
cd /d "%~dp0"
if not exist "benchmarks\debug-logs" mkdir "benchmarks\debug-logs"
call mvnw.cmd test "-Dtest=TransferPerformanceBenchmark" "-Pdistributed" "-Dspring.profiles.active=%P1%,%P2%" "-Dbenchmark.threads=32" "-Dbenchmark.transfers=5000" "-Dbenchmark.warmup=500" "-Dbenchmark.pool-size=20" "-Dbenchmark.accounts=1000" "-Dlogging.level.com.atomikos.icatch.imp=DEBUG" "-Dlogging.level.com.atomikos.datasource.xa=DEBUG" 1>"benchmarks\debug-logs\2pc-debug-t32-a1000-p20-r1-%TAG%.log" 2>&1
echo EXITCODE=%ERRORLEVEL%

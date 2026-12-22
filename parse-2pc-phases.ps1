param(
    [string]$LogPath = "benchmarks\debug-logs\2pc-debug-t32-a1000-p20-r1.log",
    [string]$OutCsv = "benchmarks\phase-timings\2pc-phase-timings.csv"
)

$ErrorActionPreference = "Stop"

# Parses the Atomikos DEBUG log produced by run-2pc-debug.cmd into
# per-transaction 2PC phase timings.
#
# Timeline of one JTA transfer transaction (all events on the worker
# thread that called commit()):
#   XAResource.start/end x N   - branch work (accounts + transfers)
#   "commit() done (by application)" - logged when the application's
#                                     JTA commit() call enters the
#                                     coordinator (NOT when it returns)
#   XAResource.prepare x 2      - phase 1 on both resources
#   [ coordinator window ]      - DecisionMs: journal write +
#                                 serialized orchestration
#   XAResource.commit x 2       - phase 2 on both resources
#
# The commit-done marker line carries a transaction id whose numbering
# does NOT match the XID gtrid, so marker and events are joined by
# THREAD SEQUENCE instead: the marker on thread T belongs to the
# transaction most recently started on T.

$eventRe = [regex]'^(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d):(\d\d)\.(\d{3})\+.*?\[([^\]]+)\] c\.a\.datasource\.xa\.XAResourceTransaction\s*: XAResource\.(start|end|prepare|commit) \( XID: ([0-9A-F]+):[0-9A-F]+.{0,80}?on resource (\w+)'
$doneRe  = [regex]'^(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d):(\d\d)\.(\d{3})\+.*?\[([^\]]+)\] c\.a\.icatch\.imp\.CompositeTransactionImp\s*: commit\(\) done \(by application\)'

function Get-MsOfDay([int]$h, [int]$m, [int]$s, [int]$ms) {
    return (($h * 3600 + $m * 60 + $s) * 1000 + $ms)
}

$transactions = @{}   # gtrid -> events
$currentTxByThread = @{}   # thread -> gtrid currently being committed
$warmupBoundaryMs = -1
$warmupPending = $false
$lineCount = 0

foreach ($line in [System.IO.File]::ReadLines((Resolve-Path $LogPath).Path)) {
    $lineCount++
    if ($warmupBoundaryMs -lt 0 -and $line -like '*Warm-up completed.*') { $warmupPending = $true }

    $m = $eventRe.Match($line)
    if ($m.Success) {
        $ms = Get-MsOfDay ([int]$m.Groups[4].Value) ([int]$m.Groups[5].Value) ([int]$m.Groups[6].Value) ([int]$m.Groups[7].Value)
        if ($warmupPending -and $warmupBoundaryMs -lt 0) { $warmupBoundaryMs = $ms; $warmupPending = $false }
        $thread = $m.Groups[8].Value
        $gtrid = $m.Groups[10].Value
        if (-not $transactions.ContainsKey($gtrid)) {
            $transactions[$gtrid] = @{
                Start = @{}; End = @{}; Prepare = @{}; Commit = @{}
                CommitInvokeMs = $null
            }
        }
        $t = $transactions[$gtrid]
        $resource = $m.Groups[11].Value
        $phase = $m.Groups[9].Value
        switch ($phase) {
            'start'   { $t.Start[$resource] = $ms; $currentTxByThread[$thread] = $gtrid }
            'end'     { $t.End[$resource] = $ms }
            'prepare' { $t.Prepare[$resource] = $ms }
            'commit'  { $t.Commit[$resource] = $ms }
        }
        continue
    }

    $d = $doneRe.Match($line)
    if ($d.Success) {
        $ms = Get-MsOfDay ([int]$d.Groups[4].Value) ([int]$d.Groups[5].Value) ([int]$d.Groups[6].Value) ([int]$d.Groups[7].Value)
        if ($warmupPending -and $warmupBoundaryMs -lt 0) { $warmupBoundaryMs = $ms; $warmupPending = $false }
        $thread = $d.Groups[8].Value
        $g = $currentTxByThread[$thread]
        if ($g -and $transactions.ContainsKey($g) -and $null -eq $transactions[$g].CommitInvokeMs) {
            $transactions[$g].CommitInvokeMs = $ms
        }
    }
}

Write-Host "Scanned $lineCount lines; transactions with XA events: $($transactions.Count); warmup boundary ms-of-day: $warmupBoundaryMs"

$rows = New-Object System.Collections.Generic.List[object]
$incomplete = 0

foreach ($gtrid in $transactions.Keys) {
    $t = $transactions[$gtrid]
    if ($t.Prepare.Count -lt 2 -or $t.Commit.Count -lt 2 -or $t.End.Count -lt 1) { $incomplete++; continue }
    if ($null -eq $t.CommitInvokeMs) { $incomplete++; continue }

    $endLast = ($t.End.Values | Measure-Object -Maximum).Maximum
    $invoke = $t.CommitInvokeMs
    $prepFirst = ($t.Prepare.Values | Measure-Object -Minimum).Minimum
    $prepLast = ($t.Prepare.Values | Measure-Object -Maximum).Maximum
    $commitFirst = ($t.Commit.Values | Measure-Object -Minimum).Minimum
    $commitLast = ($t.Commit.Values | Measure-Object -Maximum).Maximum

    $rows.Add([PSCustomObject]@{
        IsMeasured                    = ($endLast -gt $warmupBoundaryMs)
        EndLastMsOfDay                = $endLast
        CommitInvokeMsOfDay           = $invoke
        PrepareFirstMsOfDay           = $prepFirst
        PrepareLastMsOfDay            = $prepLast
        CommitFirstMsOfDay            = $commitFirst
        CommitLastMsOfDay             = $commitLast
        EndToCommitInvokeMs           = [math]::Round($invoke - $endLast, 1)
        CommitInvokeToPrepareFirstMs  = [math]::Round($prepFirst - $invoke, 1)
        PrepareSpanMs                 = [math]::Round($prepLast - $prepFirst, 1)
        DecisionMs                    = [math]::Round($commitFirst - $prepLast, 1)
        CommitSpanMs                  = [math]::Round($commitLast - $commitFirst, 1)
        Total2pcMs                    = [math]::Round($commitLast - $invoke, 1)
    })
}

Write-Host "Complete 2-phase transactions: $($rows.Count) (skipped incomplete: $incomplete)"

$rows | Sort-Object EndLastMsOfDay |
    Export-Csv -Path $OutCsv -NoTypeInformation -Encoding UTF8 -Delimiter ";"
Write-Host "Per-transaction CSV written: $OutCsv"

function Stat([double[]]$values) {
    if ($values.Count -eq 0) { return $null }
    $sorted = $values | Sort-Object
    $mean = ($values | Measure-Object -Average).Average
    $median = $sorted[[int][math]::Floor($sorted.Count / 2)]
    $p95 = $sorted[[int][math]::Floor($sorted.Count * 0.95)]
    return @{ N = $values.Count; Mean = [math]::Round($mean, 2); Median = [math]::Round($median, 2); P95 = [math]::Round($p95, 2) }
}

foreach ($measured in @($true, $false)) {
    $sel = @($rows | Where-Object { $_.IsMeasured -eq $measured })
    if ($sel.Count -eq 0) { continue }
    Write-Host ""
    Write-Host ("===== {0} transactions =====" -f ($(if ($measured) { "MEASURED" } else { "WARM-UP" })))
    foreach ($col in @('EndToCommitInvokeMs', 'CommitInvokeToPrepareFirstMs', 'PrepareSpanMs', 'DecisionMs', 'CommitSpanMs', 'Total2pcMs')) {
        $vals = @($sel | ForEach-Object { [double]($_.PSObject.Properties[$col].Value) })
        $s = Stat $vals
        "{0,-28} n={1,5}  mean {2,8:N2} ms  median {3,8:N2} ms  p95 {4,8:N2} ms" -f $col, $s.N, $s.Mean, $s.Median, $s.P95
    }
    if ($measured) {
        $first = ($sel | Measure-Object EndLastMsOfDay -Minimum).Minimum
        $last = ($sel | Measure-Object CommitLastMsOfDay -Maximum).Maximum
        $durSec = [math]::Round(($last - $first) / 1000.0, 1)
        $tps = [math]::Round($sel.Count / (($last - $first) / 1000.0), 1)
        Write-Host ("Measured window: {0} transactions in {1} s -> effective {2} TPS (DEBUG-logged run; not comparable to normal runs)" -f $sel.Count, $durSec, $tps)
    }
}

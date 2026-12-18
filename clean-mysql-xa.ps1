param(
    [string]$HostName = "localhost",
    [ValidateRange(1, 65535)][int]$Port = 3306,
    [string]$RootUser = "root"
)

# ============================================================
# CLEANS IN-DOUBT PREPARED XA TRANSACTIONS ON MySQL
# (left behind when a benchmark JVM was force-killed mid-2PC).
#
# Lists in-doubt xids with XA RECOVER, rolls each one back
# (the benchmark test data is throwaway - rollback is the
# correct resolution), then verifies the list is empty.
#
# Why rollback: the in-doubt xids hold row locks on the test
# tables; they block every subsequent DELETE/TRUNCATE reset
# (ERROR 1205 Lock wait timeout).
#
# Run as MySQL root (XA RECOVER/ROLLBACK need XA_RECOVER_ADMIN).
# ============================================================

$ErrorActionPreference = "Stop"

Set-Location $PSScriptRoot

function Find-Mysql {
    $command = Get-Command mysql.exe -ErrorAction SilentlyContinue
    if ($command) { return $command.Source }
    $candidates = @(
        Get-ChildItem "C:\Program Files\MySQL" -Filter "mysql.exe" -Recurse -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -match "\\bin\\" } |
            Select-Object -ExpandProperty FullName
    )
    if ($candidates.Count -eq 0) {
        throw "mysql.exe not found."
    }
    return $candidates | Select-Object -Last 1
}

$mysql = Find-Mysql
Write-Host "mysql client: $mysql"

$passwordSetByScript = $false
if (-not $env:MYSQL_PWD) {
    $secure = Read-Host "Enter MySQL ROOT password" -AsSecureString
    $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try {
        $env:MYSQL_PWD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)
        $passwordSetByScript = $true
    } finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr)
    }
}

function Invoke-MySqlCapture {
    param([string]$Sql)

    $previousEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $output = & $mysql -h $HostName -P "$Port" -u $RootUser -N -B -e $Sql 2>&1
    } finally {
        $ErrorActionPreference = $previousEap
    }

    $text = ($output | ForEach-Object { [string]$_ }) |
        Where-Object { $_ -notmatch "Unknown OS character set|Switching to the default character set" }
    return @{ Output = $text; ExitCode = $LASTEXITCODE }
}

try {
    Write-Host ""
    Write-Host "Listing in-doubt prepared transactions..."

    # CONVERT renders the xid bytes as hex so they survive the
    # console codepage (cp737 etc.) unharmed.
    $result = Invoke-MySqlCapture -Sql "XA RECOVER;"
    if ($result.ExitCode -ne 0) {
        throw "XA RECOVER failed: $($result.Output -join ' ')"
    }

    $rows = @($result.Output | Where-Object { $_ -match '^\d' })
    Write-Host "In-doubt transactions found: $($rows.Count)"

    if ($rows.Count -eq 0) {
        Write-Host "Nothing to clean. The databases are free of in-doubt XA transactions."
    } else {
        foreach ($row in $rows) {
            # Row format (tab-separated): formatID, gtrid_len, bqual_len, data
            # With plain XA RECOVER the data column is the RAW xid bytes
            # (benchmark xids are pure ASCII, so raw characters are the
            # actual gtrid/bqual strings).
            $parts = $row -split "`t"
            $formatId = [int]$parts[0]
            $gtridLength = [int]$parts[1]
            $bqualLength = [int]$parts[2]
            $data = $parts[3]

            $gtrid = $data.Substring(0, $gtridLength)
            $bqual = $data.Substring($gtridLength, $bqualLength)

            $gtridSql = $gtrid.Replace("'", "''").Replace('\', '\\')
            $bqualSql = $bqual.Replace("'", "''").Replace('\', '\\')

            Write-Host ("  Rolling back xid (formatID={0}, gtrid='{1}')..." -f $formatId, $gtrid)

            $rb = Invoke-MySqlCapture -Sql "XA ROLLBACK '$gtridSql', '$bqualSql', $formatId;"
            if ($rb.ExitCode -ne 0) {
                Write-Warning ("  XA ROLLBACK failed: {0}" -f ($rb.Output -join ' '))
            }
        }

        $verify = Invoke-MySqlCapture -Sql "XA RECOVER;"
        $remaining = @($verify.Output | Where-Object { $_ -match '^\d' })
        Write-Host ""
        Write-Host "In-doubt transactions remaining after cleanup: $($remaining.Count)"
        if ($remaining.Count -gt 0) {
            Write-Warning "Some xids could not be rolled back - paste the output above and we will handle them."
        } else {
            Write-Host "All in-doubt transactions cleared. Row locks released - the reset will now work."
        }
    }
} finally {
    if ($passwordSetByScript) { Remove-Item Env:\MYSQL_PWD -ErrorAction SilentlyContinue }
}

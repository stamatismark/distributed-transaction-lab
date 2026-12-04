param(
    [string]$HostName = "localhost",
    [ValidateRange(1, 65535)][int]$Port = 5432,
    [string]$Username = "transaction_app",
    [string]$AccountsDatabase = "transaction_lab_distributed_test_accounts",
    [string]$TransfersDatabase = "transaction_lab_distributed_test_transfers"
)

$ErrorActionPreference = "Stop"

# ==========================================
# LOCATE PSQL
# ==========================================

$psqlCommand = Get-Command psql.exe -ErrorAction SilentlyContinue
if ($psqlCommand) {
    $psql = $psqlCommand.Source
} else {
    $psqlCandidates = @(
        Get-ChildItem "C:\Program Files\PostgreSQL" -Filter "psql.exe" -Recurse -ErrorAction SilentlyContinue |
            Select-Object -ExpandProperty FullName
    )
    if ($psqlCandidates.Count -eq 0) {
        throw "psql.exe not found. Install PostgreSQL client tools or add PostgreSQL\bin to PATH."
    }
    $psql = $psqlCandidates | Select-Object -Last 1
}

# ==========================================
# NATIVE INVOCATION HELPER
# ==========================================

# Capture stdout+stderr without letting PowerShell 5.1 turn stderr
# lines into terminating NativeCommandErrors.
function Invoke-PsqlCapture {
    param([string[]]$Arguments)

    $previousEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $output = & $psql @Arguments 2>&1
    } finally {
        $ErrorActionPreference = $previousEap
    }

    $text = ($output | ForEach-Object { [string]$_ })
    return @{ Output = $text; ExitCode = $LASTEXITCODE }
}

# ==========================================
# PASSWORD (DB_PASSWORD / PGPASSWORD)
# ==========================================

# Prefer an existing PGPASSWORD; otherwise use the application's
# DB_PASSWORD environment variable; otherwise prompt once.
$passwordSetByScript = $false
if (-not $env:PGPASSWORD) {
    if ($env:DB_PASSWORD) {
        $env:PGPASSWORD = $env:DB_PASSWORD
    } else {
        $secure = Read-Host "Enter PostgreSQL password (user: $Username)" -AsSecureString
        $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
        try {
            $env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)
            $passwordSetByScript = $true
        } finally {
            [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr)
        }
    }
}

# ==========================================
# RESET SQL
# ==========================================

# Accounts database: remove benchmark-created users and their bank
# accounts, then reclaim space. Each statement runs in its own implicit
# transaction (VACUUM cannot run inside a multi-statement transaction).
$accountsStatements = @(
    "DELETE FROM bank_accounts WHERE user_id IN (SELECT id FROM users WHERE email LIKE 'benchmark-%' OR email LIKE 'performance-%')",
    "DELETE FROM users WHERE email LIKE 'benchmark-%' OR email LIKE 'performance-%'",
    "VACUUM ANALYZE bank_accounts",
    "VACUUM ANALYZE users"
)

# Transfers database: drop every recorded transfer.
$transfersStatements = @(
    "TRUNCATE TABLE transfers"
)

try {
    Write-Host "Resetting accounts database: $AccountsDatabase"

    $arguments = @(
        '-X', '-w', '-v', 'ON_ERROR_STOP=1',
        '-h', $HostName, '-p', "$Port", '-U', $Username,
        '-d', $AccountsDatabase
    )
    foreach ($statement in $accountsStatements) {
        $arguments += @('-c', $statement)
    }

    $result = Invoke-PsqlCapture -Arguments $arguments
    if ($result.ExitCode -ne 0) {
        throw "Accounts database reset failed: $($result.Output -join ' ')"
    }
    Write-Host ($result.Output -join ' ')

    Write-Host "Resetting transfers database: $TransfersDatabase"

    $arguments = @(
        '-X', '-w', '-v', 'ON_ERROR_STOP=1',
        '-h', $HostName, '-p', "$Port", '-U', $Username,
        '-d', $TransfersDatabase
    )
    foreach ($statement in $transfersStatements) {
        $arguments += @('-c', $statement)
    }

    $result = Invoke-PsqlCapture -Arguments $arguments
    if ($result.ExitCode -ne 0) {
        throw "Transfers database reset failed: $($result.Output -join ' ')"
    }
    Write-Host ($result.Output -join ' ')

    Write-Host "Test data reset completed."
} finally {
    if ($passwordSetByScript) { Remove-Item Env:\PGPASSWORD -ErrorAction SilentlyContinue }
}

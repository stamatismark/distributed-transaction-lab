param(
    [string]$HostName = "localhost",
    [ValidateRange(1, 65535)][int]$Port = 5432,
    [string]$Username = "postgres",
    [string[]]$Databases = @(
        "transaction_lab_distributed_test_accounts",
        "transaction_lab_distributed_test_transfers"
    )
)

$ErrorActionPreference = "Stop"

Set-Location $PSScriptRoot

# ==========================================
# LOCATE POSTGRESQL CLIENT TOOLS
# ==========================================

function Find-PostgresTool {
    param([string]$ToolName)

    $command = Get-Command $ToolName -ErrorAction SilentlyContinue
    if ($command) {
        return $command.Source
    }

    $candidates = @(
        Get-ChildItem "C:\Program Files\PostgreSQL" -Filter $ToolName -Recurse -ErrorAction SilentlyContinue |
            Select-Object -ExpandProperty FullName
    )
    if ($candidates.Count -eq 0) {
        throw "$ToolName not found. Install PostgreSQL client tools or add PostgreSQL\bin to PATH."
    }
    return ($candidates | Select-Object -Last 1)
}

$psql = Find-PostgresTool "psql.exe"
$pgDump = Find-PostgresTool "pg_dump.exe"

Write-Host "psql:    $psql"
Write-Host "pg_dump: $pgDump"

# ==========================================
# HELPERS
# ==========================================

# Run a console command with stderr merged into stdout at the cmd.exe
# level. On Windows PowerShell 5.1, "native 2>&1" wraps stderr lines in
# ErrorRecords, and $ErrorActionPreference = Stop would turn tools that
# legitimately write to stderr (java -version) into terminating errors.
# Going through cmd.exe avoids that.
function Invoke-ConsoleCommand {
    param([string]$CommandText)

    $output = cmd /c "$CommandText 2>&1"
    $text = ($output | ForEach-Object { [string]$_ }) -join [Environment]::NewLine
    $failed = ($LASTEXITCODE -ne 0)
    return @{ Output = $text; Failed = $failed }
}

# Run a native PostgreSQL client tool and capture stdout+stderr without
# letting PowerShell 5.1 turn stderr lines into terminating
# NativeCommandErrors.
function Invoke-NativeCapture {
    param([string]$Executable, [string[]]$Arguments)

    $previousEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $output = & $Executable @Arguments 2>&1
    } finally {
        $ErrorActionPreference = $previousEap
    }

    $text = ($output | ForEach-Object { [string]$_ })
    return @{ Output = $text; ExitCode = $LASTEXITCODE }
}

function Invoke-PsqlQuery {
    param([string]$Database, [string]$Query)

    $arguments = @(
        '-X', '-w', '-v', 'ON_ERROR_STOP=1',
        '-h', $HostName, '-p', "$Port", '-U', $Username,
        '-d', $Database, '-t', '-A', '-F', '|',
        '-c', $Query
    )

    $result = Invoke-NativeCapture -Executable $psql -Arguments $arguments
    if ($result.ExitCode -ne 0) {
        throw "psql query failed against ${Database}: $($result.Output -join ' ')"
    }
    return $result.Output
}

# ==========================================
# PASSWORD
# ==========================================

$passwordSetByScript = $false
if (-not $env:PGPASSWORD) {
    $secure = Read-Host "Enter PostgreSQL password (user: $Username)" -AsSecureString
    $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try {
        $env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)
        $passwordSetByScript = $true
    } finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr)
    }
}

# ==========================================
# COLLECT ENVIRONMENT AND WRITE REPORT
# ==========================================

$environmentPath = $null

try {
    $sections = [System.Collections.Generic.List[string]]::new()

    $captureTime = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $sections.Add("# Benchmark Environment - $captureTime")
    $sections.Add("")
    $sections.Add("Captured by ``capture-environment.ps1`` (databases: $($Databases -join ', ')).")

    $toolingCommit = ""
    try {
        $gitResult = Invoke-ConsoleCommand "git rev-parse --short HEAD"
        if (-not $gitResult.Failed) {
            $toolingCommit = $gitResult.Output.Trim()
        }
    } catch {
        $toolingCommit = ""
    }
    if ($toolingCommit) {
        $sections.Add("")
        $sections.Add("Repository HEAD at capture time: ``$toolingCommit`` (results produced after this capture should cite the commit they ran from).")
    }

    # --- Operating system and hardware ---------------------------------

    $sections.Add("")
    $sections.Add("## Operating system and hardware")

    $os = Get-CimInstance Win32_OperatingSystem
    $sections.Add("- OS: $($os.Caption) (version $($os.Version))")

    $processors = Get-CimInstance Win32_Processor
    $processorIndex = 1
    foreach ($processor in $processors) {
        $sections.Add("- CPU ${processorIndex}: $($processor.Name.Trim()), $($processor.NumberOfCores) cores / $($processor.NumberOfLogicalProcessors) logical processors, max clock $($processor.MaxClockSpeed) MHz")
        $processorIndex++
    }

    $computerSystem = Get-CimInstance Win32_ComputerSystem
    $totalRamGb = [math]::Round($computerSystem.TotalPhysicalMemory / 1GB, 2)
    $sections.Add("- RAM: $totalRamGb GB total (visible: $([math]::Round($os.TotalVisibleMemorySize / 1MB, 2)) GB)")
    $sections.Add("- Machine: $($computerSystem.Manufacturer) $($computerSystem.Model)")

    # --- Java and Maven -------------------------------------------------

    $sections.Add("")
    $sections.Add("## Java / Maven")

    $javaResult = Invoke-ConsoleCommand "java -version"
    $sections.Add("")
    $sections.Add("### java -version")
    $sections.Add("")
    $sections.Add('``` text')
    $sections.Add($javaResult.Output)
    $sections.Add('```')

    $mavenResult = Invoke-ConsoleCommand ".\mvnw.cmd -version"
    $sections.Add("")
    $sections.Add("### mvnw.cmd -version")
    $sections.Add("")
    $sections.Add('``` text')
    $sections.Add($mavenResult.Output)
    $sections.Add('```')

    if ($mavenResult.Failed) {
        $sections.Add("")
        $sections.Add("**Note:** ``mvnw.cmd -version`` reported a non-zero exit code; the output above may be incomplete.")
    }

    # --- PostgreSQL -----------------------------------------------------

    $sections.Add("")
    $sections.Add("## PostgreSQL")

    $serverVersion = (Invoke-PsqlQuery -Database $Databases[0] -Query "SELECT version();") -join ' '
    $sections.Add("- Server: $serverVersion")
    $sections.Add("- psql client: $psql")
    $sections.Add("- pg_dump client: $pgDump")

    $sections.Add("")
    $sections.Add("### pg_settings (selected)")
    $sections.Add("")
    $sections.Add("| name | setting | unit |")
    $sections.Add("|---|---|---|")

    $settingsQuery = @"
SELECT name, setting, COALESCE(unit, '')
FROM pg_settings
WHERE name IN (
    'max_prepared_transactions',
    'max_connections',
    'fsync',
    'synchronous_commit',
    'shared_buffers',
    'work_mem',
    'wal_sync_method'
)
ORDER BY name;
"@

    $settingsRows = Invoke-PsqlQuery -Database $Databases[0] -Query $settingsQuery

    foreach ($row in $settingsRows) {
        $fields = ([string]$row) -split '\|'
        if ($fields.Count -ge 3) {
            $sections.Add("| $($fields[0]) | $($fields[1]) | $($fields[2]) |")
        }
    }

    # --- Schema dumps ---------------------------------------------------

    $schemaDirectory = Join-Path $PSScriptRoot "db"
    [void][System.IO.Directory]::CreateDirectory($schemaDirectory)

    $sections.Add("")
    $sections.Add("## Test database schemas")
    $sections.Add("")
    $sections.Add("Schema-only dumps generated by ``pg_dump --schema-only``:")

    foreach ($database in $Databases) {
        $schemaPath = Join-Path $schemaDirectory "schema-$database.sql"

        $dumpArguments = @(
            '-h', $HostName, '-p', "$Port", '-U', $Username,
            '--schema-only', '-f', $schemaPath, $database
        )

        $dumpResult = Invoke-NativeCapture -Executable $pgDump -Arguments $dumpArguments
        if ($dumpResult.ExitCode -ne 0) {
            throw "pg_dump failed for $database`: $($dumpResult.Output -join ' ')"
        }

        $relativePath = "db\schema-$database.sql"
        $sections.Add("- ``$relativePath``")
        Write-Host "Schema dumped: $relativePath"
    }

    # --- Write the environment report -----------------------------------

    $benchmarksDirectory = Join-Path $PSScriptRoot "benchmarks\environment"
    [void][System.IO.Directory]::CreateDirectory($benchmarksDirectory)

    $dateStamp = Get-Date -Format "yyyyMMdd"
    $environmentPath = Join-Path $benchmarksDirectory "environment-postgresql-$dateStamp.md"

    $utf8 = [System.Text.UTF8Encoding]::new($true)
    $writer = $null
    try {
        $writer = [System.IO.StreamWriter]::new($environmentPath, $false, $utf8)
        foreach ($line in $sections) {
            $writer.WriteLine($line)
        }
    } finally {
        if ($writer) { $writer.Dispose() }
    }

    Write-Host ""
    Write-Host "Environment report saved to: $environmentPath"
} finally {
    if ($passwordSetByScript) { Remove-Item Env:\PGPASSWORD -ErrorAction SilentlyContinue }
}

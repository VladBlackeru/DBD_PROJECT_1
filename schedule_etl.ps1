param (
    [ValidatePattern('^(?:[01]\d|2[0-3]):[0-5]\d$')]
    [string]$Time = "02:00"
)

$ErrorActionPreference = "Stop"

$runTime = [DateTime]::ParseExact(
    $Time,
    "HH:mm",
    [Globalization.CultureInfo]::InvariantCulture
)

$projectRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$etlScript = Join-Path $projectRoot "python\run_etl_manual.py"

if (-not (Test-Path -LiteralPath $etlScript -PathType Leaf)) {
    throw "ETL script not found: $etlScript"
}

$pythonExecutable = $null
$pythonCommand = Get-Command "python.exe" -ErrorAction SilentlyContinue
if ($pythonCommand) {
    $pythonOutput = & $pythonCommand.Source -c "import psycopg2, sys; print(sys.executable)" 2>$null
    if ($LASTEXITCODE -eq 0) {
        $pythonExecutable = [string]($pythonOutput | Select-Object -Last 1)
    }
}

if (-not $pythonExecutable) {
    $pythonLauncher = Get-Command "py.exe" -ErrorAction SilentlyContinue
    if ($pythonLauncher) {
        $pythonOutput = & $pythonLauncher.Source -3 -c "import psycopg2, sys; print(sys.executable)" 2>$null
        if ($LASTEXITCODE -eq 0) {
            $pythonExecutable = [string]($pythonOutput | Select-Object -Last 1)
        }
    }
}

if (-not $pythonExecutable) {
    throw "Could not find a Python interpreter with psycopg2 installed. Install the project dependencies for your Python interpreter, then rerun this script."
}

$taskName = "PLDB_Daily_ETL"
$action = New-ScheduledTaskAction `
    -Execute $pythonExecutable `
    -Argument ('"{0}"' -f $etlScript) `
    -WorkingDirectory $projectRoot
$trigger = New-ScheduledTaskTrigger -Daily -At $runTime
$principal = New-ScheduledTaskPrincipal `
    -UserId "$env:USERDOMAIN\$env:USERNAME" `
    -LogonType Interactive `
    -RunLevel Limited
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable

Register-ScheduledTask `
    -TaskName $taskName `
    -Action $action `
    -Trigger $trigger `
    -Principal $principal `
    -Settings $settings `
    -Description "Loads and transforms the PLDB CSV every day at $Time." `
    -Force | Out-Null

Write-Host "Created task '$taskName' to run daily at $Time."
Write-Host "The task runs as $env:USERDOMAIN\$env:USERNAME and requires that user to be signed in."

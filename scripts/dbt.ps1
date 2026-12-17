<#
.SYNOPSIS
  Lance dbt avec les variables de .env, le venv du projet et le dossier dbt/.
.EXAMPLE
  .\scripts\dbt.ps1 debug
  .\scripts\dbt.ps1 run --select staging
#>
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$dbtExe = Join-Path $env:USERPROFILE '.venvs\greencoop-dbt\Scripts\dbt.exe'
if (-not (Test-Path $dbtExe)) {
    throw "dbt introuvable ($dbtExe). Voir README.md, section dbt."
}

# Charge .env dans l'environnement du processus (pas de façon permanente)
Get-Content -LiteralPath (Join-Path $root '.env') -Encoding UTF8 |
    Where-Object { $_ -match '^\s*[A-Za-z_][A-Za-z0-9_]*\s*=' } |
    ForEach-Object {
        $key, $value = $_ -split '=', 2
        Set-Item -Path "Env:$($key.Trim())" -Value $value.Trim()
    }

$env:DBT_PROFILES_DIR = Join-Path $root 'dbt'
Push-Location -LiteralPath (Join-Path $root 'dbt')
try {
    & $dbtExe @args
    $code = $LASTEXITCODE
}
finally {
    Pop-Location
}
exit $code

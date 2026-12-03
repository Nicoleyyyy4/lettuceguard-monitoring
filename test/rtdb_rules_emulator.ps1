# Compatibility entry point; supersedes the old seven-case fixed-time test.
$ErrorActionPreference = 'Stop'
& (Join-Path $PSScriptRoot 'run_secure_migration_tests.ps1')

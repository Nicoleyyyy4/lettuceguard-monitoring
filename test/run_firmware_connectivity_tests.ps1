[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$projectRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
& node --test (Join-Path $PSScriptRoot 'firmware_protection_test.mjs') (Join-Path $PSScriptRoot 'firmware_connectivity_test.mjs')
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
if (!(Test-Path -LiteralPath $vswhere)) { throw 'Native policy tests require Visual Studio C++ Build Tools (vswhere unavailable).' }
$installation = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (!$installation) { throw 'Native policy tests require the Visual Studio x64 C++ tools.' }
$devCommand = Join-Path $installation 'Common7\Tools\VsDevCmd.bat'
$testDir = Join-Path $projectRoot ('.buildlog\connectivity-policy-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $testDir
$source = Join-Path $PSScriptRoot 'firmware_connectivity_policy_test.cpp'
$binary = Join-Path $testDir 'connectivity-policy.exe'
$object = Join-Path $testDir 'connectivity-policy.obj'
$batchPath = Join-Path $testDir 'run.cmd'
# This environment belongs only to the child cmd process. No persistent toolchain
# or security settings are changed. The batch contains paths, never credentials.
$batch = @"
@echo off
call "$devCommand" -no_logo -arch=x64
if errorlevel 1 exit /b 1
cl.exe /nologo /std:c++17 /EHsc /W4 "$source" /Fe:"$binary" /Fo:"$object"
if errorlevel 1 exit /b 1
"$binary"
exit /b %errorlevel%
"@
[IO.File]::WriteAllText($batchPath, $batch, (New-Object Text.UTF8Encoding($false)))
& $env:COMSPEC /d /c $batchPath
exit $LASTEXITCODE

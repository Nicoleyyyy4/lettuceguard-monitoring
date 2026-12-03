[CmdletBinding()]
param(
    [string]$ArduinoCLI = 'C:\Program Files\Arduino IDE\resources\app\lib\backend\resources\arduino-cli.exe',
    [string]$ArduinoConfigFile,
    [string]$TemporaryRoot = $env:LOCALAPPDATA,
    [ValidateRange(1, 8)][int]$Jobs = 2
)

# Compile only. Intentionally no port, upload, deployment, or credential arguments.
$ErrorActionPreference = 'Stop'
$oldTemp = $env:TEMP
$oldTmp = $env:TMP
$resultCode = 1
$compileExitCode = $null
$buildRoot = $null
$secretValues = @()
$utf8 = New-Object System.Text.UTF8Encoding($false, $true)

function Protect-DiagnosticText([string]$Text) {
    # Include the C++ spelling and decoded value; never emit macro contents.
    foreach ($value in $script:secretValues) {
        if ($value.Length -gt 0) { $Text = $Text.Replace($value, '[REDACTED]') }
    }
    return $Text
}

function Get-SourceSnapshot {
    @(Get-ChildItem -LiteralPath $script:sketchPath -Recurse -File |
        Where-Object { $_.Extension -in @('.ino', '.pde', '.h', '.hpp', '.c', '.cpp', '.S') } |
        Sort-Object FullName | ForEach-Object {
            [ordered]@{
                Path = $_.FullName
                SHA256 = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash
                ModifiedUtc = $_.LastWriteTimeUtc.ToString('o')
            }
        })
}

try {
    $projectRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
    $sketchPath = Join-Path $projectRoot 'firmware\lettuce_guard_esp32'
    $mainPath = Join-Path $sketchPath 'lettuce_guard_esp32.ino'
    if (!(Test-Path -LiteralPath $ArduinoCLI -PathType Leaf)) {
        throw 'Arduino CLI is unavailable. Specify -ArduinoCLI with its absolute executable path.'
    }
    $ArduinoCLI = (Resolve-Path -LiteralPath $ArduinoCLI).Path
    $requiredFiles = @('lettuce_guard_esp32.ino', 'device_config.h', 'secrets.example.h',
        'secrets.local.h', 'secure_telemetry.cpp', 'secure_telemetry.h',
        'connectivity_policy.h', 'network_connectivity.cpp', 'network_connectivity.h')
    foreach ($name in $requiredFiles) {
        if (!(Test-Path -LiteralPath (Join-Path $sketchPath $name) -PathType Leaf)) {
            throw "Required firmware file is missing: $name"
        }
    }
    $sketches = @(Get-ChildItem -LiteralPath $sketchPath -Recurse -File |
        Where-Object { $_.Extension -in @('.ino', '.pde') })
    if ($sketches.Count -ne 1 -or $sketches[0].FullName -ne $mainPath) {
        throw 'Unexpected extra sketch files. Review duplicate .ino/.pde files before compiling.'
    }

    $localPath = Join-Path $sketchPath 'secrets.local.h'
    $local = $utf8.GetString([IO.File]::ReadAllBytes($localPath))
    $requiredMacros = @('LG_WIFI_SSID', 'LG_WIFI_PASSWORD', 'LG_FIREBASE_API_KEY',
        'LG_DEVICE_EMAIL', 'LG_DEVICE_PASSWORD', 'LG_DEVICE_EXPECTED_UID')
    # One nonempty ordinary C++ string literal per macro, with valid escapes.
    $literalPattern = '^"((?:[^"\\\r\n]|\\(?:[''"?\\abfnrtv]|[0-7]{1,3}|x[0-9a-fA-F]+|u[0-9a-fA-F]{4}|U[0-9a-fA-F]{8}))*)"\s*(?://[^\r\n]*)?$'
    foreach ($macro in $requiredMacros) {
        $definitions = [regex]::Matches($local, '(?m)^\s*#\s*define\s+' + $macro + '\b([^\r\n]*)')
        if ($definitions.Count -ne 1) { throw "Expected exactly one local definition of $macro." }
        $literal = [regex]::Match($definitions[0].Groups[1].Value.Trim(), $literalPattern)
        if (!$literal.Success -or !$literal.Groups[1].Value.Length) {
            throw "$macro must be a nonempty, properly escaped double-quoted C++ string. Value withheld."
        }
        $secretValues += $literal.Groups[1].Value
        # JSON decodes the common shared escapes. Other C++ escapes remain redacted
        # by spelling; full macro/source diagnostic lines are also suppressed below.
        try { $secretValues += (ConvertFrom-Json ('"' + $literal.Groups[1].Value + '"')) } catch { }
    }
    $secretValues = @($secretValues | Select-Object -Unique | Sort-Object Length -Descending)

    $relativeSecrets = 'firmware/lettuce_guard_esp32/secrets.local.h'
    $null = & git -C $projectRoot check-ignore -q -- $relativeSecrets
    if ($LASTEXITCODE -ne 0) { throw 'secrets.local.h must be ignored by Git.' }
    $tracked = @(& git -C $projectRoot ls-files -- $relativeSecrets)
    if ($LASTEXITCODE -ne 0 -or $tracked.Count) { throw 'secrets.local.h must not be tracked by Git.' }

    $sourceFiles = @(Get-ChildItem -LiteralPath $sketchPath -Recurse -File |
        Where-Object { $_.Extension -in @('.ino', '.pde', '.h', '.hpp', '.c', '.cpp') })
    $source = $utf8.GetString([IO.File]::ReadAllBytes($mainPath)).TrimStart([char]0xFEFF)
    foreach ($variable in @('SSID', 'PASSWORD')) {
        $declaration = '(?m)^\s*const\s+char\s*\*\s*WIFI_' + $variable + '\s*=\s*LG_WIFI_' + $variable + '\s*;\s*$'
        if ([regex]::Matches($source, $declaration).Count -ne 1) {
            throw "Invalid WIFI_$variable declaration. Use const char* WIFI_$variable = LG_WIFI_$variable; (value withheld)."
        }
        $count = 0
        foreach ($file in $sourceFiles) {
            $text = $utf8.GetString([IO.File]::ReadAllBytes($file.FullName))
            if ($text.Contains([char]0)) { throw "NUL character in $($file.Name)." }
            $count += [regex]::Matches($text, '\b(?:const\s+)?char\s*\*\s*(?:const\s+)?WIFI_' + $variable + '\s*=').Count
            if ($text -match ('(?m)^\s*#\s*(?:define|undef)\s+WIFI_' + $variable + '\b')) {
                throw "Conflicting WIFI_$variable macro in $($file.Name)."
            }
            if ($file.Name -notin @('secrets.local.h', 'secrets.example.h')) {
                foreach ($macro in $requiredMacros) {
                    if ($text -match ('(?m)^\s*#\s*(?:define|undef)\s+' + $macro + '\b')) {
                        throw "Conflicting $macro macro in $($file.Name)."
                    }
                }
            }
        }
        if ($count -ne 1) { throw "Conflicting WIFI_$variable definitions detected." }
    }
    Write-Host 'Secrets: six valid string macros; local file ignored and untracked (values withheld).'

    # IDE and standalone CLI otherwise use different sketchbook/library directories.
    $cliArgs = @('--no-color')
    if (!$ArduinoConfigFile) {
        $ideConfig = Join-Path $env:USERPROFILE '.arduinoIDE\arduino-cli.yaml'
        if (Test-Path -LiteralPath $ideConfig -PathType Leaf) { $ArduinoConfigFile = $ideConfig }
    }
    if ($ArduinoConfigFile) {
        $ArduinoConfigFile = (Resolve-Path -LiteralPath $ArduinoConfigFile).Path
        $cliArgs += @('--config-file', $ArduinoConfigFile)
        Write-Host "Arduino configuration: $ArduinoConfigFile"
    }
    $coreJson = & $ArduinoCLI @cliArgs core list --json
    if ($LASTEXITCODE -ne 0) { throw 'Cannot inspect Arduino cores.' }
    $cores = ($coreJson -join "`n") | ConvertFrom-Json
    $esp32 = @($cores.platforms | Where-Object { $_.id -eq 'esp32:esp32' })
    if ($esp32.Count -ne 1 -or $esp32[0].installed_version -ne '3.3.12') {
        throw 'This build requires the installed esp32:esp32 core version 3.3.12.'
    }
    $libraryJson = & $ArduinoCLI @cliArgs lib list --json
    if ($LASTEXITCODE -ne 0) { throw 'Cannot inspect Arduino libraries.' }
    $libraries = (($libraryJson -join "`n") | ConvertFrom-Json).installed_libraries
    foreach ($name in @('DHT sensor library', 'Adafruit Unified Sensor', 'OneWire', 'DallasTemperature', 'ArduinoJson')) {
        $library = @($libraries | Where-Object { $_.library.name -eq $name })
        if (!$library.Count) { throw "Required Arduino library is unavailable: $name. Check -ArduinoConfigFile." }
        Write-Host "Library: $name $($library[0].library.version)"
    }

    if (!$TemporaryRoot -or ![IO.Path]::IsPathRooted($TemporaryRoot)) {
        throw 'TemporaryRoot must be an absolute user-writable directory.'
    }
    $buildRoot = Join-Path $TemporaryRoot ('LettuceGuardBuild_' + [guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Path $buildRoot
    $env:TEMP = $buildRoot
    $env:TMP = $buildRoot
    $probe = Join-Path $buildRoot 'write-test.tmp'
    $probeText = [guid]::NewGuid().ToString('N')
    [IO.File]::WriteAllText($probe, $probeText, $utf8)
    if ([IO.File]::ReadAllText($probe) -cne $probeText) { throw 'Temporary directory write/read test failed.' }
    Remove-Item -LiteralPath $probe
    Write-Host "Temporary directory permissions: PASSED ($buildRoot)"

    $buildPath = Join-Path $buildRoot 'firmware_build'
    $logPath = Join-Path $buildRoot 'build.log'
    $fqbn = 'esp32:esp32:esp32:UploadSpeed=115200'
    $before = @(Get-SourceSnapshot)
    $beforeJson = ConvertTo-Json -InputObject $before -Depth 5
    [IO.File]::WriteAllText((Join-Path $buildRoot 'source-before.json'), $beforeJson, $utf8)
    $mainBefore = $before | Where-Object { $_.Path -eq $mainPath }
    Write-Host "Sketch: $mainPath"
    Write-Host "Source SHA-256 before: $($mainBefore.SHA256)"
    Write-Host "Source modified UTC before: $($mainBefore.ModifiedUtc)"
    Write-Host "Clean build: $buildPath"
    $startedUtc = [DateTime]::UtcNow
    $logLines = New-Object 'System.Collections.Generic.List[string]'
    # Windows PowerShell treats native stderr as error records. Capture it with
    # Continue, then use the real native exit code, not the stream's category.
    $ErrorActionPreference = 'Continue'
    & $ArduinoCLI @cliArgs compile --clean --jobs $Jobs --fqbn $fqbn --build-path $buildPath $sketchPath 2>&1 |
        ForEach-Object {
            $line = $_.ToString()
            if ($line -match '#\s*define\s+LG_|\b(?:LG_WIFI_|LG_DEVICE_|LG_FIREBASE_API_KEY)|\bWIFI_(?:SSID|PASSWORD)\s*=') {
                $line = '[Configuration diagnostic source line withheld]'
            }
            $line = Protect-DiagnosticText $line
            $logLines.Add($line)
            Write-Host $line
        }
    $compileExitCode = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    [IO.File]::WriteAllLines($logPath, $logLines, $utf8)
    Write-Host "Compilation exit code: $compileExitCode"
    $after = @(Get-SourceSnapshot)
    $afterJson = ConvertTo-Json -InputObject $after -Depth 5
    [IO.File]::WriteAllText((Join-Path $buildRoot 'source-after.json'), $afterJson, $utf8)
    $mainAfter = $after | Where-Object { $_.Path -eq $mainPath }
    Write-Host "Source SHA-256 after: $($mainAfter.SHA256)"
    Write-Host "Source modified UTC after: $($mainAfter.ModifiedUtc)"
    if ($beforeJson -cne $afterJson) { throw 'Firmware changed during compilation; reject artifacts and rebuild after saving editors.' }
    if ($compileExitCode -ne 0) {
        $resultCode = $compileExitCode
        throw "Compilation failed. Redacted diagnostics: $logPath"
    }

    $generatedPath = Join-Path $buildPath 'sketch\lettuce_guard_esp32.ino.cpp'
    if (!(Test-Path -LiteralPath $generatedPath -PathType Leaf)) { throw 'Generated C++ is missing.' }
    $generated = [IO.File]::ReadAllText($generatedPath)
    if (!$generated.Replace('\\', '\').Contains($mainPath)) { throw 'Generated C++ references an unexpected sketch path.' }
    foreach ($variable in @('SSID', 'PASSWORD')) {
        if (!$generated.Contains("const char* WIFI_$variable = LG_WIFI_$variable;")) {
            throw "Generated C++ does not reflect the saved WIFI_$variable declaration."
        }
    }
    # Arduino adds #line directives and automatic prototypes; compare executable
    # setup/loop/sensor/pump bodies after removing only the #line directives.
    $normalized = [regex]::Replace($generated.Replace("`r`n", "`n"), '(?m)^#line[^\n]*\n', '')
    $original = $source.Replace("`r`n", "`n")
    $marker = 'void setup() {'
    if ($normalized.IndexOf($marker) -lt 0 -or
        $normalized.Substring($normalized.IndexOf($marker)).TrimEnd() -cne
        $original.Substring($original.IndexOf($marker)).TrimEnd()) {
        throw 'Generated C++ sensor/pump/setup bodies differ from the saved source.'
    }
    foreach ($file in $before | Where-Object { $_.Path -ne $mainPath }) {
        $relative = $file.Path.Substring($sketchPath.Length + 1)
        $copiedPath = Join-Path (Join-Path $buildPath 'sketch') $relative
        if (!(Test-Path -LiteralPath $copiedPath)) {
            throw 'A generated build source/header is missing.'
        }
        # CLI 1.5.1 prefixes copied headers and C++ files with an original-path
        # #line directive. Compare contents after removing that one prefix.
        $copiedText = [IO.File]::ReadAllText($copiedPath)
        $copiedText = [regex]::Replace($copiedText, '\A#line 1 "[^\r\n]*"\r?\n', '')
        $originalText = [IO.File]::ReadAllText($file.Path)
        if ($copiedText.Replace("`r`n", "`n") -cne $originalText.Replace("`r`n", "`n")) {
            throw 'A generated build source/header does not match the original.'
        }
    }
    Write-Host 'Generated C++ path, Wi-Fi macros, executable bodies, and copied headers: PASSED.'
    $binaryPath = Join-Path $buildPath 'lettuce_guard_esp32.ino.bin'
    if (!(Test-Path -LiteralPath $binaryPath -PathType Leaf)) { throw 'Firmware binary was not generated.' }
    $binary = Get-Item -LiteralPath $binaryPath
    if (!$binary.Length -or $binary.LastWriteTimeUtc -lt $startedUtc) { throw 'Firmware binary is empty or predates this build.' }
    $usage = @($logLines | Where-Object { $_ -match '^Sketch uses |^Global variables use ' })
    if ($usage.Count -ne 2) { throw 'Compilation did not report both flash and RAM usage.' }
    $manifest = [ordered]@{
        CompileExitCode = $compileExitCode
        FQBN = $fqbn
        ArduinoConfigFile = $ArduinoConfigFile
        SketchPath = $sketchPath
        StartedUtc = $startedUtc.ToString('o')
        CompletedUtc = [DateTime]::UtcNow.ToString('o')
        BuildPath = $buildPath
        BinaryPath = $binaryPath
        BinaryBytes = $binary.Length
        BinarySHA256 = (Get-FileHash -LiteralPath $binaryPath).Hash
        GeneratedCppSHA256 = (Get-FileHash -LiteralPath $generatedPath).Hash
        SourceUnchanged = $true
        GeneratedSourceVerified = $true
        MemoryUsage = $usage
    }
    [IO.File]::WriteAllText((Join-Path $buildRoot 'build-result.json'), ($manifest | ConvertTo-Json -Depth 5), $utf8)
    Write-Host "Firmware binary: $binaryPath"
    Write-Host "Binary SHA-256: $($manifest.BinarySHA256)"
    Write-Host "Build evidence: $(Join-Path $buildRoot 'build-result.json')"
    Write-Host 'Build verification: PASSED. Provisioned build artifacts are private. No upload performed.'
    $resultCode = 0
}
catch {
    Write-Host ('Build verification: FAILED - ' + (Protect-DiagnosticText $_.Exception.Message))
    if ($null -ne $buildRoot) { Write-Host "Build diagnostics directory: $buildRoot" }
}
finally {
    # Process scoped only: do not change persistent Windows environment settings.
    $env:TEMP = $oldTemp
    $env:TMP = $oldTmp
}
exit $resultCode

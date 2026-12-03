$ErrorActionPreference = 'Stop'
# Run only through Firebase emulators:exec using firebase.emulator.json and a
# demo project. Test programs use literal loopback URLs and a demo namespace.
& node test/secure_rtdb_rules.mjs
if ($LASTEXITCODE -ne 0) { throw 'Security rules migration tests failed' }
$env:LG_RUN_EMULATOR_TESTS = 'true'
try {
    & flutter test --no-pub test/secure_rtdb_migration_test.dart
    if ($LASTEXITCODE -ne 0) { throw 'Actual Flutter PATCH emulator test failed' }
} finally {
    Remove-Item Env:LG_RUN_EMULATOR_TESTS -ErrorAction SilentlyContinue
}

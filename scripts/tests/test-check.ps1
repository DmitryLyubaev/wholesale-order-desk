# Self-test for check.ps1, using the fake CLI. Throws on the first failed assertion.
$ErrorActionPreference = 'Stop'
$check = Join-Path $PSScriptRoot '../check.ps1'
$fake = Join-Path $PSScriptRoot 'fake-cli.ps1'
$resultFile = Join-Path ([IO.Path]::GetTempPath()) ("check-selftest-{0}.json" -f [guid]::NewGuid())

function Assert-True($condition, $message) { if (-not $condition) { throw "ASSERT FAILED: $message" } }

try {
    # 1. Clean run passes.
    $env:FAKE_MUTATE = $null
    $out = (& pwsh -NoProfile -File $check -Target delphi -CliPath $fake 2>&1 | Out-String)
    Assert-True ($LASTEXITCODE -eq 0) "clean run should exit 0, got $LASTEXITCODE`n$out"
    Assert-True ($out.Contains('delphi: 21/21 passed')) "clean run should report 'delphi: 21/21 passed'`n$out"

    # 2-4. Mutated CC-04 fails with the exact line and result file.
    $env:FAKE_MUTATE = 'CC-04'
    $out = (& pwsh -NoProfile -File $check -Target delphi -CliPath $fake -ResultJson $resultFile 2>&1 | Out-String)
    $code = $LASTEXITCODE
    Assert-True ($code -eq 1) "mutated run should exit 1, got $code`n$out"
    $expectedLine = 'FAIL delphi CC-04 decision: expected "hold", actual "approve"'
    Assert-True ($out.Contains($expectedLine)) "output should contain: $expectedLine`n$out"
    $result = Get-Content -LiteralPath $resultFile -Raw | ConvertFrom-Json
    $failures = @($result.failures)
    Assert-True ($failures.Count -eq 1) "result file should hold exactly one failure, got $($failures.Count)"
    Assert-True ($failures[0].target -eq 'delphi' -and $failures[0].case -eq 'CC-04' -and $failures[0].field -eq 'decision') `
        "failure should be delphi/CC-04/decision, got $($failures[0] | ConvertTo-Json -Compress)"
    # 5. An extra field in a 200 body fails that case.
    $env:FAKE_MUTATE = $null
    $env:FAKE_EXTRA = 'CC-02'
    $out = (& pwsh -NoProfile -File $check -Target delphi -CliPath $fake 2>&1 | Out-String)
    Assert-True ($LASTEXITCODE -eq 1) "extra-field run should exit 1, got $LASTEXITCODE`n$out"
    Assert-True ($out.Contains('FAIL delphi CC-02 surprise: unexpected field')) "output should flag the unexpected field`n$out"
    Assert-True ($out.Contains('delphi: 20/21 passed')) "extra-field run should report 20/21`n$out"

    # 6. A wrong-cased field name is a missing field plus an unexpected field.
    $env:FAKE_EXTRA = $null
    $env:FAKE_CASE = 'CC-01'
    $out = (& pwsh -NoProfile -File $check -Target delphi -CliPath $fake 2>&1 | Out-String)
    Assert-True ($LASTEXITCODE -eq 1) "wrong-case run should exit 1, got $LASTEXITCODE`
$out"
    Assert-True ($out.Contains('FAIL delphi CC-01 customerId: expected "C001", actual null')) "expected field customerId should be reported missing`
$out"
    Assert-True ($out.Contains('FAIL delphi CC-01 CustomerId: unexpected field')) "CustomerId should be reported unexpected`
$out"
}
finally {
    $env:FAKE_CASE = $null
    $env:FAKE_MUTATE = $null
    $env:FAKE_EXTRA = $null
    Remove-Item -LiteralPath $resultFile -ErrorAction SilentlyContinue
}
Write-Host 'check.ps1 self-test passed'

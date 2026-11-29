#requires -Version 7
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
    Assert-True ($out.Contains('delphi: 38/38 passed')) "clean run should report 'delphi: 38/38 passed'`n$out"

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
    Assert-True ($out.Contains('delphi: 37/38 passed')) "extra-field run should report 37/38`n$out"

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

    # 7. Case-only differences are failures: values are compared exactly.
    $env:FAKE_CASE = $null
    $flips = @(
        @{ Flip = 'CC-04:decision'; Line = 'FAIL delphi CC-04 decision: expected "hold", actual "Hold"' },
        @{ Flip = 'CC-01:reasonText'; Line = 'FAIL delphi CC-01 reasonText:' },
        @{ Flip = 'CC-14:code'; Line = 'FAIL delphi CC-14 error.code: expected "INVALID_ORDER_TOTAL", actual "invalid_order_total"' }
    )
    foreach ($f in $flips) {
        $env:FAKE_CASEFLIP = $f.Flip
        $out = (& pwsh -NoProfile -File $check -Target delphi -CliPath $fake 2>&1 | Out-String)
        Assert-True ($LASTEXITCODE -eq 1) "case-only mutation $($f.Flip) should exit 1, got $LASTEXITCODE`n$out"
        Assert-True ($out.Contains($f.Line)) "case-only mutation $($f.Flip) should report: $($f.Line)`n$out"
        Assert-True ($out.Contains('delphi: 37/38 passed')) "case-only mutation $($f.Flip) should report 37/38`n$out"
    }

    # 8. Arrays and nulls compare as JSON values, element by element.
    $env:FAKE_CASEFLIP = $null
    $jsonMutations = @(
        @{ Name = 'FAKE_REASONS'; Case = 'CC-25'; Line = 'FAIL delphi CC-25 holdReasons: expected ["OVERDUE_INVOICE","EXCEEDS_AVAILABLE_CREDIT"], actual ["OVERDUE_INVOICE"]' },
        @{ Name = 'FAKE_NULL'; Case = 'CC-24'; Line = 'FAIL delphi CC-24 oldestOverdueInvoiceId: expected "INV-1001", actual null' }
    )
    foreach ($m in $jsonMutations) {
        Set-Item -Path "env:$($m.Name)" -Value $m.Case
        $out = (& pwsh -NoProfile -File $check -Target delphi -CliPath $fake 2>&1 | Out-String)
        Assert-True ($LASTEXITCODE -eq 1) "$($m.Name) mutation should exit 1, got $LASTEXITCODE`n$out"
        $failLines = @($out -split "`r?`n" | Where-Object { $_ -like 'FAIL *' })
        Assert-True ($failLines.Count -eq 1 -and $failLines[0] -ceq $m.Line) "$($m.Name) mutation should produce exactly: $($m.Line)`n$out"
        Assert-True ($out.Contains('delphi: 37/38 passed')) "$($m.Name) mutation should report 37/38`n$out"
        Remove-Item -Path "env:$($m.Name)"
    }
}
finally {
    $env:FAKE_REASONS = $null
    $env:FAKE_NULL = $null
    $env:FAKE_CASEFLIP = $null
    $env:FAKE_CASE = $null
    $env:FAKE_MUTATE = $null
    $env:FAKE_EXTRA = $null
    Remove-Item -LiteralPath $resultFile -ErrorAction SilentlyContinue
}
Write-Host 'check.ps1 self-test passed'

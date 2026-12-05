#requires -Version 7
# Self-test for check.ps1, using the fake CLI. Throws on the first failed assertion.
# One full run covers the real cases file; every mutation pass runs against a small subset file.
$ErrorActionPreference = 'Stop'
$check = Join-Path $PSScriptRoot '../check.ps1'
$fake = Join-Path $PSScriptRoot 'fake-cli.ps1'
$casesFile = Join-Path $PSScriptRoot '../../spec/credit-check-cases.json'
$tempDir = Join-Path ([IO.Path]::GetTempPath()) ("check-selftest-{0}" -f [guid]::NewGuid())
New-Item -ItemType Directory -Path $tempDir | Out-Null
$scenariosFile = Join-Path $PSScriptRoot '../../spec/order-scenarios.json'
$resultFile = Join-Path $tempDir 'result.json'

function Assert-True($condition, $message) { if (-not $condition) { throw "ASSERT FAILED: $message" } }

function Test-IsInteger($v) { return ($v -is [int] -or $v -is [long]) }

# Runs check.ps1 and the fake CLI against a subset of the cases file holding only $ids.
# Returns @{ Out; Code }.
function Invoke-Subset([string[]]$ids, [string[]]$extra = @()) {
    $all = (Get-Content -LiteralPath $casesFile -Raw -Encoding UTF8 | ConvertFrom-Json).cases
    $subset = @($all | Where-Object { $ids -contains $_.id })
    Assert-True ($subset.Count -eq $ids.Count) "subset should hold $($ids.Count) cases, found $($subset.Count)"
    $path = Join-Path $tempDir 'subset.json'
    $json = ConvertTo-Json -InputObject ([ordered]@{ cases = $subset }) -Depth 10
    [IO.File]::WriteAllText($path, $json, (New-Object Text.UTF8Encoding($false)))
    $env:FAKE_CASES_PATH = $path
    $out = (& pwsh -NoProfile -File $check -Target delphi -CliPath $fake -CasesPath $path -ScenariosPath '' @extra 2>&1 | Out-String)
    return @{ Out = $out; Code = $LASTEXITCODE }
}

# Runs check.ps1 and the fake CLI against the one-case subset CC-01 and a scenarios file holding only $scenarioId.
# Returns @{ Out; Code }.
function Invoke-ScenarioSubset([string]$scenarioId, [string[]]$extra = @()) {
    $all = (Get-Content -LiteralPath $scenariosFile -Raw -Encoding UTF8 | ConvertFrom-Json).scenarios
    $subset = @($all | Where-Object { $_.id -eq $scenarioId })
    Assert-True ($subset.Count -eq 1) "scenario subset should hold $scenarioId"
    $path = Join-Path $tempDir 'scenario-subset.json'
    $json = ConvertTo-Json -InputObject ([ordered]@{ scenarios = $subset }) -Depth 20
    [IO.File]::WriteAllText($path, $json, (New-Object Text.UTF8Encoding($false)))
    $cases = (Get-Content -LiteralPath $casesFile -Raw -Encoding UTF8 | ConvertFrom-Json).cases
    $casePath = Join-Path $tempDir 'subset.json'
    [IO.File]::WriteAllText($casePath, (ConvertTo-Json -InputObject ([ordered]@{ cases = @($cases | Where-Object { $_.id -eq 'CC-01' }) }) -Depth 10), (New-Object Text.UTF8Encoding($false)))
    $env:FAKE_CASES_PATH = $casePath
    $env:FAKE_SCENARIOS_PATH = $path
    $out = (& pwsh -NoProfile -File $check -Target delphi -CliPath $fake -CasesPath $casePath -ScenariosPath $path @extra 2>&1 | Out-String)
    return @{ Out = $out; Code = $LASTEXITCODE }
}

try {
    # 0. Type guard: every 200 body holds JSON values of the right types (a string "-20000" must not slip in).
    $guardCases = (Get-Content -LiteralPath $casesFile -Raw -Encoding UTF8 | ConvertFrom-Json).cases
    $guarded = 0
    foreach ($c in $guardCases) {
        if ($c.expect.status -ne 200) { continue }
        $guarded++
        Assert-True (@($c.expect.body.PSObject.Properties).Count -eq 20) "$($c.id) every success body must hold 20 fields"
        foreach ($p in $c.expect.body.PSObject.Properties) {
            $n = $p.Name; $v = $p.Value
            if ($n -ceq 'shipTotalCents' -or $n -ceq 'backOrderTotalCents') {
                # Named exception to the *Cents integer rule: an integer, or null when allowPartial is not true.
                Assert-True (($null -eq $v) -or (Test-IsInteger $v)) "$($c.id) $n must be an integer or null"
            } elseif ($n -ceq 'originalTotalCents' -or $n -ceq 'amendmentDeltaCents') {
                # Named exception to the *Cents integer rule: an integer, or null when no originalLines were given.
                Assert-True (($null -eq $v) -or (Test-IsInteger $v)) "$($c.id) $n must be an integer or null"
            } elseif ($n -like '*Cents') {
                Assert-True (Test-IsInteger $v) "$($c.id) $n must be a JSON integer, got $(ConvertTo-Json -InputObject $v -Compress)"
            } elseif ($n -ceq 'oldestOverdueDays') {
                Assert-True (($null -eq $v) -or (Test-IsInteger $v)) "$($c.id) oldestOverdueDays must be an integer or null"
            } elseif ($n -ceq 'holdReasons') {
                Assert-True ($v -is [array]) "$($c.id) holdReasons must be an array"
                foreach ($r in $v) { Assert-True ($r -is [string]) "$($c.id) holdReasons entries must be strings" }
            } elseif ($n -ceq 'oldestOverdueInvoiceId') {
                Assert-True (($null -eq $v) -or ($v -is [string])) "$($c.id) oldestOverdueInvoiceId must be a string or null"
            } elseif ($n -ceq 'lines') {
                Assert-True (($null -eq $v) -or ($v -is [array])) "$($c.id) lines must be an array or null"
                if ($null -ne $v) {
                    foreach ($l in $v) {
                        Assert-True (@($l.PSObject.Properties).Count -eq 9) "$($c.id) every priced line must hold 9 fields"
                        foreach ($q in @('quantity', 'pricedQuantity', 'unitPriceCents', 'breakMinQuantity', 'lineTotalCents', 'allocatedQuantity', 'shortQuantity')) {
                            Assert-True (Test-IsInteger $l.$q) "$($c.id) line $q must be a JSON integer"
                        }
                    }
                }
            }
        }
    }
    Assert-True ($guarded -eq 67) "type guard should cover 67 success bodies, covered $guarded"

    # 0b. Scenario type guard: save/amend/preview bodies are exactly orderId, saved, result (20 fields), and a preview's
    #     saved is false; read, cancel and dispatch bodies hold their 6 fields (dispatchDate is null or YYYY-MM-DD text,
    #     and a dispatch's is always text); check bodies hold the cases' 20 fields; a cancel
    #     step expects 200, 404 or 409; a preview step expects 200, 400, 404 or 409; a dispatch step expects 200, 400, 404
    #     or 409; a list step expects 200 with an array whose elements hold exactly orderId, orderDate, cancelled,
    #     dispatchDate, orderTotalCents and lines, or 404.
    $checkFields = (@(@($guardCases | Where-Object { $_.expect.status -eq 200 })[0].expect.body.PSObject.Properties.Name)) -join ','
    $guardScenarios = (Get-Content -LiteralPath $scenariosFile -Raw -Encoding UTF8 | ConvertFrom-Json).scenarios
    Assert-True ($guardScenarios.Count -eq 39) "scenarios file should hold 39 scenarios, found $($guardScenarios.Count)"
    foreach ($s in $guardScenarios) {
        $stepNo = 0
        foreach ($st in $s.steps) {
            $stepNo++
            $w = "$($s.id).$stepNo"
            Assert-True (@('save', 'amend', 'read', 'check', 'cancel', 'preview', 'list', 'dispatch') -ccontains $st.action) "$w action must be save, amend, read, check, cancel, preview, list or dispatch"
            if ($st.action -ceq 'list') {
                Assert-True (@(200, 404) -contains $st.expect.status) "$w list must expect 200 or 404"
                if ($st.expect.status -eq 404) { continue }
                Assert-True ($st.expect.body -is [array]) "$w a 200 list body must be an array"
                foreach ($e in $st.expect.body) {
                    Assert-True ((@($e.PSObject.Properties.Name) -join ',') -ceq 'orderId,orderDate,cancelled,dispatchDate,orderTotalCents,lines') "$w list elements must hold exactly orderId, orderDate, cancelled, dispatchDate, orderTotalCents, lines in that order"
                    Assert-True (Test-IsInteger $e.orderId) "$w list orderId must be an integer"
                    Assert-True (($null -eq $e.orderDate) -or (($e.orderDate -is [string]) -and ($e.orderDate -cmatch '^\d{4}-\d{2}-\d{2}$'))) "$w list orderDate must be null or YYYY-MM-DD text"
                    Assert-True ($e.cancelled -is [bool]) "$w list cancelled must be a boolean"
                    Assert-True (($null -eq $e.dispatchDate) -or (($e.dispatchDate -is [string]) -and ($e.dispatchDate -cmatch '^\d{4}-\d{2}-\d{2}$'))) "$w list dispatchDate must be null or YYYY-MM-DD text"
                    Assert-True (Test-IsInteger $e.orderTotalCents) "$w list orderTotalCents must be an integer"
                    foreach ($l in $e.lines) {
                        Assert-True ((@($l.PSObject.Properties.Name) -join ',') -ceq 'productId,quantity') "$w list lines must hold exactly productId, quantity"
                        Assert-True (Test-IsInteger $l.quantity) "$w list line quantity must be a JSON integer"
                    }
                }
                continue
            }
            if ($st.action -ceq 'cancel') {
                Assert-True (@(200, 404, 409) -contains $st.expect.status) "$w cancel must expect 200, 404 or 409"
            }
            if ($st.action -ceq 'preview') {
                Assert-True (@(200, 400, 404, 409) -contains $st.expect.status) "$w preview must expect 200, 400, 404 or 409"
            }
            if ($st.action -ceq 'dispatch') {
                Assert-True (@(200, 400, 404, 409) -contains $st.expect.status) "$w dispatch must expect 200, 400, 404 or 409"
                Assert-True (Test-IsInteger $st.orderId) "$w dispatch orderId must be an integer"
                Assert-True (($null -eq $st.asOfDate) -or ($st.asOfDate -is [string])) "$w dispatch asOfDate must be text when given"
            }
            if ($null -eq $st.expect.body) { continue }
            $b = $st.expect.body
            $names = @($b.PSObject.Properties.Name)
            if ($st.action -ceq 'read' -or $st.action -ceq 'cancel' -or $st.action -ceq 'dispatch') {
                Assert-True (($names -join ',') -ceq 'orderId,customerId,orderTotalCents,cancelled,dispatchDate,lines') "$w read, cancel and dispatch bodies must hold exactly orderId, customerId, orderTotalCents, cancelled, dispatchDate, lines"
                Assert-True (Test-IsInteger $b.orderId) "$w orderId must be an integer"
                Assert-True (Test-IsInteger $b.orderTotalCents) "$w orderTotalCents must be an integer"
                Assert-True ($b.cancelled -is [bool]) "$w cancelled must be a boolean"
                Assert-True (($null -eq $b.dispatchDate) -or (($b.dispatchDate -is [string]) -and ($b.dispatchDate -cmatch '^\d{4}-\d{2}-\d{2}$'))) "$w dispatchDate must be null or YYYY-MM-DD text"
                if ($st.action -ceq 'dispatch') {
                    Assert-True ($st.expect.status -eq 200 -and $b.cancelled -eq $false -and $b.dispatchDate -is [string]) "$w a dispatch body must expect 200, not cancelled, with a dispatchDate"
                }
                foreach ($l in $b.lines) {
                    Assert-True ((@($l.PSObject.Properties.Name) -join ',') -ceq 'productId,quantity') "$w read lines must hold exactly productId, quantity"
                    Assert-True (Test-IsInteger $l.quantity) "$w read line quantity must be a JSON integer"
                }
            } elseif ($st.action -ceq 'check') {
                Assert-True (($names -join ',') -ceq $checkFields) "$w check body must hold the 20 fields of a case body, in order"
            } else {
                Assert-True (($names -join ',') -ceq 'orderId,saved,result') "$w body must hold exactly orderId, saved, result in that order"
                Assert-True (($null -eq $b.orderId) -or (Test-IsInteger $b.orderId)) "$w orderId must be an integer or null"
                Assert-True ($b.saved -is [bool]) "$w saved must be a boolean"
                if ($st.action -ceq 'preview') {
                    Assert-True ($st.expect.status -eq 200 -and $b.saved -eq $false) "$w a preview body must expect 200 with saved false"
                }
                Assert-True (@($b.result.PSObject.Properties).Count -eq 20) "$w result must hold 20 fields"
                foreach ($l in $b.result.lines) {
                    Assert-True (@($l.PSObject.Properties).Count -eq 9) "$w every priced line must hold 9 fields"
                }
            }
        }
    }

    # 1. Clean full run passes over every case (also forwards CC-28's omitted and CC-32's empty --as-of,
    #    CC-55's empty quantity and CC-66's full-width digits).
    $env:FAKE_CASES_PATH = $null
    $out = (& pwsh -NoProfile -File $check -Target delphi -CliPath $fake 2>&1 | Out-String)
    Assert-True ($LASTEXITCODE -eq 0) "clean run should exit 0, got $LASTEXITCODE`n$out"
    Assert-True ($out.Contains('delphi: 102/102 cases, 39/39 scenarios')) "clean run should report 'delphi: 102/102 cases, 39/39 scenarios'`n$out"

    # 1b. A clean subset with a lines case, a typed total, an error case with lines and an interleaved combine.
    $r = Invoke-Subset @('CC-02', 'CC-47', 'CC-55')
    Assert-True ($r.Code -eq 0) "clean subset should exit 0, got $($r.Code)`n$($r.Out)"
    Assert-True ($r.Out.Contains('delphi: 3/3 cases, 0/0 scenarios')) "clean subset should report 'delphi: 3/3 cases, 0/0 scenarios'`n$($r.Out)"

    # 1c. --allow-partial is passed through: CC-77 matches the fake CLI's case only when the switch is given.
    $r = Invoke-Subset @('CC-77')
    Assert-True ($r.Code -eq 0) "CC-77 alone should pass (needs --allow-partial), got $($r.Code)`n$($r.Out)"
    Assert-True ($r.Out.Contains('delphi: 1/1 cases, 0/0 scenarios')) "CC-77 alone should report 'delphi: 1/1 cases, 0/0 scenarios'`n$($r.Out)"

    # 1d. --original-line is passed through: CC-88 matches the fake CLI's case only when its original line is given.
    $r = Invoke-Subset @('CC-88')
    Assert-True ($r.Code -eq 0) "CC-88 alone should pass (needs --original-line), got $($r.Code)`n$($r.Out)"
    Assert-True ($r.Out.Contains('delphi: 1/1 cases, 0/0 scenarios')) "CC-88 alone should report 'delphi: 1/1 cases, 0/0 scenarios'`n$($r.Out)"

    # 2-4. Mutated CC-04 fails with the exact line and result file.
    $env:FAKE_MUTATE = 'CC-04'
    $r = Invoke-Subset @('CC-01', 'CC-04') @('-ResultJson', $resultFile)
    $out = $r.Out
    Assert-True ($r.Code -eq 1) "mutated run should exit 1, got $($r.Code)`n$out"
    $expectedLine = 'FAIL delphi CC-04 decision: expected "hold", actual "approve"'
    Assert-True ($out.Contains($expectedLine)) "output should contain: $expectedLine`n$out"
    $result = Get-Content -LiteralPath $resultFile -Raw | ConvertFrom-Json
    $failures = @($result.failures)
    Assert-True ($failures.Count -eq 1) "result file should hold exactly one failure, got $($failures.Count)"
    Assert-True ($failures[0].target -eq 'delphi' -and $failures[0].case -eq 'CC-04' -and $failures[0].field -eq 'decision') `
        "failure should be delphi/CC-04/decision, got $($failures[0] | ConvertTo-Json -Compress)"
    $env:FAKE_MUTATE = $null

    # 5. An extra field in a 200 body fails that case.
    $env:FAKE_EXTRA = 'CC-02'
    $r = Invoke-Subset @('CC-01', 'CC-02')
    $out = $r.Out
    Assert-True ($r.Code -eq 1) "extra-field run should exit 1, got $($r.Code)`n$out"
    Assert-True ($out.Contains('FAIL delphi CC-02 surprise: unexpected field')) "output should flag the unexpected field`n$out"
    Assert-True ($out.Contains('delphi: 1/2 cases, 0/0 scenarios')) "extra-field run should report 1/2`n$out"
    $env:FAKE_EXTRA = $null

    # 6. A wrong-cased field name is a missing field plus an unexpected field.
    $env:FAKE_CASE = 'CC-01'
    $r = Invoke-Subset @('CC-01')
    $out = $r.Out
    Assert-True ($r.Code -eq 1) "wrong-case run should exit 1, got $($r.Code)`n$out"
    Assert-True ($out.Contains('FAIL delphi CC-01 customerId: missing field')) "expected field customerId should be reported missing`n$out"
    Assert-True ($out.Contains('FAIL delphi CC-01 CustomerId: unexpected field')) "CustomerId should be reported unexpected`n$out"
    $env:FAKE_CASE = $null

    # 7. Case-only differences are failures: values are compared exactly.
    $flips = @(
        @{ Flip = 'CC-04:decision'; Line = 'FAIL delphi CC-04 decision: expected "hold", actual "Hold"' },
        @{ Flip = 'CC-01:reasonText'; Line = 'FAIL delphi CC-01 reasonText:' },
        @{ Flip = 'CC-14:code'; Line = 'FAIL delphi CC-14 error.code: expected "INVALID_ORDER_TOTAL", actual "invalid_order_total"' }
    )
    foreach ($f in $flips) {
        $env:FAKE_CASEFLIP = $f.Flip
        $r = Invoke-Subset @('CC-01', 'CC-04', 'CC-14')
        $out = $r.Out
        Assert-True ($r.Code -eq 1) "case-only mutation $($f.Flip) should exit 1, got $($r.Code)`n$out"
        Assert-True ($out.Contains($f.Line)) "case-only mutation $($f.Flip) should report: $($f.Line)`n$out"
        Assert-True ($out.Contains('delphi: 2/3 cases, 0/0 scenarios')) "case-only mutation $($f.Flip) should report 2/3`n$out"
    }
    $env:FAKE_CASEFLIP = $null

    # 8. Arrays and nulls compare as JSON values, element by element and in order.
    $jsonMutations = @(
        @{ Name = 'FAKE_REASONS'; Case = 'CC-25'; Line = 'FAIL delphi CC-25 holdReasons: expected ["OVERDUE_INVOICE","EXCEEDS_AVAILABLE_CREDIT"], actual ["OVERDUE_INVOICE"]' },
        @{ Name = 'FAKE_SWAP'; Case = 'CC-25'; Line = 'FAIL delphi CC-25 holdReasons: expected ["OVERDUE_INVOICE","EXCEEDS_AVAILABLE_CREDIT"], actual ["EXCEEDS_AVAILABLE_CREDIT","OVERDUE_INVOICE"]' },
        @{ Name = 'FAKE_NULL'; Case = 'CC-24'; Line = 'FAIL delphi CC-24 oldestOverdueInvoiceId: expected "INV-1001", actual null' }
    )
    foreach ($m in $jsonMutations) {
        Set-Item -Path "env:$($m.Name)" -Value $m.Case
        $r = Invoke-Subset @('CC-24', 'CC-25')
        $out = $r.Out
        Assert-True ($r.Code -eq 1) "$($m.Name) mutation should exit 1, got $($r.Code)`n$out"
        $failLines = @($out -split "`r?`n" | Where-Object { $_ -like 'FAIL *' })
        Assert-True ($failLines.Count -eq 1 -and $failLines[0] -ceq $m.Line) "$($m.Name) mutation should produce exactly: $($m.Line)`n$out"
        Assert-True ($out.Contains('delphi: 1/2 cases, 0/0 scenarios')) "$($m.Name) mutation should report 1/2`n$out"
        Remove-Item -Path "env:$($m.Name)"
    }

    # 9. A field absent from the body is reported as missing, distinct from an explicit null.
    $env:FAKE_DROP = 'CC-22'
    $r = Invoke-Subset @('CC-22', 'CC-24')
    $out = $r.Out
    Assert-True ($r.Code -eq 1) "FAKE_DROP mutation should exit 1, got $($r.Code)`n$out"
    $failLines = @($out -split "`r?`n" | Where-Object { $_ -like 'FAIL *' })
    $dropLine = 'FAIL delphi CC-22 oldestOverdueInvoiceId: missing field'
    Assert-True ($failLines.Count -eq 1 -and $failLines[0] -ceq $dropLine) "FAKE_DROP mutation should produce exactly: $dropLine`n$out"
    Assert-True ($out.Contains('delphi: 1/2 cases, 0/0 scenarios')) "FAKE_DROP mutation should report 1/2`n$out"
    Remove-Item -Path 'env:FAKE_DROP'

    # 10. Nested line mismatches are reported by path; a count difference is reported once as 'lines'.
    $lineMutations = @(
        @{ Name = 'FAKE_LINEPRICE'; Case = 'CC-46'; Line = 'FAIL delphi CC-46 lines[1].unitPriceCents: expected 1050, actual 1051' },
        @{ Name = 'FAKE_LINEEXTRA'; Case = 'CC-41'; Line = 'FAIL delphi CC-41 lines[0].surprise: unexpected field' },
        @{ Name = 'FAKE_LINEDROP'; Case = 'CC-41'; Line = 'FAIL delphi CC-41 lines[0].breakMinQuantity: missing field' },
        @{ Name = 'FAKE_LINECOUNT'; Case = 'CC-47'; Line = 'FAIL delphi CC-47 lines: expected [' }
    )
    foreach ($m in $lineMutations) {
        Set-Item -Path "env:$($m.Name)" -Value $m.Case
        $r = Invoke-Subset @('CC-02', $m.Case) @('-ResultJson', $resultFile)
        $out = $r.Out
        Assert-True ($r.Code -eq 1) "$($m.Name) mutation should exit 1, got $($r.Code)`n$out"
        $failLines = @($out -split "`r?`n" | Where-Object { $_ -like 'FAIL *' })
        Assert-True ($failLines.Count -eq 1) "$($m.Name) mutation should produce exactly one FAIL line`n$out"
        Assert-True ($failLines[0].StartsWith($m.Line)) "$($m.Name) mutation should produce: $($m.Line)`n$out"
        Assert-True ($out.Contains('delphi: 1/2 cases, 0/0 scenarios')) "$($m.Name) mutation should report 1/2`n$out"
        $failures = @((Get-Content -LiteralPath $resultFile -Raw | ConvertFrom-Json).failures)
        Assert-True ($failures.Count -eq 1 -and $failures[0].case -eq $m.Case) "$($m.Name) mutation should record one failure for $($m.Case)"
        Remove-Item -Path "env:$($m.Name)"
    }

    # 11. Scenario mutations: each runs the one case CC-01 and one scenario, and fails that scenario.
    # A changed nested field is reported by its path.
    $env:FAKE_STEP_DECISION = 'OS-05.2'
    $r = Invoke-ScenarioSubset 'OS-05'
    $failLines = @($r.Out -split "`r?`n" | Where-Object { $_ -like 'FAIL *' })
    Assert-True ($r.Code -eq 1) "FAKE_STEP_DECISION should exit 1, got $($r.Code)`n$($r.Out)"
    $decisionLine = 'FAIL delphi OS-05.2 result.decision: expected "approve", actual "hold"'
    Assert-True ($failLines.Count -eq 1 -and $failLines[0] -ceq $decisionLine) "FAKE_STEP_DECISION should produce exactly: $decisionLine`n$($r.Out)"
    Assert-True ($r.Out.Contains('delphi: 1/1 cases, 0/1 scenarios')) "FAKE_STEP_DECISION should report 0/1 scenarios`n$($r.Out)"
    $env:FAKE_STEP_DECISION = $null

    # A body expected but an error answered: the status and the body fail, nothing else.
    $env:FAKE_STEP_ERROR = 'OS-01.2'
    $r = Invoke-ScenarioSubset 'OS-01' @('-ResultJson', $resultFile)
    Assert-True ($r.Code -eq 1) "FAKE_STEP_ERROR should exit 1, got $($r.Code)`n$($r.Out)"
    $failures = @((Get-Content -LiteralPath $resultFile -Raw | ConvertFrom-Json).failures)
    Assert-True ($failures.Count -eq 2) "FAKE_STEP_ERROR should record exactly 2 failures, got $($failures.Count)`n$($r.Out)"
    Assert-True ($failures[0].target -eq 'delphi' -and $failures[0].case -eq 'OS-01.2' -and $failures[0].field -eq 'status') "first FAKE_STEP_ERROR failure should be OS-01.2 status"
    Assert-True ($failures[1].target -eq 'delphi' -and $failures[1].case -eq 'OS-01.2' -and $failures[1].field -eq 'body') "second FAKE_STEP_ERROR failure should be OS-01.2 body"
    Assert-True ($r.Out.Contains('delphi: 1/1 cases, 0/1 scenarios')) "FAKE_STEP_ERROR should report 0/1 scenarios`n$($r.Out)"
    $env:FAKE_STEP_ERROR = $null

    # An error expected but a different one answered (cancelling a cancelled order): the status and the code fail.
    $env:FAKE_STEP_ERROR = 'OS-20.3'
    $r = Invoke-ScenarioSubset 'OS-20' @('-ResultJson', $resultFile)
    Assert-True ($r.Code -eq 1) "FAKE_STEP_ERROR on OS-20.3 should exit 1, got $($r.Code)`n$($r.Out)"
    $failures = @((Get-Content -LiteralPath $resultFile -Raw | ConvertFrom-Json).failures)
    Assert-True ($failures.Count -eq 2) "FAKE_STEP_ERROR on OS-20.3 should record exactly 2 failures, got $($failures.Count)`n$($r.Out)"
    Assert-True ($failures[0].target -eq 'delphi' -and $failures[0].case -eq 'OS-20.3' -and $failures[0].field -eq 'status') "first OS-20.3 failure should be status"
    Assert-True ($failures[1].target -eq 'delphi' -and $failures[1].case -eq 'OS-20.3' -and $failures[1].field -eq 'error.code') "second OS-20.3 failure should be error.code"
    Assert-True ($r.Out.Contains('delphi: 1/1 cases, 0/1 scenarios')) "FAKE_STEP_ERROR on OS-20.3 should report 0/1 scenarios`n$($r.Out)"
    $env:FAKE_STEP_ERROR = $null

    # A read-back line quantity is reported by its path.
    $env:FAKE_STEP_QTY = 'OS-01.2'
    $r = Invoke-ScenarioSubset 'OS-01'
    $failLines = @($r.Out -split "`r?`n" | Where-Object { $_ -like 'FAIL *' })
    Assert-True ($r.Code -eq 1) "FAKE_STEP_QTY should exit 1, got $($r.Code)`n$($r.Out)"
    $qtyLine = 'FAIL delphi OS-01.2 lines[0].quantity: expected 20, actual 21'
    Assert-True ($failLines.Count -eq 1 -and $failLines[0] -ceq $qtyLine) "FAKE_STEP_QTY should produce exactly: $qtyLine`n$($r.Out)"
    Assert-True ($r.Out.Contains('delphi: 1/1 cases, 0/1 scenarios')) "FAKE_STEP_QTY should report 0/1 scenarios`n$($r.Out)"
    $env:FAKE_STEP_QTY = $null

    # A preview that answers saved true fails on saved alone.
    $env:FAKE_PREVIEW_SAVED = 'OS-23.2'
    $r = Invoke-ScenarioSubset 'OS-23'
    $failLines = @($r.Out -split "`r?`n" | Where-Object { $_ -like 'FAIL *' })
    Assert-True ($r.Code -eq 1) "FAKE_PREVIEW_SAVED should exit 1, got $($r.Code)`n$($r.Out)"
    $savedLine = 'FAIL delphi OS-23.2 saved: expected false, actual true'
    Assert-True ($failLines.Count -eq 1 -and $failLines[0] -ceq $savedLine) "FAKE_PREVIEW_SAVED should produce exactly: $savedLine`n$($r.Out)"
    Assert-True ($r.Out.Contains('delphi: 1/1 cases, 0/1 scenarios')) "FAKE_PREVIEW_SAVED should report 0/1 scenarios`n$($r.Out)"
    $env:FAKE_PREVIEW_SAVED = $null

    # A list ordered by order number, newest first (the fake's FAKE_LIST_BY_NUMBER): OS-28 fails, with the swapped
    # first two elements reported by path; OS-29 (same date, already higher number first) and OS-30 (one order per
    # list) are unaffected, and so are the empty list and the 404.
    $env:FAKE_LIST_BY_NUMBER = '1'
    $r = Invoke-ScenarioSubset 'OS-28' @('-ResultJson', $resultFile)
    Assert-True ($r.Code -eq 1) "FAKE_LIST_BY_NUMBER should fail OS-28, got exit $($r.Code)`n$($r.Out)"
    Assert-True ($r.Out.Contains('delphi: 1/1 cases, 0/1 scenarios')) "FAKE_LIST_BY_NUMBER should report OS-28 0/1`n$($r.Out)"
    $failures = @((Get-Content -LiteralPath $resultFile -Raw | ConvertFrom-Json).failures)
    $fields = @($failures | ForEach-Object { "$($_.case) $($_.field)" })
    $wantFields = @()
    foreach ($i in 0, 1) { foreach ($f in 'orderId', 'orderDate', 'orderTotalCents', 'lines[0].productId', 'lines[0].quantity') { $wantFields += "OS-28.4 body[$i].$f" } }
    Assert-True (($fields -join ';') -ceq ($wantFields -join ';')) "FAKE_LIST_BY_NUMBER should fail exactly the swapped fields of OS-28.4, got: $($fields -join '; ')"
    foreach ($id in 'OS-29', 'OS-30') {
        $r = Invoke-ScenarioSubset $id
        Assert-True ($r.Code -eq 0) "FAKE_LIST_BY_NUMBER should leave $id passing, got exit $($r.Code)`n$($r.Out)"
        Assert-True ($r.Out.Contains('delphi: 1/1 cases, 1/1 scenarios')) "FAKE_LIST_BY_NUMBER should leave $id passing`n$($r.Out)"
    }
    $env:FAKE_LIST_BY_NUMBER = $null

    # Dispatched orders still counted as open (the fake's FAKE_DISPATCHED_STILL_OPEN): every check or save answered after a
    # dispatch has the dispatched total taken off its available credit again. OS-31 fails, on its check after the dispatch
    # (the available credit is the only field changed); OS-35 (no check after its dispatch), OS-38 (a list) and OS-39 (no
    # dispatch succeeds) are unaffected.
    $env:FAKE_DISPATCHED_STILL_OPEN = '1'
    $r = Invoke-ScenarioSubset 'OS-31' @('-ResultJson', $resultFile)
    Assert-True ($r.Code -eq 1) "FAKE_DISPATCHED_STILL_OPEN should fail OS-31, got exit $($r.Code)`n$($r.Out)"
    Assert-True ($r.Out.Contains('delphi: 1/1 cases, 0/1 scenarios')) "FAKE_DISPATCHED_STILL_OPEN should report OS-31 0/1`n$($r.Out)"
    $failLines = @($r.Out -split "`r?`n" | Where-Object { $_ -like 'FAIL *' })
    Assert-True ($failLines.Count -eq 1 -and $failLines[0] -ceq 'FAIL delphi OS-31.3 availableCreditCents: expected 279000, actual 258000') "FAKE_DISPATCHED_STILL_OPEN should fail only OS-31.3 availableCreditCents`n$($r.Out)"
    $failures = @((Get-Content -LiteralPath $resultFile -Raw | ConvertFrom-Json).failures)
    Assert-True ($failures.Count -eq 1 -and $failures[0].case -eq 'OS-31.3') "FAKE_DISPATCHED_STILL_OPEN should record one failure, for OS-31.3"
    foreach ($id in 'OS-35', 'OS-38', 'OS-39') {
        $r = Invoke-ScenarioSubset $id
        Assert-True ($r.Code -eq 0) "FAKE_DISPATCHED_STILL_OPEN should leave $id passing, got exit $($r.Code)`n$($r.Out)"
        Assert-True ($r.Out.Contains('delphi: 1/1 cases, 1/1 scenarios')) "FAKE_DISPATCHED_STILL_OPEN should leave $id passing`n$($r.Out)"
    }
    $env:FAKE_DISPATCHED_STILL_OPEN = $null
}
finally {
    $env:FAKE_DISPATCHED_STILL_OPEN = $null
    $env:FAKE_LIST_BY_NUMBER = $null
    $env:FAKE_SCENARIOS_PATH = $null
    $env:FAKE_STEP_DECISION = $null
    $env:FAKE_STEP_ERROR = $null
    $env:FAKE_STEP_QTY = $null
    $env:FAKE_PREVIEW_SAVED = $null
    $env:FAKE_CASES_PATH = $null
    $env:FAKE_REASONS = $null
    $env:FAKE_SWAP = $null
    $env:FAKE_NULL = $null
    $env:FAKE_DROP = $null
    $env:FAKE_CASEFLIP = $null
    $env:FAKE_CASE = $null
    $env:FAKE_MUTATE = $null
    $env:FAKE_EXTRA = $null
    $env:FAKE_LINEPRICE = $null
    $env:FAKE_LINEEXTRA = $null
    $env:FAKE_LINEDROP = $null
    $env:FAKE_LINECOUNT = $null
    Remove-Item -LiteralPath $tempDir -Recurse -ErrorAction SilentlyContinue
}
Write-Host 'check.ps1 self-test passed'

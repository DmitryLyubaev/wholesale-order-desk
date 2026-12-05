# Stand-in for CreditCheckCli.exe, used only to self-test check.ps1.
# Same arguments as the real CLI:
#   --data <path> --products <path> [--as-of <date>] [--allow-partial] <customerId> <orderTotal>
#   --data <path> --products <path> [--as-of <date>] [--allow-partial] <customerId> --line <productId> <quantity> [--line ...] [--original-line <productId> <quantity> ...]
# --allow-partial is a switch (not positional); a case matches only when its request.allowPartial -eq $true
# equals whether the switch was given.
# --original-line takes the next two arguments (not positional); a case matches only when its request.originalLines
# equal the passed pairs, in order, and a case without originalLines matches only when none were passed.
#   --data <path> --products <path> --db <path> [--as-of <date>] [--allow-partial] --save <customerId> --line <productId> <quantity> [--line ...]
#   --data <path> --products <path> --db <path> [--as-of <date>] [--allow-partial] --amend <orderId> --line <productId> <quantity> [--line ...]
#   --data <path> --products <path> --db <path> [--as-of <date>] [--allow-partial] --amend <orderId> --preview --line <productId> <quantity> [--line ...]
#   --data <path> --products <path> --db <path> --order <orderId>
#   --data <path> --products <path> --db <path> --cancel <orderId>
#   --data <path> --products <path> --db <path> --orders <customerId>
#   --data <path> --products <path> --db <path> [--as-of <date>] --dispatch <orderId>
#   either plain check form above with --db <path> after --products (a scenario check step)
# --preview straight after --amend <orderId> makes the call a preview step.
# --save, --amend, --order, --cancel, --orders, --dispatch and any plain check given --db answer the order scenarios (FAKE_SCENARIOS_PATH,
# default spec/order-scenarios.json); a plain check without --db answers the cases.
# The --db file holds the history of this database's calls (action, order id and request as passed) as JSON; a call
# is answered with the expected result of step k of the first scenario whose steps 1..k equal that history plus this
# call (200 and 201 exit 0, 400 exits 2, 404 exits 3, 409 exits 4). No such scenario step: exit 1,
# 'fake-cli: no matching scenario step'.
# Scenario mutations, each naming one step as OS-NN.S:
#   FAKE_STEP_DECISION sets result.decision to "hold"; FAKE_STEP_ERROR answers ORDER_NOT_FOUND with exit 3
#   instead of the body; FAKE_STEP_QTY adds 1 to lines[0].quantity; FAKE_PREVIEW_SAVED sets a preview's saved to true.
#   FAKE_LIST_BY_NUMBER (any value) answers every list with its elements ordered by order number, newest number first.
#   FAKE_DISPATCHED_STILL_OPEN (any value) keeps counting dispatched orders as open: every check or save answered after a
#   successful dispatch in the same database has the dispatched orders' totals taken off its availableCreditCents again.
# A dispatch call (--dispatch, with its --as-of) is answered like any other call, from the history of this database: the
# fake holds no stock or date rules of its own, so a dispatch answers 200, 404 or 409 exactly as the matched step expects.
# A list call (--orders) is answered with the matched step's array body (the list its history so far implies).
# Positional $args on purpose: a param block would treat --data as an abbreviated parameter name.
# An omitted --as-of ($null) is not the same as an empty one ('').
$AsOf = $null
$Products = $null
$FakeLines = @()
$FakeOriginal = @()
$AllowPartial = $false
$DbPath = $null
$ScenarioAction = $null
$ScenarioArg = $null
$positional = @()
for ($i = 0; $i -lt $args.Count; $i++) {
    $a = [string]$args[$i]
    if ($a -ceq '--data') { $i++ }
    elseif ($a -ceq '--products') { $i++; $Products = [string]$args[$i] }
    elseif ($a -ceq '--as-of') { $i++; $AsOf = [string]$args[$i] }
    elseif ($a -ceq '--db') { $i++; $DbPath = [string]$args[$i] }
    elseif ($a -ceq '--save' -or $a -ceq '--amend' -or $a -ceq '--order' -or $a -ceq '--cancel' -or $a -ceq '--orders' -or $a -ceq '--dispatch') {
        $ScenarioAction = if ($a -ceq '--order') { 'read' } elseif ($a -ceq '--orders') { 'list' } else { $a.Substring(2) }; $i++; $ScenarioArg = [string]$args[$i]
        if ($a -ceq '--amend' -and [string]$args[$i + 1] -ceq '--preview') { $ScenarioAction = 'preview'; $i++ }
    }
    elseif ($a -ceq '--allow-partial') { $AllowPartial = $true }
    elseif ($a -ceq '--line') { $FakeLines += ,@([string]$args[$i + 1], [string]$args[$i + 2]); $i += 2 }
    elseif ($a -ceq '--original-line') { $FakeOriginal += ,@([string]$args[$i + 1], [string]$args[$i + 2]); $i += 2 }
    else { $positional += $a }
}
if (-not $Products) { [Console]::Error.WriteLine('fake-cli: --products is required'); exit 1 }
# A plain check given --db is a scenario check step.
if (-not $ScenarioAction -and $DbPath) { $ScenarioAction = 'check' }

function Write-FakeOutput([string]$json, [int]$exit) {
    $bytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($json)
    $out = [Console]::OpenStandardOutput()
    $out.Write($bytes, 0, $bytes.Length)
    $out.Flush()
    exit $exit
}

if ($ScenarioAction) {
    $ErrorActionPreference = 'Stop'
    if (-not $DbPath) { [Console]::Error.WriteLine('fake-cli: --db is required'); exit 1 }
    $scenariosPath = if ($env:FAKE_SCENARIOS_PATH) { $env:FAKE_SCENARIOS_PATH } else { Join-Path $PSScriptRoot '../../spec/order-scenarios.json' }
    $scenarios = @((Get-Content -LiteralPath $scenariosPath -Raw -Encoding UTF8 | ConvertFrom-Json).scenarios)
    # A call as one comparable text: action, order id, customer, as-of ('-' when omitted), partial flag, lines,
    # typed order total (a check step's), original lines.
    function Get-CallSignature($action, $orderId, $customerId, $asOf, $partial, $lines, $orderTotal, $original) {
        $asOfText = if ($null -eq $asOf) { '-' } else { [string]$asOf }
        $lineText = (@($lines) | Where-Object { $null -ne $_ } | ForEach-Object { "$($_[0]):$($_[1])" }) -join ','
        $originalText = (@($original) | Where-Object { $null -ne $_ } | ForEach-Object { "$($_[0]):$($_[1])" }) -join ','
        return "$action|$orderId|$customerId|$asOfText|$partial|$lineText|$orderTotal|$originalText"
    }
    function Get-StepSignature($step) {
        $r = $step.request
        # Built in a loop: an if-expression would unroll a one-line array of pairs.
        $lines = @()
        $original = @()
        if ($null -ne $r) {
            foreach ($l in @($r.lines)) { if ($null -ne $l) { $lines += , @([string]$l.productId, [string]$l.quantity) } }
            foreach ($l in @($r.originalLines)) { if ($null -ne $l) { $original += , @([string]$l.productId, [string]$l.quantity) } }
        }
        $orderId = if ($null -ne $step.orderId) { [string]$step.orderId } else { '' }
        $customer = if ($null -ne $r -and $null -ne $r.customerId) { [string]$r.customerId } elseif ($null -ne $step.customerId) { [string]$step.customerId } else { '' }
        # A dispatch step holds its date on the step itself; the other steps hold it in their request.
        $asOf = if ($null -ne $r) { $r.asOfDate } elseif ($step.action -ceq 'dispatch') { $step.asOfDate } else { $null }
        $total = if ($null -ne $r -and $null -ne $r.orderTotal) { [string]$r.orderTotal } else { '' }
        return Get-CallSignature $step.action $orderId $customer $asOf ($null -ne $r -and $r.allowPartial -eq $true) $lines $total $original
    }
    $history = @()
    if (Test-Path -LiteralPath $DbPath) {
        $raw = Get-Content -LiteralPath $DbPath -Raw -Encoding UTF8
        if ($raw -and $raw.Trim()) { $history = @($raw | ConvertFrom-Json) }
    }
    $callOrder = if ($ScenarioAction -ceq 'save' -or $ScenarioAction -ceq 'check' -or $ScenarioAction -ceq 'list') { '' } else { $ScenarioArg }
    $callCustomer = if ($ScenarioAction -ceq 'save' -or $ScenarioAction -ceq 'list') { $ScenarioArg } elseif ($ScenarioAction -ceq 'check') { [string]$positional[0] } else { '' }
    $callAsOf = if ($ScenarioAction -ceq 'read' -or $ScenarioAction -ceq 'cancel' -or $ScenarioAction -ceq 'list') { $null } else { $AsOf }
    $callTotal = if ($ScenarioAction -ceq 'check' -and $positional.Count -gt 1) { [string]$positional[1] } else { '' }
    $callSignature = Get-CallSignature $ScenarioAction $callOrder $callCustomer $callAsOf $AllowPartial $FakeLines $callTotal $FakeOriginal
    $matchedStep = $null
    $matchedId = $null
    $matchedEarlier = @()
    foreach ($scenario in $scenarios) {
        $steps = @($scenario.steps)
        $k = $history.Count + 1
        if ($steps.Count -lt $k) { continue }
        $same = $true
        for ($j = 0; $j -lt $history.Count; $j++) {
            if ((Get-StepSignature $steps[$j]) -cne [string]$history[$j]) { $same = $false; break }
        }
        if ($same -and (Get-StepSignature $steps[$k - 1]) -ceq $callSignature) {
            $matchedStep = $steps[$k - 1]
            $matchedId = "$($scenario.id).$k"
            if ($k -gt 1) { $matchedEarlier = @($steps[0..($k - 2)]) }
            break
        }
    }
    if (-not $matchedStep) { [Console]::Error.WriteLine('fake-cli: no matching scenario step'); exit 1 }
    ConvertTo-Json -InputObject @($history + $callSignature) -Compress | Set-Content -LiteralPath $DbPath -Encoding UTF8 -NoNewline
    $expect = $matchedStep.expect
    $exit = switch ([int]$expect.status) { 400 { 2 } 404 { 3 } 409 { 4 } default { 0 } }
    if ($env:FAKE_STEP_ERROR -and $env:FAKE_STEP_ERROR -ceq $matchedId) {
        Write-FakeOutput (ConvertTo-Json -InputObject ([ordered]@{ error = [ordered]@{ code = 'ORDER_NOT_FOUND'; message = 'fake' } }) -Compress) 3
    }
    if ($null -ne $expect.body) {
        $body = $expect.body
        if ($ScenarioAction -ceq 'list') {
            $items = @($body)
            if ($env:FAKE_LIST_BY_NUMBER) { $items = @($items | Sort-Object { [int]$_.orderId } -Descending) }
            Write-FakeOutput (ConvertTo-Json -InputObject $items -Compress -Depth 8) $exit
        }
        if ($env:FAKE_DISPATCHED_STILL_OPEN -and ($ScenarioAction -ceq 'check' -or $ScenarioAction -ceq 'save')) {
            $dispatchedCents = 0
            foreach ($earlier in $matchedEarlier) {
                if ($earlier.action -ceq 'dispatch' -and [int]$earlier.expect.status -eq 200) { $dispatchedCents += [int]$earlier.expect.body.orderTotalCents }
            }
            $creditBody = if ($ScenarioAction -ceq 'save') { $body.result } else { $body }
            $creditBody.availableCreditCents -= $dispatchedCents
        }
        if ($env:FAKE_STEP_DECISION -and $env:FAKE_STEP_DECISION -ceq $matchedId) { $body.result.decision = 'hold' }
        if ($env:FAKE_STEP_QTY -and $env:FAKE_STEP_QTY -ceq $matchedId) { $body.lines[0].quantity += 1 }
        if ($env:FAKE_PREVIEW_SAVED -and $env:FAKE_PREVIEW_SAVED -ceq $matchedId -and $ScenarioAction -ceq 'preview') { $body.saved = $true }
        Write-FakeOutput (ConvertTo-Json -InputObject $body -Compress -Depth 8) $exit
    }
    Write-FakeOutput (ConvertTo-Json -InputObject ([ordered]@{ error = [ordered]@{ code = $expect.errorCode; message = 'fake' } }) -Compress) $exit
}

$CustomerId = $positional[0]
$OrderTotal = $positional[1]
$ErrorActionPreference = 'Stop'
$casesPath = if ($env:FAKE_CASES_PATH) { $env:FAKE_CASES_PATH } else { Join-Path $PSScriptRoot '../../spec/credit-check-cases.json' }
$cases = (Get-Content -LiteralPath $casesPath -Raw -Encoding UTF8 | ConvertFrom-Json).cases
# A case matches on customerId, then the order total or the exact ordered lines, then the exact original lines, then asOfDate, then allowPartial.
function Test-LinesMatch($caseLines) {
    if ($null -eq $caseLines) { return $FakeLines.Count -eq 0 }
    $caseLines = @($caseLines)
    if ($caseLines.Count -ne $FakeLines.Count) { return $false }
    for ($k = 0; $k -lt $caseLines.Count; $k++) {
        if ($caseLines[$k].productId -cne $FakeLines[$k][0] -or $caseLines[$k].quantity -cne $FakeLines[$k][1]) { return $false }
    }
    return $true
}
function Test-OriginalMatch($caseOriginal) {
    if ($null -eq $caseOriginal) { return $FakeOriginal.Count -eq 0 }
    $caseOriginal = @($caseOriginal)
    if ($caseOriginal.Count -ne $FakeOriginal.Count) { return $false }
    for ($k = 0; $k -lt $caseOriginal.Count; $k++) {
        if ($caseOriginal[$k].productId -cne $FakeOriginal[$k][0] -or $caseOriginal[$k].quantity -cne $FakeOriginal[$k][1]) { return $false }
    }
    return $true
}
$case = $cases | Where-Object {
    $caseAsOf = $_.request.asOfDate
    $hasLines = $null -ne $_.request.lines
    $caseAllowPartial = ($_.request.allowPartial -eq $true)
    $_.request.customerId -ceq $CustomerId -and ($caseAllowPartial -eq $AllowPartial) -and
        ($(if ($hasLines) { $null -eq $OrderTotal } else { $_.request.orderTotal -ceq $OrderTotal })) -and (Test-LinesMatch $_.request.lines) -and (Test-OriginalMatch $_.request.originalLines) -and
        (($null -eq $caseAsOf -and $null -eq $AsOf) -or ($null -ne $caseAsOf -and $null -ne $AsOf -and $caseAsOf -ceq $AsOf))
} | Select-Object -First 1
if (-not $case) { [Console]::Error.WriteLine('fake-cli: no matching case'); exit 1 }

if ($case.expect.status -eq 200) {
    $body = $case.expect.body
    if ($env:FAKE_MUTATE -and $env:FAKE_MUTATE -eq $case.id) { $body.decision = 'approve' }
    # FAKE_CASEFLIP = '<case id>:<field>' changes only the letter case of that field's value.
    if ($env:FAKE_CASEFLIP -and $env:FAKE_CASEFLIP.StartsWith($case.id + ':')) {
        $flipField = $env:FAKE_CASEFLIP.Substring($case.id.Length + 1)
        $v = [string]$body.$flipField
        $body.$flipField = if ($flipField -eq 'reasonText') { $v.ToUpperInvariant() } else { $v.Substring(0, 1).ToUpperInvariant() + $v.Substring(1) }
    }
    # FAKE_REASONS = '<case id>' drops the second holdReasons entry.
    if ($env:FAKE_REASONS -and $env:FAKE_REASONS -eq $case.id) { $body.holdReasons = @($body.holdReasons[0]) }
    # FAKE_SWAP = '<case id>' swaps the two holdReasons entries (same count).
    if ($env:FAKE_SWAP -and $env:FAKE_SWAP -eq $case.id) { $body.holdReasons = @($body.holdReasons[1], $body.holdReasons[0]) }
    # FAKE_NULL = '<case id>' sets oldestOverdueInvoiceId to null.
    if ($env:FAKE_NULL -and $env:FAKE_NULL -eq $case.id) { $body.oldestOverdueInvoiceId = $null }
    # FAKE_DROP = '<case id>' removes oldestOverdueInvoiceId from the body (a missing field, not a null).
    if ($env:FAKE_DROP -and $env:FAKE_DROP -eq $case.id) { $body.PSObject.Properties.Remove('oldestOverdueInvoiceId') }
    if ($env:FAKE_EXTRA -and $env:FAKE_EXTRA -eq $case.id) { $body | Add-Member -NotePropertyName surprise -NotePropertyValue 1 }
    # FAKE_LINEPRICE = '<case id>' adds 1 to lines[1].unitPriceCents.
    if ($env:FAKE_LINEPRICE -and $env:FAKE_LINEPRICE -eq $case.id) { $body.lines[1].unitPriceCents += 1 }
    # FAKE_LINEEXTRA = '<case id>' adds an unexpected field to lines[0].
    if ($env:FAKE_LINEEXTRA -and $env:FAKE_LINEEXTRA -eq $case.id) { $body.lines[0] | Add-Member -NotePropertyName surprise -NotePropertyValue 1 }
    # FAKE_LINEDROP = '<case id>' removes breakMinQuantity from lines[0].
    if ($env:FAKE_LINEDROP -and $env:FAKE_LINEDROP -eq $case.id) { $body.lines[0].PSObject.Properties.Remove('breakMinQuantity') }
    # FAKE_LINECOUNT = '<case id>' drops the last line.
    if ($env:FAKE_LINECOUNT -and $env:FAKE_LINECOUNT -eq $case.id) { $body.lines = @($body.lines[0..($body.lines.Count - 2)]) }
    if ($env:FAKE_CASE -and $env:FAKE_CASE -eq $case.id) {
        $renamed = [ordered]@{}
        foreach ($p in $body.PSObject.Properties) { $renamed[$(if ($p.Name -eq 'customerId') { 'CustomerId' } else { $p.Name })] = $p.Value }
        $body = [pscustomobject]$renamed
    }
    $json = ConvertTo-Json -InputObject $body -Compress -Depth 8
    $exit = 0
} else {
    $code = $case.expect.errorCode
    if ($env:FAKE_CASEFLIP -and $env:FAKE_CASEFLIP -ceq ($case.id + ':code')) { $code = $code.ToLowerInvariant() }
    $json = ConvertTo-Json -InputObject ([ordered]@{ error = [ordered]@{ code = $code; message = 'fake' } }) -Compress
    $exit = if ($case.expect.status -eq 404) { 3 } else { 2 }
}
$bytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($json)
$out = [Console]::OpenStandardOutput()
$out.Write($bytes, 0, $bytes.Length)
$out.Flush()
exit $exit

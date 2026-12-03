# Stand-in for CreditCheckCli.exe, used only to self-test check.ps1.
# Same arguments as the real CLI:
#   --data <path> --products <path> [--as-of <date>] [--allow-partial] <customerId> <orderTotal>
#   --data <path> --products <path> [--as-of <date>] [--allow-partial] <customerId> --line <productId> <quantity> [--line ...] [--original-line <productId> <quantity> ...]
# --allow-partial is a switch (not positional); a case matches only when its request.allowPartial -eq $true
# equals whether the switch was given.
# --original-line takes the next two arguments (not positional); a case matches only when its request.originalLines
# equal the passed pairs, in order, and a case without originalLines matches only when none were passed.
# Positional $args on purpose: a param block would treat --data as an abbreviated parameter name.
# An omitted --as-of ($null) is not the same as an empty one ('').
$AsOf = $null
$Products = $null
$FakeLines = @()
$FakeOriginal = @()
$AllowPartial = $false
$positional = @()
for ($i = 0; $i -lt $args.Count; $i++) {
    $a = [string]$args[$i]
    if ($a -ceq '--data') { $i++ }
    elseif ($a -ceq '--products') { $i++; $Products = [string]$args[$i] }
    elseif ($a -ceq '--as-of') { $i++; $AsOf = [string]$args[$i] }
    elseif ($a -ceq '--allow-partial') { $AllowPartial = $true }
    elseif ($a -ceq '--line') { $FakeLines += ,@([string]$args[$i + 1], [string]$args[$i + 2]); $i += 2 }
    elseif ($a -ceq '--original-line') { $FakeOriginal += ,@([string]$args[$i + 1], [string]$args[$i + 2]); $i += 2 }
    else { $positional += $a }
}
if (-not $Products) { [Console]::Error.WriteLine('fake-cli: --products is required'); exit 1 }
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

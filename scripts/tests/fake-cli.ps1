# Stand-in for CreditCheckCli.exe, used only to self-test check.ps1.
# Same arguments as the real CLI: --data <path> <customerId> <orderTotal>
# Positional $args on purpose: a param block would treat --data as an abbreviated parameter name.
$CustomerId = [string]$args[2]
$OrderTotal = [string]$args[3]
$ErrorActionPreference = 'Stop'
$casesPath = Join-Path $PSScriptRoot '../../spec/credit-check-cases.json'
$cases = (Get-Content -LiteralPath $casesPath -Raw -Encoding UTF8 | ConvertFrom-Json).cases
$case = $cases | Where-Object { $_.request.customerId -ceq $CustomerId -and $_.request.orderTotal -ceq $OrderTotal } | Select-Object -First 1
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
    if ($env:FAKE_EXTRA -and $env:FAKE_EXTRA -eq $case.id) { $body | Add-Member -NotePropertyName surprise -NotePropertyValue 1 }
    if ($env:FAKE_CASE -and $env:FAKE_CASE -eq $case.id) {
        $renamed = [ordered]@{}
        foreach ($p in $body.PSObject.Properties) { $renamed[$(if ($p.Name -eq 'customerId') { 'CustomerId' } else { $p.Name })] = $p.Value }
        $body = [pscustomobject]$renamed
    }
    $json = ConvertTo-Json -InputObject $body -Compress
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

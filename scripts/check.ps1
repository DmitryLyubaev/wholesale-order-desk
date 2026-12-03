#requires -Version 7
<#
Runs the frozen credit check cases (-CasesPath, default spec/credit-check-cases.json) against Delphi, C# and Rust.
Exit code is 0 only if every selected target passes every case.
#>
[CmdletBinding()]
param(
    [ValidateSet('delphi', 'csharp', 'rust', 'all')][string]$Target = 'all',
    [string]$CliPath = 'delphi/bin/CreditCheckCli.exe',
    [string]$CSharpUrl = 'http://localhost:5101',
    [string]$RustUrl = 'http://localhost:5102',
    [string]$DataPath = 'data/customers.json',
    [string]$ProductsPath = 'data/products.json',
    [string]$CasesPath = 'spec/credit-check-cases.json',
    [int]$WaitSeconds = 0,
    [string]$ResultJson
)
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot

function Resolve-RepoPath([string]$p) {
    if ([IO.Path]::IsPathRooted($p)) { return $p }
    return Join-Path $repoRoot $p
}

function ConvertTo-Compact($value) { return (ConvertTo-Json -InputObject $value -Compress -Depth 8) }

$casesFile = Resolve-RepoPath $CasesPath
$cases = @((Get-Content -LiteralPath $casesFile -Raw -Encoding UTF8 | ConvertFrom-Json).cases)
$failures = New-Object System.Collections.Generic.List[object]
$anyFailure = $false

# Returns @{ Status = <int or text>; Json = <parsed body or $null> }
function Invoke-CliCase([string]$cli, [string]$data, [string]$products, $request) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    if ($cli.EndsWith('.ps1', [StringComparison]::OrdinalIgnoreCase)) {
        $psi.FileName = 'pwsh'
        foreach ($a in @('-NoProfile', '-File', $cli)) { $psi.ArgumentList.Add($a) }
    } else {
        $psi.FileName = $cli
    }
    $cliArgs = @('--data', $data, '--products', $products)
    # An empty asOfDate is forwarded as an empty --as-of value; an omitted one adds no option.
    if ($null -ne (Get-Prop $request 'asOfDate')) { $cliArgs += @('--as-of', [string](Get-Prop $request 'asOfDate')) }
    # allowPartial true adds --allow-partial (after --as-of, before the customer id); false adds nothing.
    if ((Get-Prop $request 'allowPartial') -eq $true) { $cliArgs += '--allow-partial' }
    $reqLines = Get-Prop $request 'lines'
    if ($null -ne $reqLines) {
        # Each line is forwarded as it is, an empty quantity included.
        $cliArgs += @([string]$request.customerId)
        foreach ($l in $reqLines) { $cliArgs += @('--line', [string]$l.productId, [string]$l.quantity) }
        # Original lines (amendments) follow the last --line, each as --original-line <productId> <quantity>.
        $reqOriginal = Get-Prop $request 'originalLines'
        if ($null -ne $reqOriginal) {
            foreach ($l in $reqOriginal) { $cliArgs += @('--original-line', [string]$l.productId, [string]$l.quantity) }
        }
    } else {
        $cliArgs += @([string]$request.customerId, [string]$request.orderTotal)
    }
    foreach ($a in $cliArgs) { $psi.ArgumentList.Add($a) }
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.UseShellExecute = $false
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
    $proc = [System.Diagnostics.Process]::Start($psi)
    $errTask = $proc.StandardError.ReadToEndAsync()
    $stdout = $proc.StandardOutput.ReadToEnd()
    $proc.WaitForExit()
    $stderr = ([string]$errTask.Result).Trim()
    $status = switch ($proc.ExitCode) { 0 { 200 } 2 { 400 } 3 { 404 } default { "exit $($proc.ExitCode)" } }
    return @{ Status = $status; Text = $stdout; Stderr = $stderr }
}

function Invoke-ApiCase([string]$baseUrl, $request) {
    $body = [ordered]@{ customerId = $request.customerId }
    $reqLines = Get-Prop $request 'lines'
    if ($null -ne $reqLines) {
        $body['lines'] = @($reqLines | ForEach-Object { [ordered]@{ productId = [string]$_.productId; quantity = [string]$_.quantity } })
    } else {
        $body['orderTotal'] = $request.orderTotal
    }
    # originalLines goes to the API as the case holds it, after lines.
    $reqOriginal = Get-Prop $request 'originalLines'
    if ($null -ne $reqOriginal) {
        $body['originalLines'] = @($reqOriginal | ForEach-Object { [ordered]@{ productId = [string]$_.productId; quantity = [string]$_.quantity } })
    }
    # allowPartial goes to the API exactly as the case holds it (true or false), as a JSON boolean.
    if ($null -ne (Get-Prop $request 'allowPartial')) { $body['allowPartial'] = [bool](Get-Prop $request 'allowPartial') }
    if ($null -ne (Get-Prop $request 'asOfDate')) { $body['asOfDate'] = [string](Get-Prop $request 'asOfDate') }
    $payload = ConvertTo-Json -InputObject $body -Compress -Depth 5
    $bytes = (New-Object Text.UTF8Encoding($false)).GetBytes($payload)
    $resp = Invoke-WebRequest -Uri ($baseUrl.TrimEnd('/') + '/api/credit-checks') -Method Post -Body $bytes `
        -ContentType 'application/json' -SkipHttpErrorCheck
    $ms = $resp.RawContentStream
    $ms.Position = 0
    $text = (New-Object IO.StreamReader($ms, [Text.Encoding]::UTF8)).ReadToEnd()
    return @{ Status = [int]$resp.StatusCode; Text = $text }
}

function Test-ApiReachable([string]$baseUrl, [int]$waitSeconds) {
    $deadline = (Get-Date).AddSeconds($waitSeconds)
    while ($true) {
        try {
            $null = Invoke-WebRequest -Uri ($baseUrl.TrimEnd('/') + '/api/customers') -Method Get -SkipHttpErrorCheck -TimeoutSec 5
            return $true
        } catch { }
        if ((Get-Date) -ge $deadline) { return $false }
        Start-Sleep -Milliseconds 500
    }
}

function Add-Failure([string]$target, [string]$caseId, [string]$field, $expected, $actual) {
    $script:anyFailure = $true
    $failures.Add([ordered]@{ target = $target; case = $caseId; field = $field })
    Write-Host ("FAIL {0} {1} {2}: expected {3}, actual {4}" -f $target, $caseId, $field, (ConvertTo-Compact $expected), (ConvertTo-Compact $actual))
}

function Add-FailureLine([string]$target, [string]$caseId, [string]$field, [string]$message) {
    $script:anyFailure = $true
    $failures.Add([ordered]@{ target = $target; case = $caseId; field = $field })
    Write-Host ("FAIL {0} {1} {2}: {3}" -f $target, $caseId, $field, $message)
}

function Get-Prop($obj, [string]$name) {
    if ($null -eq $obj -or $obj -isnot [pscustomobject]) { return $null }
    # The leading comma keeps arrays intact: without it PowerShell unrolls [] to nothing.
    foreach ($p in $obj.PSObject.Properties) { if ($p.Name -ceq $name) { return ,$p.Value } }
    return $null
}

# Exact JSON-value comparison: arrays by count then element by element, everything else by compact JSON.
function Test-JsonEqual($expected, $actual) {
    if ($expected -is [array] -or $actual -is [array]) {
        if ($expected -isnot [array] -or $actual -isnot [array]) { return $false }
        if ($expected.Count -ne $actual.Count) { return $false }
        for ($i = 0; $i -lt $expected.Count; $i++) {
            if (-not (Test-JsonEqual $expected[$i] $actual[$i])) { return $false }
        }
        return $true
    }
    return (ConvertTo-Compact $expected) -ceq (ConvertTo-Compact $actual)
}

# True for a parsed JSON object. [pscustomobject] alone would also match strings and numbers.
function Test-JsonObject($v) { return $null -ne $v -and $v.GetType().FullName -ceq 'System.Management.Automation.PSCustomObject' }

# Compares one expected field and reports differences. An array of objects (only 'lines' so far) is compared
# element by element and field by field, reported as lines[<i>].<field>; a count difference, or null against an
# array, is reported once as the array's own path. Anything else is compared and reported whole.
function Compare-Field([string]$target, [string]$caseId, [string]$path, $expected, $actual) {
    $objectArray = $expected -is [array] -and $expected.Count -gt 0 -and @($expected | Where-Object { -not (Test-JsonObject $_) }).Count -eq 0
    if (-not $objectArray -or $actual -isnot [array] -or $actual.Count -ne $expected.Count) {
        if (-not (Test-JsonEqual $expected $actual)) { Add-Failure $target $caseId $path $expected $actual }
        return
    }
    for ($i = 0; $i -lt $expected.Count; $i++) {
        $itemPath = "$path[$i]"
        if (-not (Test-JsonObject $actual[$i])) { Add-Failure $target $caseId $itemPath $expected[$i] $actual[$i]; continue }
        $actualNames = @($actual[$i].PSObject.Properties.Name)
        foreach ($prop in $expected[$i].PSObject.Properties) {
            if ($actualNames -cnotcontains $prop.Name) { Add-FailureLine $target $caseId "$itemPath.$($prop.Name)" 'missing field'; continue }
            Compare-Field $target $caseId "$itemPath.$($prop.Name)" $prop.Value (Get-Prop $actual[$i] $prop.Name)
        }
        $expectedNames = @($expected[$i].PSObject.Properties.Name)
        foreach ($prop in $actual[$i].PSObject.Properties) {
            if ($expectedNames -cnotcontains $prop.Name) { Add-FailureLine $target $caseId "$itemPath.$($prop.Name)" 'unexpected field' }
        }
    }
}

function Test-Target([string]$target) {
    if ($target -eq 'delphi') {
        $cli = Resolve-RepoPath $CliPath
        $data = Resolve-RepoPath $DataPath
        $products = Resolve-RepoPath $ProductsPath
        if (-not (Test-Path -LiteralPath $cli)) {
            $script:anyFailure = $true
            $failures.Add([ordered]@{ target = $target; case = $null; field = 'unreachable' })
            Write-Host "FAIL $target unreachable at $cli"
            return
        }
    } else {
        $url = if ($target -eq 'csharp') { $CSharpUrl } else { $RustUrl }
        if (-not (Test-ApiReachable $url $WaitSeconds)) {
            $script:anyFailure = $true
            $failures.Add([ordered]@{ target = $target; case = $null; field = 'unreachable' })
            Write-Host "FAIL $target unreachable at $url"
            return
        }
    }

    $passed = 0
    foreach ($case in $cases) {
        $before = $failures.Count
        try {
            $res = if ($target -eq 'delphi') { Invoke-CliCase $cli $data $products $case.request } else { Invoke-ApiCase $url $case.request }
        } catch {
            $short = (([string]$_.Exception.Message) -split "`r?`n")[0].Trim()
            Add-FailureLine $target $case.id 'request' $short
            continue
        }
        $actualBody = $null
        try { $actualBody = $res.Text | ConvertFrom-Json -Depth 8 } catch { }

        if ($res.Status -ne $case.expect.status) {
            $firstErr = (([string]$res.Stderr) -split "`r?`n")[0].Trim()
            if ($firstErr) {
                Add-FailureLine $target $case.id 'status' ("expected {0}, actual {1} (stderr: {2})" -f (ConvertTo-Compact $case.expect.status), (ConvertTo-Compact $res.Status), $firstErr)
            } else {
                Add-Failure $target $case.id 'status' $case.expect.status $res.Status
            }
        }
        if ($case.expect.status -eq 200) {
            if ($null -eq $actualBody) {
                Add-Failure $target $case.id 'body' 'JSON object' $res.Text
            } elseif ($actualBody -isnot [pscustomobject]) {
                Add-FailureLine $target $case.id 'body' 'not a JSON object'
            } else {
                $actualNames = @($actualBody.PSObject.Properties.Name)
                foreach ($prop in $case.expect.body.PSObject.Properties) {
                    if ($actualNames -cnotcontains $prop.Name) {
                        Add-FailureLine $target $case.id $prop.Name 'missing field'
                        continue
                    }
                    Compare-Field $target $case.id $prop.Name $prop.Value (Get-Prop $actualBody $prop.Name)
                }
                $expectedNames = @($case.expect.body.PSObject.Properties.Name)
                foreach ($prop in $actualBody.PSObject.Properties) {
                    if ($expectedNames -cnotcontains $prop.Name) {
                        Add-FailureLine $target $case.id $prop.Name 'unexpected field'
                    }
                }
            }
        } else {
            $actualCode = Get-Prop (Get-Prop $actualBody 'error') 'code'
            if ($case.expect.errorCode -cne $actualCode) {
                Add-Failure $target $case.id 'error.code' $case.expect.errorCode $actualCode
            }
        }
        if ($failures.Count -eq $before) {
            $passed++
            Write-Host "PASS $target $($case.id)"
        }
    }
    Write-Host ("{0}: {1}/{2} passed" -f $target, $passed, $cases.Count)
}

$targets = if ($Target -eq 'all') { @('delphi', 'csharp', 'rust') } else { @($Target) }
foreach ($t in $targets) { Test-Target $t }

if ($ResultJson) {
    $json = ConvertTo-Json -InputObject ([ordered]@{ failures = $failures.ToArray() }) -Depth 5
    [IO.File]::WriteAllText($ResultJson, $json, (New-Object Text.UTF8Encoding($false)))
}
if ($anyFailure) { exit 1 }
exit 0

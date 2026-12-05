#requires -Version 7
<#
Runs the frozen credit check cases (-CasesPath, default spec/credit-check-cases.json) and then the shared order
scenarios (-ScenariosPath, default spec/order-scenarios.json; '' runs none) against Delphi, C# and Rust.
A scenario starts from an empty database and runs its save / amend / read / check / cancel / preview / list / dispatch steps in order.
A check step is a plain credit check (the cases' request path, or on Delphi the cases' arguments plus the scenario's
--db); a cancel step is POST /api/orders/{id}/cancellation with body {} (on Delphi, --cancel <id>); a preview step is
POST /api/orders/{id}/amendment-checks with an amendment's body (on Delphi, --amend <id> --preview); a list step is
GET /api/customers/{customerId}/orders (on Delphi, --orders <customerId>), whose 200 body is an array; a dispatch step is
POST /api/orders/{id}/dispatch with body {} or { "asOfDate": ... } (on Delphi, [--as-of <d>] --dispatch <id>, the step's
optional asOfDate), whose 200 body is the order's read body. Delphi gets a new
temporary --db file per scenario, deleted afterwards; the APIs are reset with POST /api/test/reset before the cases
(so the cases always run against an empty database) and before each scenario, which needs the API to be started with
--allow-reset. Delphi exits map to statuses: 0 is 200 (201 for a save whose body says saved), 2 is 400, 3 is 404 and
4 is 409. Failures are reported per step as OS-NN.S.
Each target ends with the summary line '<target>: <p>/<n> cases, <q>/<m> scenarios'.
Exit code is 0 only if every selected target passes every case and every scenario.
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
    [string]$ScenariosPath = 'spec/order-scenarios.json',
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
$scenarios = @()
if ($ScenariosPath) {
    $scenarios = @((Get-Content -LiteralPath (Resolve-RepoPath $ScenariosPath) -Raw -Encoding UTF8 | ConvertFrom-Json).scenarios)
}
$failures = New-Object System.Collections.Generic.List[object]
$anyFailure = $false

# Runs the command line with the given arguments. Returns @{ ExitCode; Text; Stderr }.
function Start-CliProcess([string]$cli, [string[]]$cliArgs) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    if ($cli.EndsWith('.ps1', [StringComparison]::OrdinalIgnoreCase)) {
        $psi.FileName = 'pwsh'
        foreach ($a in @('-NoProfile', '-File', $cli)) { $psi.ArgumentList.Add($a) }
    } else {
        $psi.FileName = $cli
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
    return @{ ExitCode = $proc.ExitCode; Text = $stdout; Stderr = ([string]$errTask.Result).Trim() }
}

# Returns @{ Status = <int or text>; Json = <parsed body or $null> }. A check step passes its scenario's --db file.
function Invoke-CliCase([string]$cli, [string]$data, [string]$products, $request, [string]$db = '') {
    $cliArgs = @('--data', $data, '--products', $products)
    if ($db) { $cliArgs += @('--db', $db) }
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
    $run = Start-CliProcess $cli $cliArgs
    $status = switch ($run.ExitCode) { 0 { 200 } 2 { 400 } 3 { 404 } 4 { 409 } default { "exit $($run.ExitCode)" } }
    return @{ Status = $status; Text = $run.Text; Stderr = $run.Stderr }
}

# One scenario step on the command line, against the scenario's own database file. A check step is a plain check
# with the cases' arguments plus --db; a preview step is an amendment's arguments with --preview after --amend <id>; a list step is --orders <customerId>;
# a dispatch step is [--as-of <d>] --dispatch <id>, the date being the step's own asOfDate (omitted when the step has none).
# Exit 0 is 201 for a save whose body says saved, else 200 (a preview's always); exit 2 is 400; exit 3 is 404; exit 4
# is 409.
function Invoke-CliStep([string]$cli, [string]$data, [string]$products, [string]$db, $step) {
    if ($step.action -ceq 'check') { return Invoke-CliCase $cli $data $products $step.request $db }
    $cliArgs = @('--data', $data, '--products', $products, '--db', $db)
    $request = Get-Prop $step 'request'
    if ($step.action -ceq 'read') {
        $cliArgs += @('--order', [string]$step.orderId)
    } elseif ($step.action -ceq 'list') {
        $cliArgs += @('--orders', [string]$step.customerId)
    } elseif ($step.action -ceq 'cancel') {
        $cliArgs += @('--cancel', [string]$step.orderId)
    } elseif ($step.action -ceq 'dispatch') {
        if ($null -ne (Get-Prop $step 'asOfDate')) { $cliArgs += @('--as-of', [string](Get-Prop $step 'asOfDate')) }
        $cliArgs += @('--dispatch', [string]$step.orderId)
    } else {
        if ($null -ne (Get-Prop $request 'asOfDate')) { $cliArgs += @('--as-of', [string](Get-Prop $request 'asOfDate')) }
        if ((Get-Prop $request 'allowPartial') -eq $true) { $cliArgs += '--allow-partial' }
        if ($step.action -ceq 'save') { $cliArgs += @('--save', [string]$request.customerId) } else { $cliArgs += @('--amend', [string]$step.orderId) }
        if ($step.action -ceq 'preview') { $cliArgs += '--preview' }
        foreach ($l in @($request.lines)) { $cliArgs += @('--line', [string]$l.productId, [string]$l.quantity) }
    }
    $run = Start-CliProcess $cli $cliArgs
    $status = switch ($run.ExitCode) {
        0 {
            $saved = $false
            if ($step.action -ceq 'save') {
                try { $saved = ((Get-Prop ($run.Text | ConvertFrom-Json -Depth 8) 'saved') -eq $true) } catch { }
            }
            if ($saved) { 201 } else { 200 }
        }
        2 { 400 }
        3 { 404 }
        4 { 409 }
        default { "exit $($run.ExitCode)" }
    }
    return @{ Status = $status; Text = $run.Text; Stderr = $run.Stderr }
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

# One scenario step against an API: save, amend, read, check, cancel, preview, list or dispatch. Bodies are built as Invoke-ApiCase
# builds them; a list step gets the customer's orders; a check step is a plain credit check through Invoke-ApiCase, a cancel step posts {} as
# application/json, a preview step posts an amendment's body to the order's amendment-checks, and a dispatch step posts {} (or
# { "asOfDate": <the step's> }) as application/json to the order's dispatch.
function Invoke-ApiStep([string]$baseUrl, $step) {
    if ($step.action -ceq 'check') { return Invoke-ApiCase $baseUrl $step.request }
    $root = $baseUrl.TrimEnd('/')
    if ($step.action -ceq 'read') {
        $resp = Invoke-WebRequest -Uri "$root/api/orders/$($step.orderId)" -Method Get -SkipHttpErrorCheck
    } elseif ($step.action -ceq 'list') {
        $resp = Invoke-WebRequest -Uri "$root/api/customers/$([uri]::EscapeDataString([string]$step.customerId))/orders" -Method Get -SkipHttpErrorCheck
    } elseif ($step.action -ceq 'cancel') {
        $bytes = (New-Object Text.UTF8Encoding($false)).GetBytes('{}')
        $resp = Invoke-WebRequest -Uri "$root/api/orders/$($step.orderId)/cancellation" -Method Post -Body $bytes `
            -ContentType 'application/json' -SkipHttpErrorCheck
    } elseif ($step.action -ceq 'dispatch') {
        $body = [ordered]@{}
        if ($null -ne (Get-Prop $step 'asOfDate')) { $body['asOfDate'] = [string](Get-Prop $step 'asOfDate') }
        $bytes = (New-Object Text.UTF8Encoding($false)).GetBytes((ConvertTo-Json -InputObject $body -Compress -Depth 5))
        $resp = Invoke-WebRequest -Uri "$root/api/orders/$($step.orderId)/dispatch" -Method Post -Body $bytes `
            -ContentType 'application/json' -SkipHttpErrorCheck
    } else {
        $request = $step.request
        $body = [ordered]@{}
        if ($null -ne (Get-Prop $request 'customerId')) { $body['customerId'] = [string]$request.customerId }
        $body['lines'] = @($request.lines | ForEach-Object { [ordered]@{ productId = [string]$_.productId; quantity = [string]$_.quantity } })
        if ($null -ne (Get-Prop $request 'allowPartial')) { $body['allowPartial'] = [bool](Get-Prop $request 'allowPartial') }
        if ($null -ne (Get-Prop $request 'asOfDate')) { $body['asOfDate'] = [string](Get-Prop $request 'asOfDate') }
        $bytes = (New-Object Text.UTF8Encoding($false)).GetBytes((ConvertTo-Json -InputObject $body -Compress -Depth 5))
        $uri = if ($step.action -ceq 'save') { "$root/api/orders" }
            elseif ($step.action -ceq 'preview') { "$root/api/orders/$($step.orderId)/amendment-checks" }
            else { "$root/api/orders/$($step.orderId)/amendments" }
        $resp = Invoke-WebRequest -Uri $uri -Method Post -Body $bytes -ContentType 'application/json' -SkipHttpErrorCheck
    }
    $ms = $resp.RawContentStream
    $ms.Position = 0
    $text = (New-Object IO.StreamReader($ms, [Text.Encoding]::UTF8)).ReadToEnd()
    return @{ Status = [int]$resp.StatusCode; Text = $text }
}

# POST /api/test/reset. Returns the status code, or the first line of the error when the request fails.
function Invoke-ApiReset([string]$baseUrl) {
    try {
        $resp = Invoke-WebRequest -Uri ($baseUrl.TrimEnd('/') + '/api/test/reset') -Method Post -SkipHttpErrorCheck
        return [int]$resp.StatusCode
    } catch {
        return (([string]$_.Exception.Message) -split "`r?`n")[0].Trim()
    }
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

# Compares the members of an expected object with an actual object, reporting a missing or an unexpected member
# at <prefix>.<name> (just <name> when the prefix is empty).
function Compare-Members([string]$target, [string]$caseId, [string]$prefix, $expected, $actual) {
    $actualNames = @($actual.PSObject.Properties.Name)
    foreach ($prop in $expected.PSObject.Properties) {
        $memberPath = if ($prefix) { "$prefix.$($prop.Name)" } else { $prop.Name }
        if ($actualNames -cnotcontains $prop.Name) { Add-FailureLine $target $caseId $memberPath 'missing field'; continue }
        Compare-Field $target $caseId $memberPath $prop.Value (Get-Prop $actual $prop.Name)
    }
    $expectedNames = @($expected.PSObject.Properties.Name)
    foreach ($prop in $actual.PSObject.Properties) {
        if ($expectedNames -cnotcontains $prop.Name) {
            $memberPath = if ($prefix) { "$prefix.$($prop.Name)" } else { $prop.Name }
            Add-FailureLine $target $caseId $memberPath 'unexpected field'
        }
    }
}

# Compares one expected field and reports differences. An object is compared member by member; an array of objects
# is compared element by element and field by field, reported as lines[<i>].<field> (result.lines[<i>].<field> when
# nested); a count difference, or null against an array or an object, is reported once as the field's own path.
# Anything else is compared and reported whole.
function Compare-Field([string]$target, [string]$caseId, [string]$path, $expected, $actual) {
    if (Test-JsonObject $expected) {
        if (-not (Test-JsonObject $actual)) { Add-Failure $target $caseId $path $expected $actual; return }
        Compare-Members $target $caseId $path $expected $actual
        return
    }
    $objectArray = $expected -is [array] -and $expected.Count -gt 0 -and @($expected | Where-Object { -not (Test-JsonObject $_) }).Count -eq 0
    if (-not $objectArray -or $actual -isnot [array] -or $actual.Count -ne $expected.Count) {
        if (-not (Test-JsonEqual $expected $actual)) { Add-Failure $target $caseId $path $expected $actual }
        return
    }
    for ($i = 0; $i -lt $expected.Count; $i++) {
        $itemPath = "$path[$i]"
        if (-not (Test-JsonObject $actual[$i])) { Add-Failure $target $caseId $itemPath $expected[$i] $actual[$i]; continue }
        Compare-Members $target $caseId $itemPath $expected[$i] $actual[$i]
    }
}

# Checks one scenario step. A step expects either a body (compared field by field) or an errorCode.
function Test-Step([string]$target, [string]$stepId, $step, $res) {
    $actualBody = $null
    # -NoEnumerate keeps [] and a one-element array an array (a list step's body).
    try { $actualBody = $res.Text | ConvertFrom-Json -Depth 8 -NoEnumerate } catch { }
    $expect = $step.expect
    if ($res.Status -ne $expect.status) {
        $firstErr = (([string]$res.Stderr) -split "`r?`n")[0].Trim()
        if ($firstErr) {
            Add-FailureLine $target $stepId 'status' ("expected {0}, actual {1} (stderr: {2})" -f (ConvertTo-Compact $expect.status), (ConvertTo-Compact $res.Status), $firstErr)
        } else {
            Add-Failure $target $stepId 'status' $expect.status $res.Status
        }
    }
    if ($null -ne (Get-Prop $expect 'body')) {
        if ($null -eq $actualBody) {
            Add-Failure $target $stepId 'body' ($(if ($expect.body -is [array]) { 'JSON array' } else { 'JSON object' })) $res.Text
        } elseif ($expect.body -is [array]) {
            # A list step: an array body, compared by count, then element by element as body[<i>].<field>.
            if ($actualBody -isnot [array]) { Add-FailureLine $target $stepId 'body' 'not a JSON array' } else { Compare-Field $target $stepId 'body' $expect.body $actualBody }
        } elseif (-not (Test-JsonObject $actualBody)) {
            Add-FailureLine $target $stepId 'body' 'not a JSON object'
        } elseif ($actualBody.PSObject.Properties.Name -ccontains 'error') {
            Add-Failure $target $stepId 'body' $expect.body $actualBody
        } else {
            Compare-Members $target $stepId '' $expect.body $actualBody
        }
    } else {
        $actualCode = Get-Prop (Get-Prop $actualBody 'error') 'code'
        if ($expect.errorCode -cne $actualCode) {
            Add-Failure $target $stepId 'error.code' $expect.errorCode $actualCode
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

    if ($target -ne 'delphi') {
        # The cases always run against an empty database: stored open orders would change their answers.
        $resetStatus = Invoke-ApiReset $url
        if ($resetStatus -ne 204) {
            $script:anyFailure = $true
            $failures.Add([ordered]@{ target = $target; case = $null; field = 'reset' })
            Write-Host "FAIL $target reset: reset answered $resetStatus; start the API with --allow-reset"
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

    $scenariosPassed = 0
    foreach ($scenario in $scenarios) {
        $before = $failures.Count
        $db = $null
        if ($target -eq 'delphi') {
            # A path that does not exist yet; the command line creates the file, and it is deleted afterwards.
            $db = Join-Path ([IO.Path]::GetTempPath()) ("wod-scenario-{0}.db" -f [guid]::NewGuid())
        } else {
            $resetStatus = Invoke-ApiReset $url
            if ($resetStatus -ne 204) {
                $script:anyFailure = $true
                $failures.Add([ordered]@{ target = $target; case = $null; field = 'reset' })
                Write-Host "FAIL $target reset: reset answered $resetStatus; start the API with --allow-reset"
                break
            }
        }
        try {
            $stepNo = 0
            foreach ($step in $scenario.steps) {
                $stepNo++
                $stepId = "{0}.{1}" -f $scenario.id, $stepNo
                try {
                    $res = if ($target -eq 'delphi') { Invoke-CliStep $cli $data $products $db $step } else { Invoke-ApiStep $url $step }
                } catch {
                    $short = (([string]$_.Exception.Message) -split "`r?`n")[0].Trim()
                    Add-FailureLine $target $stepId 'request' $short
                    continue
                }
                Test-Step $target $stepId $step $res
            }
        } finally {
            if ($db) { Remove-Item -LiteralPath $db -Force -ErrorAction SilentlyContinue }
        }
        if ($failures.Count -eq $before) {
            $scenariosPassed++
            Write-Host "PASS $target $($scenario.id)"
        }
    }
    Write-Host ("{0}: {1}/{2} cases, {3}/{4} scenarios" -f $target, $passed, $cases.Count, $scenariosPassed, $scenarios.Count)
}

$targets = if ($Target -eq 'all') { @('delphi', 'csharp', 'rust') } else { @($Target) }
foreach ($t in $targets) { Test-Target $t }

if ($ResultJson) {
    $json = ConvertTo-Json -InputObject ([ordered]@{ failures = $failures.ToArray() }) -Depth 5
    [IO.File]::WriteAllText($ResultJson, $json, (New-Object Text.UTF8Encoding($false)))
}
if ($anyFailure) { exit 1 }
exit 0

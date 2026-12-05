#requires -Version 7
<#
One-command local check: builds Delphi, checks that the Delphi CLI exits 1 for --allow-partial with a typed total
for --original-line with a typed total and for --original-line before --line, runs the unit tests of all three stacks, starts the C# and
Rust APIs, runs the shared cases against Delphi, C# and Rust, stops the APIs it started, then runs
the eleven failure demonstrations: demo-pending-bug.ps1 on port 5199; demo-newest-first-bug.ps1 on 5198;
demo-break-off-by-one-bug.ps1 on Delphi, no port; demo-full-stock-per-line-bug.ps1 on 5197;
demo-whole-order-credit-bug.ps1 on 5196; demo-quantities-only-reduction-bug.ps1 on Delphi, no port;
demo-held-order-saved-bug.ps1 on 5195; demo-own-order-counted-bug.ps1 on 5194;
demo-preview-saves-bug.ps1 on Delphi, no port; demo-listed-by-number-bug.ps1 on 5193;
demo-dispatched-still-open-bug.ps1 on 5192. It also checks that the Delphi CLI exits 1 for --save
without --db, for --cancel without --db, for --preview without --amend, for --save with --preview, for --amend with --preview in the order
position and for --preview as the order total, and for --orders without --db, with --save before it and after it, and for --dispatch without --db
and for --dispatch with --line.
Both APIs run with a scratch order database (--db) and --allow-reset, so the scenarios can run;
the repository's data folder is never written to.
Exits non-zero if any step fails. Needs RAD Studio 10.2, the .NET 10 SDK and a Rust toolchain.
#>
[CmdletBinding()]
param(
    [int]$CSharpPort = 5101,
    [int]$RustPort = 5102,
    [int]$Demo1Port = 5199,
    [int]$Demo2Port = 5198,
    [int]$Demo4Port = 5197,
    [int]$Demo5Port = 5196,
    [int]$Demo7Port = 5195,
    [int]$Demo8Port = 5194,
    [int]$Demo10Port = 5193,
    [int]$Demo11Port = 5192
)
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
Set-Location $repoRoot

$cargoBin = Join-Path $env:USERPROFILE '.cargo/bin'
if (-not (Get-Command cargo -ErrorAction SilentlyContinue) -and (Test-Path $cargoBin)) {
    $env:PATH = $cargoBin + [IO.Path]::PathSeparator + $env:PATH
}

$started = New-Object System.Collections.Generic.List[object]
$scratch = Join-Path ([IO.Path]::GetTempPath()) ("wod-checkall-{0}" -f [guid]::NewGuid().ToString('N'))
$exitCode = 1

function Invoke-Step([string]$name, [scriptblock]$body) {
    Write-Host "== $name"
    & $body
    if ($LASTEXITCODE -ne 0) { throw "$name failed (exit code $LASTEXITCODE)" }
}

function Assert-PortFree([int]$port) {
    $listener = Get-NetTCPConnection -State Listen -LocalPort $port -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($listener) {
        throw "Port $port is already in use (listening, owning PID $($listener.OwningProcess)); stop that process first, otherwise the checks would test it instead of the freshly built API."
    }
}

function Format-Arg([string]$value) { return '"' + $value + '"' }

try {
    Assert-PortFree $CSharpPort
    Assert-PortFree $RustPort
    Assert-PortFree $Demo1Port
    Assert-PortFree $Demo2Port
    Assert-PortFree $Demo4Port
    Assert-PortFree $Demo5Port
    Assert-PortFree $Demo7Port
    Assert-PortFree $Demo8Port
    Assert-PortFree $Demo10Port
    Assert-PortFree $Demo11Port
    Invoke-Step 'Checker self-test' { & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'tests/test-check.ps1') }
    Invoke-Step 'Build Delphi' { & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'build-delphi.ps1') }
    Invoke-Step 'Delphi CLI rejects --allow-partial with a typed total' {
        & (Join-Path $repoRoot 'delphi/bin/CreditCheckCli.exe') --data (Join-Path $repoRoot 'data/customers.json') `
            --products (Join-Path $repoRoot 'data/products.json') --allow-partial C002 2500 *> $null
        $cliExit = $LASTEXITCODE
        $global:LASTEXITCODE = 0
        if ($cliExit -ne 1) { throw "expected exit code 1, got $cliExit" }
    }
    Invoke-Step 'Delphi CLI rejects --original-line with a typed total' {
        & (Join-Path $repoRoot 'delphi/bin/CreditCheckCli.exe') --data (Join-Path $repoRoot 'data/customers.json') `
            --products (Join-Path $repoRoot 'data/products.json') C002 2500 --original-line P001 1 *> $null
        $cliExit = $LASTEXITCODE
        $global:LASTEXITCODE = 0
        if ($cliExit -ne 1) { throw "expected exit code 1, got $cliExit" }
    }
    Invoke-Step 'Delphi CLI rejects --original-line before --line' {
        & (Join-Path $repoRoot 'delphi/bin/CreditCheckCli.exe') --data (Join-Path $repoRoot 'data/customers.json') `
            --products (Join-Path $repoRoot 'data/products.json') C002 --original-line P001 1 --line P001 1 *> $null
        $cliExit = $LASTEXITCODE
        $global:LASTEXITCODE = 0
        if ($cliExit -ne 1) { throw "expected exit code 1, got $cliExit" }
    }
    Invoke-Step 'Delphi CLI rejects --save without --db' {
        & (Join-Path $repoRoot 'delphi/bin/CreditCheckCli.exe') --data (Join-Path $repoRoot 'data/customers.json') `
            --products (Join-Path $repoRoot 'data/products.json') --save C002 --line P001 20 *> $null
        $cliExit = $LASTEXITCODE
        $global:LASTEXITCODE = 0
        if ($cliExit -ne 1) { throw "expected exit code 1, got $cliExit" }
    }
    Invoke-Step 'Delphi CLI rejects --cancel without --db' {
        & (Join-Path $repoRoot 'delphi/bin/CreditCheckCli.exe') --data (Join-Path $repoRoot 'data/customers.json') `
            --products (Join-Path $repoRoot 'data/products.json') --cancel 1 *> $null
        $cliExit = $LASTEXITCODE
        $global:LASTEXITCODE = 0
        if ($cliExit -ne 1) { throw "expected exit code 1, got $cliExit" }
    }
    Invoke-Step 'Delphi CLI rejects --preview without --amend' {
        $previewDb = Join-Path ([IO.Path]::GetTempPath()) ("wod-checkall-preview-{0}.db" -f [guid]::NewGuid().ToString('N'))
        try {
            & (Join-Path $repoRoot 'delphi/bin/CreditCheckCli.exe') --data (Join-Path $repoRoot 'data/customers.json') `
                --products (Join-Path $repoRoot 'data/products.json') --db $previewDb --preview --line P001 1 *> $null
            $cliExit = $LASTEXITCODE
            $global:LASTEXITCODE = 0
            if ($cliExit -ne 1) { throw "expected exit code 1, got $cliExit" }
        }
        finally { Remove-Item -LiteralPath $previewDb -Force -ErrorAction SilentlyContinue }
    }
    Invoke-Step 'Delphi CLI rejects --save with --preview' {
        $previewDb = Join-Path ([IO.Path]::GetTempPath()) ("wod-checkall-preview-{0}.db" -f [guid]::NewGuid().ToString('N'))
        try {
            & (Join-Path $repoRoot 'delphi/bin/CreditCheckCli.exe') --data (Join-Path $repoRoot 'data/customers.json') `
                --products (Join-Path $repoRoot 'data/products.json') --db $previewDb --save --preview --line P001 20 *> $null
            $cliExit = $LASTEXITCODE
            $global:LASTEXITCODE = 0
            if ($cliExit -ne 1) { throw "expected exit code 1, got $cliExit" }
        }
        finally { Remove-Item -LiteralPath $previewDb -Force -ErrorAction SilentlyContinue }
    }
    Invoke-Step 'Delphi CLI rejects --amend with --preview in the order position' {
        $previewDb = Join-Path ([IO.Path]::GetTempPath()) ("wod-checkall-preview-{0}.db" -f [guid]::NewGuid().ToString('N'))
        try {
            & (Join-Path $repoRoot 'delphi/bin/CreditCheckCli.exe') --data (Join-Path $repoRoot 'data/customers.json') `
                --products (Join-Path $repoRoot 'data/products.json') --db $previewDb --amend --preview --line P001 20 *> $null
            $cliExit = $LASTEXITCODE
            $global:LASTEXITCODE = 0
            if ($cliExit -ne 1) { throw "expected exit code 1, got $cliExit" }
        }
        finally { Remove-Item -LiteralPath $previewDb -Force -ErrorAction SilentlyContinue }
    }
    Invoke-Step 'Delphi CLI rejects --preview as the order total' {
        & (Join-Path $repoRoot 'delphi/bin/CreditCheckCli.exe') --data (Join-Path $repoRoot 'data/customers.json') `
            --products (Join-Path $repoRoot 'data/products.json') C002 --preview *> $null
        $cliExit = $LASTEXITCODE
        $global:LASTEXITCODE = 0
        if ($cliExit -ne 1) { throw "expected exit code 1, got $cliExit" }
    }
    Invoke-Step 'Delphi CLI rejects --orders without --db' {
        & (Join-Path $repoRoot 'delphi/bin/CreditCheckCli.exe') --data (Join-Path $repoRoot 'data/customers.json') `
            --products (Join-Path $repoRoot 'data/products.json') --orders C002 *> $null
        $cliExit = $LASTEXITCODE
        $global:LASTEXITCODE = 0
        if ($cliExit -ne 1) { throw "expected exit code 1, got $cliExit" }
    }
    Invoke-Step 'Delphi CLI rejects --orders with --save after it' {
        $ordersDb = Join-Path ([IO.Path]::GetTempPath()) ("wod-checkall-orders-{0}.db" -f [guid]::NewGuid().ToString('N'))
        try {
            & (Join-Path $repoRoot 'delphi/bin/CreditCheckCli.exe') --data (Join-Path $repoRoot 'data/customers.json') `
                --products (Join-Path $repoRoot 'data/products.json') --db $ordersDb --orders C002 --save C002 --line P001 1 *> $null
            $cliExit = $LASTEXITCODE
            $global:LASTEXITCODE = 0
            if ($cliExit -ne 1) { throw "expected exit code 1, got $cliExit" }
        }
        finally { Remove-Item -LiteralPath $ordersDb -Force -ErrorAction SilentlyContinue }
    }
    Invoke-Step 'Delphi CLI rejects --orders with --save before it' {
        $ordersDb = Join-Path ([IO.Path]::GetTempPath()) ("wod-checkall-orders-{0}.db" -f [guid]::NewGuid().ToString('N'))
        try {
            & (Join-Path $repoRoot 'delphi/bin/CreditCheckCli.exe') --data (Join-Path $repoRoot 'data/customers.json') `
                --products (Join-Path $repoRoot 'data/products.json') --db $ordersDb --save --orders C002 --line P001 1 *> $null
            $cliExit = $LASTEXITCODE
            $global:LASTEXITCODE = 0
            if ($cliExit -ne 1) { throw "expected exit code 1, got $cliExit" }
        }
        finally { Remove-Item -LiteralPath $ordersDb -Force -ErrorAction SilentlyContinue }
    }
    Invoke-Step 'Delphi CLI rejects --dispatch without --db' {
        & (Join-Path $repoRoot 'delphi/bin/CreditCheckCli.exe') --data (Join-Path $repoRoot 'data/customers.json') `
            --products (Join-Path $repoRoot 'data/products.json') --dispatch 1 *> $null
        $cliExit = $LASTEXITCODE
        $global:LASTEXITCODE = 0
        if ($cliExit -ne 1) { throw "expected exit code 1, got $cliExit" }
    }
    Invoke-Step 'Delphi CLI rejects --dispatch with --line' {
        $dispatchDb = Join-Path ([IO.Path]::GetTempPath()) ("wod-checkall-dispatch-{0}.db" -f [guid]::NewGuid().ToString('N'))
        try {
            & (Join-Path $repoRoot 'delphi/bin/CreditCheckCli.exe') --data (Join-Path $repoRoot 'data/customers.json') `
                --products (Join-Path $repoRoot 'data/products.json') --db $dispatchDb --dispatch 1 --line P001 1 *> $null
            $cliExit = $LASTEXITCODE
            $global:LASTEXITCODE = 0
            if ($cliExit -ne 1) { throw "expected exit code 1, got $cliExit" }
        }
        finally { Remove-Item -LiteralPath $dispatchDb -Force -ErrorAction SilentlyContinue }
    }
    Invoke-Step 'Delphi unit tests' { & (Join-Path $repoRoot 'delphi/bin/CreditRulesTests.exe') }
    Invoke-Step 'C# unit tests' { & dotnet test csharp --nologo }
    Invoke-Step 'Rust unit tests' { & cargo test --manifest-path rust/Cargo.toml --locked }

    # Build both servers first, then start the built binaries directly (no wrapper process to leak).
    Invoke-Step 'Build C# API' {
        & dotnet build csharp/src/WholesaleOrderDesk.Api -c Release -o (Join-Path $scratch 'csharp') --nologo -v q
    }
    Invoke-Step 'Build Rust API' { & cargo build --manifest-path rust/Cargo.toml --locked }

    Write-Host '== Start APIs'
    New-Item -ItemType Directory -Path $scratch -Force | Out-Null
    $started.Add((Start-Process dotnet -PassThru -WindowStyle Hidden -ArgumentList @(
        (Format-Arg (Join-Path $scratch 'csharp/WholesaleOrderDesk.Api.dll')),
        '--urls', "http://localhost:$CSharpPort",
        '--data', (Format-Arg (Join-Path $repoRoot 'data/customers.json')),
        '--web', (Format-Arg (Join-Path $repoRoot 'web')),
        '--db', (Format-Arg (Join-Path $scratch 'orders-csharp.db')),
        '--allow-reset')))
    $started.Add((Start-Process (Join-Path $repoRoot 'rust/target/debug/wholesale_order_desk.exe') -PassThru -WindowStyle Hidden -ArgumentList @(
        '--port', "$RustPort",
        '--data', (Format-Arg (Join-Path $repoRoot 'data/customers.json')),
        '--web', (Format-Arg (Join-Path $repoRoot 'web')),
        '--db', (Format-Arg (Join-Path $scratch 'orders-rust.db')),
        '--allow-reset')))

    Invoke-Step 'Shared cases and scenarios (Delphi, C#, Rust)' {
        & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'check.ps1') -Target all -WaitSeconds 120 `
            -CSharpUrl "http://localhost:$CSharpPort" -RustUrl "http://localhost:$RustPort"
    }
    foreach ($p in $started) {
        if ($p.HasExited) { throw "A started API process (PID $($p.Id)) is no longer running (exit code $($p.ExitCode)); the results above cannot be trusted." }
    }

    # Stop the APIs before the demos so nothing from this run is left listening.
    foreach ($p in $started) {
        Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
        $null = $p.WaitForExit(10000)
    }
    Invoke-Step 'Demo 1: pending counted as cleared (C#)' {
        & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'demo-pending-bug.ps1') -Port $Demo1Port
    }
    Invoke-Step 'Demo 2: payments allocated newest first (Rust)' {
        & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'demo-newest-first-bug.ps1') -Port $Demo2Port
    }
    Invoke-Step 'Demo 3: break off by one (Delphi)' {
        & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'demo-break-off-by-one-bug.ps1')
    }
    Invoke-Step 'Demo 4: full stock for every line (C#)' {
        & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'demo-full-stock-per-line-bug.ps1') -Port $Demo4Port
    }
    Invoke-Step 'Demo 5: credit checked against the whole order (Rust)' {
        & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'demo-whole-order-credit-bug.ps1') -Port $Demo5Port
    }
    Invoke-Step 'Demo 6: a reduction judged on quantities only (Delphi)' {
        & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'demo-quantities-only-reduction-bug.ps1')
    }
    Invoke-Step 'Demo 7: a held order saved anyway (C#)' {
        & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'demo-held-order-saved-bug.ps1') -Port $Demo7Port
    }
    Invoke-Step 'Demo 8: an order counted against its own amendment (Rust)' {
        & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'demo-own-order-counted-bug.ps1') -Port $Demo8Port
    }
    Invoke-Step 'Demo 9: a preview saves the amendment (Delphi)' {
        & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'demo-preview-saves-bug.ps1')
    }
    Invoke-Step 'Demo 10: orders listed by number, not by date (C#)' {
        & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'demo-listed-by-number-bug.ps1') -Port $Demo10Port
    }
    Invoke-Step 'Demo 11: a dispatched order still counts as open (Rust)' {
        & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'demo-dispatched-still-open-bug.ps1') -Port $Demo11Port
    }
    $exitCode = 0
}
catch {
    Write-Host "check-all failed: $($_.Exception.Message)"
}
finally {
    foreach ($p in $started) {
        Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
        $null = $p.WaitForExit(10000)
    }
    Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue
}
exit $exitCode

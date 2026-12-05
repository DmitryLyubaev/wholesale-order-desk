#requires -Version 7
<#
Failure demonstration: copies the Rust crate to a scratch folder, removes the leaving-out of dispatched
orders from the open-order figures (the shared NOT_DISPATCHED condition), so a dispatched order counts
twice, as an invoice and as an open order, runs the shared cases and scenarios against that copy (with
its own scratch order database) and checks that exactly the expected 21 fields in 6 steps fail
(spec/demo-dispatched-still-open-expected.json). The headline is OS-31.3. The repository itself is never
modified.
#>
[CmdletBinding()]
param([int]$Port = 5192)
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$scratch = Join-Path ([IO.Path]::GetTempPath()) ("wod-demo11-{0}" -f [guid]::NewGuid().ToString('N'))
$resultFile = Join-Path ([IO.Path]::GetTempPath()) ("wod-demo11-{0}.json" -f [guid]::NewGuid().ToString('N'))
$api = $null
$exitCode = 1

try {
    # 1. Copy rust/ without build output, then plant the bug on the one NOT_DISPATCHED line.
    New-Item -ItemType Directory -Path $scratch | Out-Null
    $copy = Join-Path $scratch 'rust'
    $null = robocopy (Join-Path $repoRoot 'rust') $copy /E /XD target /NFL /NDL /NJH /NJS /NP
    if ($LASTEXITCODE -ge 8) { throw "robocopy failed with exit code $LASTEXITCODE" }

    $orders = Join-Path $copy 'src/orders.rs'
    $original = 'const NOT_DISPATCHED: &str = " AND order_id NOT IN (SELECT order_id FROM dispatched_orders)";'
    $text = [IO.File]::ReadAllText($orders)
    $count = ([regex]::Matches($text, [regex]::Escape($original))).Count
    if ($count -ne 1) { throw "Expected exactly one occurrence of '$original' in orders.rs, found $count" }
    $text = $text.Replace($original, 'const NOT_DISPATCHED: &str = "";')
    [IO.File]::WriteAllText($orders, $text, (New-Object Text.UTF8Encoding($false)))

    # 2. Build (target folder inside the scratch copy) and start the modified API on the demo port.
    $inUse = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue
    if ($inUse) { throw "Port $Port is already in use" }
    $env:CARGO_TARGET_DIR = Join-Path $copy 'target'
    & cargo build --locked --manifest-path (Join-Path $copy 'Cargo.toml') 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Building the modified copy failed' }
    $exe = Get-Item -LiteralPath (Join-Path $env:CARGO_TARGET_DIR 'debug/wholesale_order_desk.exe') -ErrorAction SilentlyContinue
    if (-not $exe) { throw 'The modified build produced no executable' }
    $url = "http://localhost:$Port"
    $api = Start-Process $exe.FullName -PassThru -WindowStyle Hidden -ArgumentList @(
        '--port', "$Port",
        '--data', "`"$(Join-Path $repoRoot 'data/customers.json')`"",
        '--web', "`"$(Join-Path $repoRoot 'web')`"",
        '--db', "`"$(Join-Path $scratch 'orders.db')`"",
        '--allow-reset')

    # 3. Run the shared cases and scenarios against it.
    $lines = & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'check.ps1') -Target rust `
        -RustUrl $url -WaitSeconds 180 -ResultJson $resultFile 6>&1 | ForEach-Object { "$_" }
    # 4. Headline steps first.
    $lines | Where-Object { $_ -like 'FAIL rust OS-31.*' } | ForEach-Object { Write-Host $_ }
    $lines | Where-Object { $_ -notlike 'FAIL rust OS-31.*' } | ForEach-Object { Write-Host $_ }

    if (-not (Test-Path -LiteralPath $resultFile)) { throw 'check.ps1 wrote no result file' }
    $expectedFile = Join-Path $repoRoot 'spec/demo-dispatched-still-open-expected.json'
    $key = { param($f) "{0} {1} {2}" -f $f.target, $f.case, $f.field }
    $expectedFailures = @((Get-Content -LiteralPath $expectedFile -Raw | ConvertFrom-Json).failures)
    $expected = @($expectedFailures | ForEach-Object { & $key $_ })
    $actual = @((Get-Content -LiteralPath $resultFile -Raw | ConvertFrom-Json).failures | ForEach-Object { & $key $_ })
    $expectedSteps = @($expectedFailures | ForEach-Object { $_.case } | Sort-Object -Unique)
    $missing = @($expected | Where-Object { $_ -notin $actual })
    $extra = @($actual | Where-Object { $_ -notin $expected })

    if ($missing.Count -eq 0 -and $extra.Count -eq 0) {
        Write-Host "Demo passed: exactly the expected $(@($expectedSteps).Count) steps failed"
        $exitCode = 0
    } else {
        Write-Host 'Demo FAILED: the failing set differs from spec/demo-dispatched-still-open-expected.json'
        $missing | ForEach-Object { Write-Host "  expected to fail but did not: $_" }
        $extra | ForEach-Object { Write-Host "  failed unexpectedly: $_" }
    }
}
catch {
    Write-Host "Demo error: $($_.Exception.Message)"
}
finally {
    if ($api) { Stop-Process -Id $api.Id -Force -ErrorAction SilentlyContinue; $null = $api.WaitForExit(10000) }
    Remove-Item Env:CARGO_TARGET_DIR -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $resultFile -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue
}
exit $exitCode

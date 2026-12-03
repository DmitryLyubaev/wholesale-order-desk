#requires -Version 7
<#
Failure demonstration: copies the Rust crate to a scratch folder, makes the allocation sort
newest-first, runs the shared cases against that copy and checks that exactly the expected cases
fail (spec/demo-newest-first-expected.json). The repository itself is never modified.
#>
[CmdletBinding()]
param([int]$Port = 5198)
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$scratch = Join-Path ([IO.Path]::GetTempPath()) ("wod-demo2-{0}" -f [guid]::NewGuid().ToString('N'))
$resultFile = Join-Path ([IO.Path]::GetTempPath()) ("wod-demo2-{0}.json" -f [guid]::NewGuid().ToString('N'))
$api = $null
$exitCode = 1

try {
    # 1. Copy rust/ without build output, then plant the bug on the one allocation sort line.
    New-Item -ItemType Directory -Path $scratch | Out-Null
    $copy = Join-Path $scratch 'rust'
    $null = robocopy (Join-Path $repoRoot 'rust') $copy /E /XD target /NFL /NDL /NJH /NJS /NP
    if ($LASTEXITCODE -ge 8) { throw "robocopy failed with exit code $LASTEXITCODE" }

    $overdue = Join-Path $copy 'src/overdue.rs'
    $original = 'open.sort_by(|a, b| (day_number(&a.due_date), &a.id).cmp(&(day_number(&b.due_date), &b.id)));'
    $text = [IO.File]::ReadAllText($overdue)
    $count = ([regex]::Matches($text, [regex]::Escape($original))).Count
    if ($count -ne 1) { throw "Expected exactly one occurrence of the allocation sort line in overdue.rs, found $count" }
    $text = $text.Replace($original, 'open.sort_by(|a, b| (day_number(&b.due_date), &b.id).cmp(&(day_number(&a.due_date), &a.id)));')
    [IO.File]::WriteAllText($overdue, $text, (New-Object Text.UTF8Encoding($false)))

    # 2. Build (target folder inside the scratch copy) and start the modified API on the demo port.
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

    # 3. Run the shared cases against it.
    $lines = & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'check.ps1') -Target rust `
        -RustUrl $url -WaitSeconds 180 -ResultJson $resultFile 6>&1 | ForEach-Object { "$_" }
    # 4. Headline case first.
    $lines | Where-Object { $_ -like 'FAIL rust CC-22 *' } | ForEach-Object { Write-Host $_ }
    $lines | Where-Object { $_ -notlike 'FAIL rust CC-22 *' } | ForEach-Object { Write-Host $_ }

    if (-not (Test-Path -LiteralPath $resultFile)) { throw 'check.ps1 wrote no result file' }
    $expectedFile = Join-Path $repoRoot 'spec/demo-newest-first-expected.json'
    $key = { param($f) "{0} {1} {2}" -f $f.target, $f.case, $f.field }
    $expectedFailures = @((Get-Content -LiteralPath $expectedFile -Raw | ConvertFrom-Json).failures)
    $expected = @($expectedFailures | ForEach-Object { & $key $_ })
    $actual = @((Get-Content -LiteralPath $resultFile -Raw | ConvertFrom-Json).failures | ForEach-Object { & $key $_ })
    $expectedCases = @($expectedFailures | ForEach-Object { $_.case } | Sort-Object -Unique)
    $missing = @($expected | Where-Object { $_ -notin $actual })
    $extra = @($actual | Where-Object { $_ -notin $expected })

    if ($missing.Count -eq 0 -and $extra.Count -eq 0) {
        Write-Host "Demo passed: exactly the expected $(@($expectedCases).Count) cases failed"
        $exitCode = 0
    } else {
        Write-Host 'Demo FAILED: the failing set differs from spec/demo-newest-first-expected.json'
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

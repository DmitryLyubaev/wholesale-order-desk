#requires -Version 7
<#
Failure demonstration: copies the C# solution to a scratch folder, makes the saved-orders list sort
by order number only (ignoring the order date), runs the shared cases and scenarios against that copy
(with its own scratch order database) and checks that exactly the expected fields fail
(spec/demo-listed-by-number-expected.json: 10 fields in 1 step, headline OS-28, the list step).
The repository itself is never modified.
#>
[CmdletBinding()]
param([int]$Port = 5193, [string]$ExpectedPath)
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
if (-not $ExpectedPath) { $ExpectedPath = Join-Path $repoRoot 'spec/demo-listed-by-number-expected.json' }
$scratch = Join-Path ([IO.Path]::GetTempPath()) ("wod-demo-{0}" -f [guid]::NewGuid().ToString('N'))
$resultFile = Join-Path ([IO.Path]::GetTempPath()) ("wod-demo-{0}.json" -f [guid]::NewGuid().ToString('N'))
$api = $null
$exitCode = 1

try {
    # 1. Copy csharp/ without build output, then plant the bug on the one list-ordering line.
    New-Item -ItemType Directory -Path $scratch | Out-Null
    $copy = Join-Path $scratch 'csharp'
    $null = robocopy (Join-Path $repoRoot 'csharp') $copy /E /XD bin obj /NFL /NDL /NJH /NJS /NP
    if ($LASTEXITCODE -ge 8) { throw "robocopy failed with exit code $LASTEXITCODE" }

    $store = Join-Path $copy 'src/WholesaleOrderDesk.Api/OrderStore.cs'
    $original = '" ORDER BY o.order_date IS NULL, o.order_date DESC, o.order_id DESC, l.line_no"'
    $text = [IO.File]::ReadAllText($store)
    $count = ([regex]::Matches($text, [regex]::Escape($original))).Count
    if ($count -ne 1) { throw "Expected exactly one occurrence of '$original' in OrderStore.cs, found $count" }
    $text = $text.Replace($original, '" ORDER BY o.order_id DESC, l.line_no"')
    [IO.File]::WriteAllText($store, $text, (New-Object Text.UTF8Encoding($false)))

    # 2. Build and start the modified API on the demo port, with a scratch order database.
    $project = Join-Path $copy 'src/WholesaleOrderDesk.Api/WholesaleOrderDesk.Api.csproj'
    $outDir = Join-Path $scratch 'out'
    & dotnet build $project -c Release -o $outDir --nologo -v q | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Building the modified copy failed" }
    $url = "http://localhost:$Port"
    $api = Start-Process dotnet -PassThru -WindowStyle Hidden -ArgumentList @(
        "`"$(Join-Path $outDir 'WholesaleOrderDesk.Api.dll')`"",
        '--urls', $url,
        '--data', "`"$(Join-Path $repoRoot 'data/customers.json')`"",
        '--web', "`"$(Join-Path $repoRoot 'web')`"",
        '--db', "`"$(Join-Path $scratch 'orders.db')`"",
        '--allow-reset')

    # 3. Run the shared cases and scenarios against it.
    $lines = & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'check.ps1') -Target csharp `
        -CSharpUrl $url -WaitSeconds 90 -ResultJson $resultFile 6>&1 | ForEach-Object { "$_" }
    # 4. Headline steps first.
    $lines | Where-Object { $_ -like 'FAIL csharp OS-28.*' } | ForEach-Object { Write-Host $_ }
    $lines | Where-Object { $_ -notlike 'FAIL csharp OS-28.*' } | ForEach-Object { Write-Host $_ }

    if (-not (Test-Path -LiteralPath $resultFile)) { throw 'check.ps1 wrote no result file' }
    $key = { param($f) "{0} {1} {2}" -f $f.target, $f.case, $f.field }
    $expectedFailures = @((Get-Content -LiteralPath $ExpectedPath -Raw | ConvertFrom-Json).failures)
    $expected = @($expectedFailures | ForEach-Object { & $key $_ })
    $actual = @((Get-Content -LiteralPath $resultFile -Raw | ConvertFrom-Json).failures | ForEach-Object { & $key $_ })
    $expectedSteps = @($expectedFailures | ForEach-Object { $_.case } | Sort-Object -Unique)
    $missing = @($expected | Where-Object { $_ -notin $actual })
    $extra = @($actual | Where-Object { $_ -notin $expected })

    if ($missing.Count -eq 0 -and $extra.Count -eq 0) {
        Write-Host "Demo passed: exactly the expected $($expectedSteps.Count) steps failed"
        $exitCode = 0
    } else {
        Write-Host "Demo FAILED: the failing set differs from $ExpectedPath"
        $missing | ForEach-Object { Write-Host "  expected to fail but did not: $_" }
        $extra | ForEach-Object { Write-Host "  failed unexpectedly: $_" }
    }
}
catch {
    Write-Host "Demo error: $($_.Exception.Message)"
}
finally {
    if ($api) { Stop-Process -Id $api.Id -Force -ErrorAction SilentlyContinue; $null = $api.WaitForExit(10000) }
    Remove-Item -LiteralPath $resultFile -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue
}
exit $exitCode

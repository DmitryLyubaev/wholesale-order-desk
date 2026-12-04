#requires -Version 7
<#
Failure demonstration: copies the C# solution to a scratch folder, makes the stock rules allocate every
order line from the product's full stock instead of what earlier lines left, runs the shared cases
against that copy and checks that exactly the expected cases fail
(spec/demo-full-stock-per-line-expected.json). The repository itself is never modified.
#>
[CmdletBinding()]
param([int]$Port = 5197)
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$scratch = Join-Path ([IO.Path]::GetTempPath()) ("wod-demo-{0}" -f [guid]::NewGuid().ToString('N'))
$resultFile = Join-Path ([IO.Path]::GetTempPath()) ("wod-demo-{0}.json" -f [guid]::NewGuid().ToString('N'))
$api = $null
$exitCode = 1

try {
    # 1. Copy csharp/ without build output, then plant the bug on the one allocation line.
    New-Item -ItemType Directory -Path $scratch | Out-Null
    $copy = Join-Path $scratch 'csharp'
    $null = robocopy (Join-Path $repoRoot 'csharp') $copy /E /XD bin obj /NFL /NDL /NJH /NJS /NP
    if ($LASTEXITCODE -ge 8) { throw "robocopy failed with exit code $LASTEXITCODE" }

    $rules = Join-Path $copy 'src/WholesaleOrderDesk.Core/StockRules.cs'
    $original = 'Math.Min(line.Quantity, left[line.ProductId])'
    $text = [IO.File]::ReadAllText($rules)
    $count = ([regex]::Matches($text, [regex]::Escape($original))).Count
    if ($count -ne 1) { throw "Expected exactly one occurrence of '$original' in StockRules.cs, found $count" }
    $text = $text.Replace($original, 'Math.Min(line.Quantity, available[line.ProductId])')
    [IO.File]::WriteAllText($rules, $text, (New-Object Text.UTF8Encoding($false)))

    # 2. Build and start the modified API on the demo port.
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

    # 3. Run the shared cases against it.
    $lines = & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'check.ps1') -Target csharp `
        -CSharpUrl $url -WaitSeconds 90 -ResultJson $resultFile 6>&1 | ForEach-Object { "$_" }
    # 4. Headline case first.
    $lines | Where-Object { $_ -like 'FAIL csharp CC-69 *' } | ForEach-Object { Write-Host $_ }
    $lines | Where-Object { $_ -notlike 'FAIL csharp CC-69 *' } | ForEach-Object { Write-Host $_ }

    if (-not (Test-Path -LiteralPath $resultFile)) { throw 'check.ps1 wrote no result file' }
    $key = { param($f) "{0} {1} {2}" -f $f.target, $f.case, $f.field }
    $expectedFailures = @((Get-Content -LiteralPath (Join-Path $repoRoot 'spec/demo-full-stock-per-line-expected.json') -Raw | ConvertFrom-Json).failures)
    $expected = @($expectedFailures | ForEach-Object { & $key $_ })
    $actual = @((Get-Content -LiteralPath $resultFile -Raw | ConvertFrom-Json).failures | ForEach-Object { & $key $_ })
    $expectedCases = @($expectedFailures | ForEach-Object { $_.case } | Sort-Object -Unique)
    $missing = @($expected | Where-Object { $_ -notin $actual })
    $extra = @($actual | Where-Object { $_ -notin $expected })

    if ($missing.Count -eq 0 -and $extra.Count -eq 0) {
        Write-Host "Demo passed: exactly the expected $(@($expectedCases).Count) cases failed"
        $exitCode = 0
    } else {
        Write-Host 'Demo FAILED: the failing set differs from spec/demo-full-stock-per-line-expected.json'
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

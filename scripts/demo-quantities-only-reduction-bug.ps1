#requires -Version 7
<#
Failure demonstration: copies the Delphi sources to a scratch folder, makes the amended check judge a
reduction on quantities alone (the amended total is no longer compared with the original total), builds
the CLI there, runs the shared cases against it and checks that exactly the expected cases fail
(spec/demo-quantities-only-reduction-expected.json). The repository itself is never modified.
#>
[CmdletBinding()]
param([string]$ExpectedPath)
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
if (-not $ExpectedPath) { $ExpectedPath = Join-Path $repoRoot 'spec/demo-quantities-only-reduction-expected.json' }
$scratch = Join-Path ([IO.Path]::GetTempPath()) ("wod-demo-{0}" -f [guid]::NewGuid().ToString('N'))
$resultFile = Join-Path ([IO.Path]::GetTempPath()) ("wod-demo-{0}.json" -f [guid]::NewGuid().ToString('N'))
$exitCode = 1

try {
    # 1. Copy delphi/ without build output, then plant the bug on the one Reduces line.
    New-Item -ItemType Directory -Path $scratch | Out-Null
    $copy = Join-Path $scratch 'delphi'
    $null = robocopy (Join-Path $repoRoot 'delphi') $copy /E /XD bin dcu /NFL /NDL /NJH /NJS /NP
    if ($LASTEXITCODE -ge 8) { throw "robocopy failed with exit code $LASTEXITCODE" }

    $rules = Join-Path $copy 'src/CreditRules.pas'
    $original = 'Reduces := QuantitiesReduce and (Result.OrderTotalCents <= Result.OriginalTotalCents);'
    $text = [IO.File]::ReadAllText($rules)
    $count = ([regex]::Matches($text, [regex]::Escape($original))).Count
    if ($count -ne 1) { throw "Expected exactly one occurrence of '$original' in CreditRules.pas, found $count" }
    $text = $text.Replace($original, 'Reduces := QuantitiesReduce;')
    [IO.File]::WriteAllText($rules, $text, (New-Object Text.UTF8Encoding($false)))

    # 2. Build the modified CLI inside the scratch folder.
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'build-delphi.ps1') -Project cli -Root $scratch | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Building the modified copy failed' }
    $exe = Join-Path $copy 'bin/CreditCheckCli.exe'

    # 3. Run the shared cases against it.
    $lines = & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'check.ps1') -Target delphi `
        -CliPath $exe -ResultJson $resultFile 6>&1 | ForEach-Object { "$_" }
    # 4. Headline case first.
    $lines | Where-Object { $_ -like 'FAIL delphi CC-91 *' } | ForEach-Object { Write-Host $_ }
    $lines | Where-Object { $_ -notlike 'FAIL delphi CC-91 *' } | ForEach-Object { Write-Host $_ }

    if (-not (Test-Path -LiteralPath $resultFile)) { throw 'check.ps1 wrote no result file' }
    $key = { param($f) "{0} {1} {2}" -f $f.target, $f.case, $f.field }
    $expectedFailures = @((Get-Content -LiteralPath $ExpectedPath -Raw | ConvertFrom-Json).failures)
    $expected = @($expectedFailures | ForEach-Object { & $key $_ })
    $actual = @((Get-Content -LiteralPath $resultFile -Raw | ConvertFrom-Json).failures | ForEach-Object { & $key $_ })
    $expectedCases = @($expectedFailures | ForEach-Object { $_.case } | Sort-Object -Unique)
    $missing = @($expected | Where-Object { $_ -notin $actual })
    $extra = @($actual | Where-Object { $_ -notin $expected })

    if ($missing.Count -eq 0 -and $extra.Count -eq 0) {
        Write-Host "Demo passed: exactly the expected $(@($expectedCases).Count) cases failed"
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
    Remove-Item -LiteralPath $resultFile -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue
}
exit $exitCode

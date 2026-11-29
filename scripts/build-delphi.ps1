#requires -Version 7
<#
Builds the Delphi projects with the RAD Studio 10.2 command-line compiler.
Uses --no-config so only the paths passed here are searched (nothing from the IDE).
  -Project app | cli | tests | all   (default all)
  -Root <dir>   folder that contains delphi\ (default: the repository root)
Exes go to delphi\bin, dcus to delphi\dcu. Exits non-zero if dcc32 fails.
#>
param(
    [ValidateSet('app', 'cli', 'tests', 'all')]
    [string]$Project = 'all',
    [string]$Root
)

$ErrorActionPreference = 'Stop'
$root   = if ($Root) { $Root } else { Split-Path -Parent $PSScriptRoot }
$studio = 'C:\Program Files (x86)\Embarcadero\Studio\19.0'
$dcc    = Join-Path $studio 'bin\dcc32.exe'
$lib    = Join-Path $studio 'lib\win32\release'
$dunitx = Join-Path $studio 'source\DUnitX'
$bin    = Join-Path $root 'delphi\bin'
$dcu    = Join-Path $root 'delphi\dcu'
$src    = Join-Path $root 'delphi\src'

if (-not (Test-Path $dcc)) { Write-Error "dcc32 not found at $dcc"; exit 1 }
New-Item -ItemType Directory -Force $bin, $dcu | Out-Null

$projects = [ordered]@{
    app   = 'delphi\WholesaleOrderDesk.dpr'
    cli   = 'delphi\CreditCheckCli.dpr'
    tests = 'delphi\tests\CreditRulesTests.dpr'
}
$selected = if ($Project -eq 'all') { $projects.Keys } else { @($Project) }

foreach ($name in $selected) {
    $dpr = Join-Path $root $projects[$name]
    $unitPath = "$lib;$src"
    if ($name -eq 'tests') { $unitPath += ";$dunitx" }
    $dccArgs = @(
        '--no-config', '-B', '-Q',
        '-NSSystem;Winapi;Vcl;Vcl.Imaging;System.Win;Data',
        "-U$unitPath", "-I$lib", "-R$lib",
        "-E$bin", "-NU$dcu",
        $dpr
    )
    Write-Host "== dcc32 $name ($($projects[$name]))"
    & $dcc @dccArgs
    if ($LASTEXITCODE -ne 0) {
        Write-Host "dcc32 failed for '$name' with exit code $LASTEXITCODE"
        exit $LASTEXITCODE
    }
}
exit 0

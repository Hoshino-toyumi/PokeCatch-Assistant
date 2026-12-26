# Isolated smoke test for Windows PowerShell 5.1; never starts the browser.
$ErrorActionPreference = 'Stop'
$source = Join-Path (Split-Path $PSScriptRoot) 'payload.ps1'
$text = [IO.File]::ReadAllText($source)
$tokens = $null; $errors = $null
$ast = [Management.Automation.Language.Parser]::ParseInput($text, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw ($errors -join "`n") }
# Exercise the exact startup code up to (but never including) temp/GUI setup.
$marker = '$TempDir = Join-Path'
$offset = $text.IndexOf($marker, [StringComparison]::Ordinal)
if ($offset -lt 0) { throw 'Cannot locate safe startup boundary' }
$dir = Join-Path $PSScriptRoot ('run-' + [guid]::NewGuid().ToString('N'))
$data = Join-Path $dir 'PokeCatch-Data'
$oldData = $env:POKECATCH_DATA
$lock = $null
try {
    [void][IO.Directory]::CreateDirectory($data)
    $script = Join-Path $dir 'startup.ps1'
    [IO.File]::WriteAllText($script, $text.Substring(0,$offset) + "`nif (-not `$global:LockStream) { exit 9 }; exit 7", [Text.Encoding]::UTF8)
    $env:POKECATCH_DATA = $dir
    $lock = [IO.File]::Open((Join-Path $data 'instance.lock'), 'CreateNew', 'ReadWrite', 'None')
    1..2 | ForEach-Object {
        & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $script
        if ($LASTEXITCODE -ne 0) { throw "Second launch: exit $LASTEXITCODE" }
    }
    $names = @(Get-ChildItem -LiteralPath $data -Name)
    if ($names.Count -ne 2 -or $names -notcontains 'show.flag' -or $names -notcontains 'instance.lock') { throw ('Unexpected files: ' + $names) }
    $lock.Dispose(); $lock = $null
    & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $script
    if ($LASTEXITCODE -ne 7) { throw 'Released lock was not reclaimed' }
    'PASS: full script parses; repeated launches only request show; a released lock permits a new primary.'
} finally {
    if ($lock) { $lock.Dispose() }
    $env:POKECATCH_DATA = $oldData
    if ((Test-Path -LiteralPath $dir) -and (Resolve-Path -LiteralPath $dir).Path -eq $dir -and (Split-Path $dir) -eq $PSScriptRoot) { Remove-Item -LiteralPath $dir -Recurse -Force }
}

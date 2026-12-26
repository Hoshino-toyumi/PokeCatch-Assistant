# Isolated integration test: build a throwaway launcher embedding a harmless marker script.
param()
$ErrorActionPreference = 'Stop'
$id = 'PokeCatch-launcher-test-' + [guid]::NewGuid().ToString('N')
$tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$work = [IO.Path]::Combine($tempRoot, $id)
$prev = $env:POKECATCH_DATA
try {
    [void][IO.Directory]::CreateDirectory($work)
    $env:POKECATCH_DATA = Join-Path $work 'data %TEST% & (1)'
    $exe = Join-Path $work 'test.exe'
    $stub = Join-Path $work 'test.ps1'
    $data = Join-Path $env:POKECATCH_DATA 'PokeCatch-Data'
    $marker = Join-Path $data 'marker'
    $scriptText = '[IO.File]::WriteAllText((Join-Path $PWD ''marker''), $env:POKECATCH_SELF + [char]10 + $env:POKECATCH_DATA + [char]10 + $PSCommandPath)' + "`r`n"
    [IO.File]::WriteAllText($stub, $scriptText, [Text.UTF8Encoding]::new($false))
    & (Join-Path $PSScriptRoot 'build.ps1') -OutputPath $exe -PayloadPath $stub | Out-Null
    $legacy = Join-Path $work 'PokeCatch-Data'
    [void][IO.Directory]::CreateDirectory($legacy)
    [IO.File]::WriteAllText((Join-Path $legacy 'test-legacy'), 'legacy')
    # Stale (unlocked) file must not suppress a cold start.
    [void][IO.Directory]::CreateDirectory($data)
    [IO.File]::WriteAllText((Join-Path $data 'instance.lock'), '')
    $start = [Diagnostics.ProcessStartInfo]::new($exe)
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $p = [Diagnostics.Process]::Start($start)
    if (!$p.WaitForExit(15000) -or $p.ExitCode -ne 0) { throw 'Cold startup failed.' }
    $deadline = [datetime]::UtcNow.AddSeconds(15)
    while (!(Test-Path -LiteralPath $marker) -and [datetime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 100 }
    $app = Join-Path $data 'app.ps1'
    if ([IO.File]::ReadAllText($marker) -cne ($exe + [char]10 + $env:POKECATCH_DATA + [char]10 + $app)) { throw 'Script path or data environment mismatch.' }
    if ([IO.File]::ReadAllText((Join-Path $data 'test-legacy')) -ne 'legacy') { throw 'Legacy file was not preserved.' }
    $bytes = [IO.File]::ReadAllBytes($app)
    if ([BitConverter]::ToString($bytes, 0, 3) -ne 'EF-BB-BF' -or [IO.File]::ReadAllText($app) -cne $scriptText) { throw 'Incorrect deployed encoding/content.' }
    # Under a held service lock, no second child, extraction, or console log is needed.
    $lock = [IO.File]::Open((Join-Path $data 'instance.lock'), 'Open', 'ReadWrite', 'None')
    try {
        $before = [IO.File]::GetLastWriteTimeUtc($marker)
        $procs = 1..4 | ForEach-Object { [Diagnostics.Process]::Start($start) }
        foreach ($p in $procs) { if (!$p.WaitForExit(15000) -or $p.ExitCode -ne 0) { throw 'Repeated launch failed.' } }
        if (!(Test-Path -LiteralPath (Join-Path $data 'show.flag')) -or [IO.File]::GetLastWriteTimeUtc($marker) -ne $before) { throw 'Wake-only launch failed.' }
        if (@(Get-ChildItem -LiteralPath (Join-Path $data 'Logs') -Filter 'console_*.log').Count -ne 1) { throw 'Unexpected console log count.' }
    } finally { $lock.Dispose() }
    Write-Output 'PASS: cold launch, legacy data, UTF-8 BOM, environment, stale lock, concurrent wake-only launches.'
} finally {
    $env:POKECATCH_DATA = $prev
    if ([IO.Path]::GetFullPath($work) -eq [IO.Path]::Combine($tempRoot, $id) -and (Test-Path -LiteralPath $work)) {
        Remove-Item -LiteralPath $work -Recurse -Force
    }
}

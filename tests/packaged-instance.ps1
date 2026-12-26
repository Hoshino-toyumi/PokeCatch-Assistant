param([Parameter(Mandatory=$true)][string]$Exe)
# Verify an actual packaged EXE against a simulated, already-running instance.
# No game profile, browser, or interactive desktop is needed.
$ErrorActionPreference = 'Stop'
$Exe = (Resolve-Path -LiteralPath $Exe).Path
$dir = Join-Path $PSScriptRoot ('exe-test-' + [guid]::NewGuid().ToString('N'))
$data = Join-Path $dir 'PokeCatch-Data'
$lock = $null
try {
    [void][IO.Directory]::CreateDirectory($data)
    $lock = [IO.File]::Open((Join-Path $data 'instance.lock'), 'CreateNew', 'ReadWrite', 'None')
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $Exe; $psi.UseShellExecute = $false
    $psi.WorkingDirectory = $dir
    $psi.EnvironmentVariables['POKECATCH_DATA'] = $dir
    for ($i=0; $i -lt 2; $i++) {
        $show = Join-Path $data 'show.flag'
        if ([IO.File]::Exists($show)) { [IO.File]::Delete($show) }
        $p = [Diagnostics.Process]::Start($psi)
        try {
            if (-not $p.WaitForExit(10000) -or $p.ExitCode -ne 0) { throw 'Launcher did not exit successfully' }
            $clock = [Diagnostics.Stopwatch]::StartNew()
            while (-not [IO.File]::Exists($show) -and $clock.ElapsedMilliseconds -lt 8000) { Start-Sleep -Milliseconds 40 }
            if (-not [IO.File]::Exists($show)) { throw 'Launcher did not request show' }
        } finally { $p.Dispose() }
    }
    foreach ($unexpected in @('upgrade.flag','quit.flag','Kernel','config.json','BrowserProfile')) {
        if (Test-Path -LiteralPath (Join-Path $data $unexpected)) { throw "Unexpected launcher side effect: $unexpected" }
    }
    'PASS: launching the packaged EXE twice while the lock was held only requested activation (no takeover or browser setup).'
} finally {
    if ($lock) { $lock.Dispose() }
    if ((Test-Path -LiteralPath $dir) -and (Resolve-Path -LiteralPath $dir).Path -eq $dir -and (Split-Path $dir) -eq $PSScriptRoot) { Remove-Item -LiteralPath $dir -Recurse -Force }
}

# Windows PowerShell, WinForms. No real tray icon, browser, profile or registry use.
$ErrorActionPreference = 'Stop'
$source = [IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\payload.ps1'), [Text.Encoding]::UTF8)
$tokens = $null; $errors = $null
$ast = [Management.Automation.Language.Parser]::ParseInput($source, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw ($errors -join [Environment]::NewLine) }
foreach ($name in 'Copy-FileShared','Copy-TreeShared','Prune-Backups','Invoke-Backup','Write-Log','Start-TrayMaintenance','Complete-TrayMaintenance','Invoke-TrayTick') {
    $fn = $ast.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name }, $true)
    if (-not $fn) { throw "Function not found: $name" }
    . ([scriptblock]::Create($fn.Extent.Text))
}

$root = Join-Path $PSScriptRoot ('tray-test-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($root)
$probe = $null
try {
    $BackupDir = Join-Path $root 'backups'; $global:ActiveProfile = Join-Path $root 'profile'
    $LogDir = $root; $LogPath = Join-Path $root 'test.log'
    $cfg = @{ Url = 'about:blank'; BackupKeep = 2; HotkeyEnabled = $false }
    $BackupItems = @('Preferences')
    [void][IO.Directory]::CreateDirectory($BackupDir)
    [void][IO.Directory]::CreateDirectory($global:ActiveProfile)
    $data = [byte[]](0, 1, 128, 255)
    [IO.File]::WriteAllBytes((Join-Path $global:ActiveProfile 'Preferences'), $data)
    Start-TrayMaintenance Backup
    if (-not $script:Maintenance) { throw 'Backup worker did not start' }
    Complete-TrayMaintenance -Wait
    $files = @(Get-ChildItem -LiteralPath $BackupDir -Recurse -Filter Preferences -File)
    if ($files.Count -ne 1 -or [Convert]::ToBase64String([IO.File]::ReadAllBytes($files[0].FullName)) -ne [Convert]::ToBase64String($data)) { throw 'Snapshot contents differ' }
    Write-Output 'PASS: isolated background backup copied the fixture exactly'

    # Keep the mock running until the test observes at least three production ticks.
    # Bound its wait so a regression cannot leave the worker alive indefinitely.
    function Invoke-Backup {
        param($cfg,[switch]$Quiet)
        $wait = [Diagnostics.Stopwatch]::StartNew()
        while (-not [IO.File]::Exists((Join-Path $BackupDir 'release')) -and $wait.ElapsedMilliseconds -lt 5000) { Start-Sleep -Milliseconds 20 }
        'test snapshot'
    }
    Add-Type -AssemblyName System.Windows.Forms
    $global:AppHwnd = [IntPtr]::Zero; $global:TickCount = 0
    $global:WantBackup = $true; $global:WantExit = $false
    $script:InitialHideAt = [DateTime]::MaxValue; $script:NextBackup = [DateTime]::MaxValue
    $script:PromoteDue = $false; $script:Responsive = $false
    $QuitFlag = $ShowFlag = $ToggleFlag = $BackupFlag = $ResetSizeFlag = $UpgradeFlag = $SetUrlFlag = Join-Path $root 'unused.flag'

    # Extract the real timer setup and Run()/finally block, never the main script.
    $stats = @($ast.EndBlock.Statements); $start = -1; $end = -1
    for ($i = 0; $i -lt $stats.Count; $i++) {
        if ($stats[$i].Extent.Text -eq '$tick = New-Object System.Windows.Forms.Timer') { $start = $i }
        if ($start -ge 0 -and $stats[$i] -is [Management.Automation.Language.TryStatementAst] -and $stats[$i].Extent.Text.Contains('[System.Windows.Forms.Application]::Run()')) { $end = $i; break }
    }
    if ($start -lt 0 -or $end -lt $start) { throw 'Could not isolate production message loop' }
    $loop = ($stats[$start..$end] | ForEach-Object { $_.Extent.Text }) -join [Environment]::NewLine
    $probe = New-Object System.Windows.Forms.Timer
    $probe.Interval = 30
    $elapsed = [Diagnostics.Stopwatch]::StartNew()
    $probe.add_Tick({
        if ($global:TickCount -ge 3 -or $elapsed.ElapsedMilliseconds -gt 5500) {
            $script:Responsive = $global:TickCount -ge 3 -and $script:Maintenance -and -not $script:Maintenance.Async.IsCompleted
            [IO.File]::WriteAllText((Join-Path $BackupDir 'release'), '1')
            $global:WantExit = $true
            $probe.Stop()
            if ($elapsed.ElapsedMilliseconds -gt 5500) { [System.Windows.Forms.Application]::ExitThread() }
        }
    })
    $probe.Start()
    . ([scriptblock]::Create($loop))
    if (-not $script:Responsive -or $script:Maintenance) { throw 'Message loop stalled or worker not drained' }
    Write-Output ('PASS: ' + $global:TickCount + ' production ticks while backup was pending; worker drained')
} finally {
    if ($probe) { $probe.Stop(); $probe.Dispose() }
    Complete-TrayMaintenance -Wait
    $resolved = (Resolve-Path -LiteralPath $root).Path
    if ([IO.Path]::GetDirectoryName($resolved) -eq $PSScriptRoot -and [IO.Path]::GetFileName($resolved) -match '^tray-test-[0-9a-f]{32}$') {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}

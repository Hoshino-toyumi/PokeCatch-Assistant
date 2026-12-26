param([string]$OutputPath, [string]$PayloadPath = (Join-Path $PSScriptRoot 'payload.ps1'))
$ErrorActionPreference = 'Stop'
if (-not $OutputPath) { $OutputPath = Join-Path $PSScriptRoot ('PokeCatch' + [char]0x6302 + [char]0x673a + '.exe') }
$OutputPath = [IO.Path]::GetFullPath($OutputPath)
$PayloadPath = (Resolve-Path -LiteralPath $PayloadPath).Path
$compiler = Join-Path $env:SystemRoot 'Microsoft.NET\Framework\v4.0.30319\csc.exe'
if (-not (Test-Path -LiteralPath $compiler)) { throw 'Install Windows .NET Framework 4.x to build the launcher.' }
& $compiler /nologo /target:winexe /platform:anycpu /optimize+ /codepage:65001 /reference:System.Windows.Forms.dll "/out:$OutputPath" "/win32icon:$PSScriptRoot\app.ico" "/win32manifest:$PSScriptRoot\app.manifest" "/resource:$PayloadPath,payload.ps1" "$PSScriptRoot\Launcher.cs"
if ($LASTEXITCODE -ne 0) { throw "csc failed: $LASTEXITCODE" }
Get-Item -LiteralPath $OutputPath

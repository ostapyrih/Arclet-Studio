# Install like a new user, run a game, install again, uninstall.
$ErrorActionPreference = 'Stop'
$setup = (Get-ChildItem $PSScriptRoot/../dist/ArcletStudio-Setup-*.exe).FullName
$app = "$env:RUNNER_TEMP\Студія тест"
$env:ARCLET_HOME = "$env:RUNNER_TEMP\Дані Arclet"
$env:TEMP = $env:TMP = "$env:RUNNER_TEMP\Тимчасове"
$null = New-Item -ItemType Directory $env:TEMP
# No compiler, Python or MSYS2 of the runner may help.
$env:PATH = "$env:SystemRoot\System32;$env:SystemRoot"
$env:CXX = $env:CC = $null
function Run($file, $arguments, $seconds) {
  $p = Start-Process $file -ArgumentList $arguments -PassThru -RedirectStandardError "$env:RUNNER_TEMP\err.txt"
  $null = $p.Handle
  if (!$p.WaitForExit($seconds * 1000)) { $p.Kill(); throw "$file $arguments timed out" }
  if ($p.ExitCode) { Get-Content "$env:RUNNER_TEMP\err.txt"; throw "$file $arguments exited with $($p.ExitCode)" }
}
$silent = "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /DIR=`"$app`""
Run $setup $silent 600
Run "$app\ArcletStudio.exe" '--smoke-core' 60
Run "$app\ArcletStudio.exe" '--smoke-windows' 130
Run "$app\ArcletStudio.exe" '--smoke-game' 320
Set-Content "$app\core\stale.txt" x
Run $setup $silent 600
if (Test-Path "$app\core\stale.txt") { throw 'Files of the old version stayed' }
Run "$app\ArcletStudio.exe" '--smoke-core' 60
if (!(Test-Path "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Arclet Studio.lnk")) { throw 'No Start menu shortcut' }
Run "$app\unins000.exe" '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART' 120
foreach ($i in 1..20) { if (!(Test-Path $app)) { break }; Start-Sleep 1 }
if (Test-Path $app) { Get-ChildItem $app -Recurse | Select-Object -First 20 FullName; throw 'Uninstall left files' }

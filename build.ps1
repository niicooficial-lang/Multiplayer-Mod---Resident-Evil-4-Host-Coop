# Builds RE4Coop-v73.exe (Multiplayer Mod - Resident Evil 4, version 1.0.2) from this folder.
# Needs only Windows with .NET Framework 4.x (csc.exe ships with Windows) and REFramework's dinput8.dll
# in third_party\REFramework\ (see README.md).
#
# Usage (PowerShell, in this folder):
#   powershell -ExecutionPolicy Bypass -File .\build.ps1
param([string]$Out = "dist\RE4Coop-v73.exe")

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
Set-Location $root

$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path $csc)) { $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe' }
if (-not (Test-Path $csc)) { throw "csc.exe not found. Install or enable .NET Framework 4.x." }

$dll = Join-Path $root 'third_party\REFramework\dinput8.dll'
if (-not (Test-Path $dll)) { throw "Missing $dll. Download REFramework for RE4 and copy its dinput8.dll there (see README.md)." }

# Lua scripts embedded in the exe. The exe writes them to <game>\reframework\autorun when it starts.
$scripts = @(
  'posicao.lua', 'coop_clone3.lua', 'coop_inimigos.lua', 'coop_spawns.lua', 'coop_flags.lua',
  'coop_menu.lua', 'coop_itens.lua', 'coop_portas.lua', 'coop_som.lua', 'coop_granadas.lua',
  'coop_placa.lua', 'coop_puxar.lua', 'coop_armadilhas.lua', 'coop_animais.lua', 'coop_troca.lua',
  'coop_voo.lua'
)

$outPath = Join-Path $root $Out
New-Item -ItemType Directory -Force (Split-Path $outPath) | Out-Null

$a = @('/nologo', '/optimize+', "/out:$outPath", '/r:System.Windows.Forms.dll',
       (Join-Path $root 'src\RE4Coop.cs'), (Join-Path $root 'src\Receptor.cs'))
$a += "/resource:$dll,dinput8.dll"
foreach ($s in $scripts) {
  $p = Join-Path $root "scripts\$s"
  if (-not (Test-Path $p)) { throw "Missing script: $p" }
  $a += "/resource:$p,$s"
}

& $csc @a
if ($LASTEXITCODE -ne 0) { throw "csc failed with exit code $LASTEXITCODE" }
Write-Host "Built: $outPath"

# Builds RE4Coop-v80.exe (Multiplayer Mod - Resident Evil 4, version 1.0.9) from this folder.
# Needs only Windows with .NET Framework 4.x (csc.exe ships with Windows) and REFramework's dinput8.dll
# in third_party\REFramework\ (see README.md).
#
# Usage (PowerShell, in this folder):
#   powershell -ExecutionPolicy Bypass -File .\build.ps1
param([string]$Out = "dist\RE4Coop-v80.exe")

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
Set-Location $root

$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path $csc)) { $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe' }
if (-not (Test-Path $csc)) { throw "csc.exe not found. Install or enable .NET Framework 4.x." }

$dll = Join-Path $root 'third_party\REFramework\dinput8.dll'
if (-not (Test-Path $dll)) { throw "Missing $dll. Download REFramework for RE4 and copy its dinput8.dll there (see README.md)." }

# correcao auditoria: valida o hash da DLL embutida (o README publica o SHA-256 da build oficial v1.5.9.1)
$shaEsperado = '605F8AC29AAE51686626062502355369E9801D6A8DC1637775EF0DAEE369A4BF'
$shaReal = (Get-FileHash $dll -Algorithm SHA256).Hash
if ($shaReal -ne $shaEsperado) { throw "dinput8.dll SHA-256 mismatch: esperado $shaEsperado, obtido $shaReal. Use o RE4.zip oficial do REFramework (praydog)." }

# Lua scripts embedded in the exe. The exe writes them to <game>\reframework\autorun when it starts.
$scripts = @(
  'posicao.lua', 'coop_clone3.lua', 'coop_inimigos.lua', 'coop_spawns.lua', 'coop_flags.lua',
  'coop_menu.lua', 'coop_itens.lua', 'coop_portas.lua', 'coop_som.lua', 'coop_granadas.lua',
  'coop_placa.lua', 'coop_puxar.lua', 'coop_armadilhas.lua', 'coop_animais.lua', 'coop_troca.lua',
  'coop_voo.lua'
)

# correcao auditoria: garante que toda DLL/scripts batem com o instalador (evita NRE em runtime)
$recursoRefs = [regex]::Matches((Get-Content (Join-Path $root 'src\RE4Coop.cs') -Raw), 'Recurso\("([^"]+)"\)') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
$faltando = $recursoRefs | Where-Object { $_ -ne 'dinput8.dll' -and $_ -notin $scripts }
if ($faltando) { throw "RE4Coop.cs referencia Recurso() fora da lista de scripts: $($faltando -join ', ')" }
$fantasma = $scripts | Where-Object { $_ -notin $recursoRefs }
if ($fantasma) { throw "Lista de scripts sem Recurso() no instalador: $($fantasma -join ', ')" }

$outPath = Join-Path $root $Out
New-Item -ItemType Directory -Force (Split-Path $outPath) | Out-Null

$a = @('/nologo', '/optimize+', "/out:$outPath", '/r:System.Windows.Forms.dll',
       (Join-Path $root 'src\RE4Coop.cs'), (Join-Path $root 'src\Receptor.cs'))
$a += "/resource:$dll,dinput8.dll"
foreach ($s in $scripts) {
  $p = Join-Path $root "scripts\$s"
  if (-not (Test-Path $p)) { throw "Missing script: $p" }
  if ((Get-Item $p).Length -eq 0) { throw "Empty script: $p" }
  $a += "/resource:$p,$s"
}

& $csc @a
if ($LASTEXITCODE -ne 0) { throw "csc failed with exit code $LASTEXITCODE" }
Write-Host "Built: $outPath"

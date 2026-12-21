# Tabulka ocekavanych hodnot WN8 z tomato.gg: prida k tankum jejich ID (pres Wargaming) a ulozi data\wn8-tomato.json
param([string]$Vstup = 'wn8-tomato-raw.json')
. "$PSScriptRoot\odchody.ps1"

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$ErrorActionPreference = 'Stop'
$script:Klic = (Read-Nastaveni (Join-Path $Slozka 'nastaveni.txt')).klic
$syrova = Get-Content -LiteralPath (Join-Path $Slozka $Vstup) -Raw -Encoding UTF8 | ConvertFrom-Json
$vozidla = Get-Api 'wot/encyclopedia/vehicles' @{ fields = 'tank_id,tag' }
$podleTagu = @{}
foreach ($v in $vozidla.PSObject.Properties) { if ($v.Value.tag) { $podleTagu["$($v.Value.tag)"] = [int]$v.Value.tank_id } }

$data = New-Object Collections.Generic.List[object]
$nenalezeno = @()
foreach ($t in $syrova) {
    $id = $podleTagu["$($t.tag)"]
    if (-not $id) { $nenalezeno += $t.tag; continue }
    $data.Add([pscustomobject]@{ IDNum = $id; expDamage = $t.expDamage; expFrag = $t.expFrag; expSpot = $t.expSpot; expDef = $t.expDef; expWinRate = $t.expWinRate })
}
Write-Host "Tanků z tomato.gg: $($syrova.Count), přiřazeno k ID: $($data.Count), bez ID: $($nenalezeno.Count) $(($nenalezeno | Select-Object -First 8) -join ' ')"
if ($data.Count -lt 500) { throw 'Přiřazeno příliš málo tanků, tabulku neukládám.' }
$dataDir = Join-Path $Slozka 'data'
New-Item -ItemType Directory -Force $dataDir | Out-Null
$json = ConvertTo-Json -Depth 4 -Compress -InputObject @{ header = @{ zdroj = 'tomato.gg'; datum = (Get-Date -Format 'yyyy-MM-dd') }; data = $data.ToArray() }
Save-Text (Join-Path $dataDir 'wn8-tomato.json') $json

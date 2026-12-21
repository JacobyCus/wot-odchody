# Aktualizace tabulky WN8 z tomato.gg: poskozeni, fragy a spoty pro vsechny tanky z tomato.gg
# (prepoctene na meritko XVM podle tanku, ktere jsou v obou). Obrana a ocekavana vyhra (tomato.gg je nema)
# zustava z XVM, u novych tanku median tanku stejneho patra a typu.
# Uklada data\wn8-doplnek-navrh.json; ostre se pouzije az po kontrole prejmenovanim na wn8-doplnek.json.
param([string]$Vstup = 'wn8-tomato-raw.json')
. "$PSScriptRoot\odchody.ps1"

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$ErrorActionPreference = 'Stop'
$script:Klic = (Read-Nastaveni (Join-Path $Slozka 'nastaveni.txt')).klic
$rimske = @{ I = 1; II = 2; III = 3; IV = 4; V = 5; VI = 6; VII = 7; VIII = 8; IX = 9; X = 10; XI = 11 }
function Get-Median($x) { $s = @($x | Sort-Object); if (-not $s.Count) { return $null }; return $s[[int][Math]::Floor($s.Count / 2)] }

$syrova = Get-Content -LiteralPath (Join-Path $Slozka $Vstup) -Raw -Encoding UTF8 | ConvertFrom-Json
$vozidla = Get-Api 'wot/encyclopedia/vehicles' @{ fields = 'tank_id,tag,tier,type' }
$podleTagu = @{}; $podleId = @{}
foreach ($v in $vozidla.PSObject.Properties) {
    if ($v.Value.tag) { $podleTagu["$($v.Value.tag)"] = [int]$v.Value.tank_id }
    $podleId[[int]$v.Value.tank_id] = $v.Value
}
$xvm = Get-ExpHodnoty -JenXvm
if ($xvm.Count -lt 500) { throw 'Tabulka XVM se nenačetla, doplněk neukládám.' }

# meritko: pomer XVM / tomato pro tanky, ktere jsou v obou tabulkach
$pomery = @{ expDamage = @(); expFrag = @(); expSpot = @() }
$chybi = @()
foreach ($t in $syrova) {
    $id = $podleTagu["$($t.tag)"]
    if (-not $id) { continue }
    $x = $xvm[$id]
    if ($x) { foreach ($k in 'expDamage', 'expFrag', 'expSpot') { if ([double]$t.$k -gt 0) { $pomery[$k] += [double]$x.$k / [double]$t.$k } } }
    $chybi += [pscustomobject]@{ id = $id; t = $t; x = $x }
}
$meritko = @{}
foreach ($k in $pomery.Keys) { $meritko[$k] = Get-Median $pomery[$k] }
Write-Host ("Měřítko XVM/tomato: poškození {0:N3}, fragy {1:N3}, spoty {2:N3} (z {3} společných tanků)" -f $meritko.expDamage, $meritko.expFrag, $meritko.expSpot, $pomery.expDamage.Count)

# median obrany a vyhry podle patra a typu z XVM
$skupiny = @{}
foreach ($id in $xvm.Keys) {
    $v = $podleId[[int]$id]; if (-not $v) { continue }
    foreach ($skupina in "$($v.tier)|$($v.type)", "$($v.tier)") {
        if (-not $skupiny[$skupina]) { $skupiny[$skupina] = @{ d = @(); w = @() } }
        $skupiny[$skupina].d += [double]$xvm[$id].expDef; $skupiny[$skupina].w += [double]$xvm[$id].expWinRate
    }
}

$data = New-Object Collections.Generic.List[object]
foreach ($c in $chybi) {
    $v = $podleId[$c.id]
    if ($c.x) { $def = [double]$c.x.expDef; $win = [double]$c.x.expWinRate }
    else {
        $tier = if ($v) { $v.tier } else { $rimske["$($c.t.tier)"] }
        $sk = $skupiny["$tier|$($v.type)"]; if (-not $sk -or $sk.d.Count -lt 3) { $sk = $skupiny["$tier"] }
        if (-not $sk) { continue }
        $def = Get-Median $sk.d; $win = Get-Median $sk.w
    }
    $data.Add([pscustomobject]@{
        IDNum = $c.id
        expDamage = [Math]::Round([double]$c.t.expDamage * $meritko.expDamage, 2)
        expFrag = [Math]::Round([double]$c.t.expFrag * $meritko.expFrag, 3)
        expSpot = [Math]::Round([double]$c.t.expSpot * $meritko.expSpot, 3)
        expDef = $def
        expWinRate = $win
    })
}
Write-Host "Tanků z tomato.gg: $($syrova.Count), s ID: $($chybi.Count), z toho nových (v XVM chybí): $(@($chybi | Where-Object { -not $_.x }).Count), v tabulce: $($data.Count)"
if ($syrova.Count -lt 500 -or $pomery.expDamage.Count -lt 300) { throw 'Málo dat, doplněk neukládám.' }
foreach ($k in $meritko.Keys) { if ($meritko[$k] -lt 0.6 -or $meritko[$k] -gt 1.6) { throw "Podezřelé měřítko $k, doplněk neukládám." } }
$dataDir = Join-Path $Slozka 'data'
$json = ConvertTo-Json -Depth 4 -Compress -InputObject @{ header = @{ zdroj = 'tomato.gg + XVM'; datum = (Get-Date -Format 'yyyy-MM-dd') }; data = $data.ToArray() }
Save-Text (Join-Path $dataDir 'wn8-doplnek-navrh.json') $json

# kontrola na hrstce hracu z odchodu: WN8 se starou a s novou tabulkou
$nova = @{}; foreach ($k in $xvm.Keys) { $nova[$k] = $xvm[$k] }
foreach ($d in $data) { $nova[[int]$d.IDNum] = $d }
# varianta bez prepoctu na meritko XVM (hodnoty primo z tomato.gg)
$primo = @{}; foreach ($k in $nova.Keys) { $primo[$k] = $nova[$k] }
foreach ($c in $chybi) { $p = $nova[[int]$c.id]; if ($p) { $primo[[int]$c.id] = [pscustomobject]@{ expDamage = [double]$c.t.expDamage; expFrag = [double]$c.t.expFrag; expSpot = [double]$c.t.expSpot; expDef = $p.expDef; expWinRate = $p.expWinRate } } }
$vsechny = Read-Json (Join-Path $dataDir 'odchody.json')
$vzorek = @($vsechny | ForEach-Object { $_ } | Where-Object { $_ -and $_.account_id } | Sort-Object { if ($_.jmeno -eq 'JouWie') { 0 } else { 1 } } | Select-Object -First 15)
foreach ($o in $vzorek) {
    try { $tanky = (Get-Api 'wot/tanks/stats' @{ account_id = "$($o.account_id)"; fields = 'tank_id,all.battles,all.damage_dealt,all.spotted,all.frags,all.dropped_capture_points,all.wins' })."$($o.account_id)"
    Write-Host ("KONTROLA {0}: XVM {1} -> nova {2} / bez prepoctu {3}" -f $o.jmeno, (Get-Wn8 $tanky $xvm), (Get-Wn8 $tanky $nova), (Get-Wn8 $tanky $primo)) }
    catch { Write-Warning "Kontrola $($o.jmeno): $($_.Exception.Message)" }
    Start-Sleep -Milliseconds 300
}

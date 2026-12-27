param(
    [switch]$Tiche,        # neotevirat prohlizec a necekat na Enter
    [switch]$Naplanovat    # zalozi kazdodenni spousteni ve Windows
)

$ErrorActionPreference = 'Stop'
$Slozka = $PSScriptRoot
$ApiUrl = 'https://api.worldoftanks.eu'
$Wn8Url = 'https://static.modxvm.com/wn8-data-exp/json/wg/wn8exp.json'   # prubezne aktualizovana tabulka XVM

. (Join-Path $PSScriptRoot 'detail.ps1')
. (Join-Path $PSScriptRoot 'volni.ps1')
. (Join-Path $PSScriptRoot 'tomato.ps1')
. (Join-Path $PSScriptRoot 'goway.ps1')
. (Join-Path $PSScriptRoot 'klany.ps1')
. (Join-Path $PSScriptRoot 'prezdivky.ps1')

# ---------- pomocne funkce ----------

# den na webu trva od pulnoci do pulnoci (cesky cas); bez parametru vrati dnesni den
function Get-Den($cas = (Get-Date), $posunDni = 0) { return $cas.AddDays($posunDni).ToString('yyyy-MM-dd') }

function Read-Nastaveni($cesta) {
    $n = @{ klic = ''; klany = @() }
    foreach ($radek in Get-Content -LiteralPath $cesta -Encoding UTF8) {
        if ($radek -match '^\s*#' -or $radek -notmatch '=') { continue }
        $k, $v = $radek -split '=', 2
        if ($k.Trim() -eq 'klic')  { $n.klic = $v.Trim() }
        if ($k.Trim() -eq 'klany') { $n.klany = @($v -split '[,; ]+' | Where-Object { $_ } | ForEach-Object { $_.Trim('[', ']').ToUpper() }) }
    }
    return $n
}

function Read-Json($cesta) {
    if (-not (Test-Path -LiteralPath $cesta)) { return $null }
    $data = Get-Content -LiteralPath $cesta -Raw -Encoding UTF8 | ConvertFrom-Json
    return $data
}

function Save-Text($cesta, $text) {
    # nejdriv do docasneho souboru, at pri padu nezustane rozbity soubor
    $tmp = "$cesta.tmp"
    [IO.File]::WriteAllText($tmp, $text, (New-Object Text.UTF8Encoding $false))
    Move-Item -LiteralPath $tmp -Destination $cesta -Force
}

function Get-Api($metoda, $parametry) {
    $telo = @{ application_id = $script:Klic } + $parametry
    for ($pokus = 1; $pokus -le 4; $pokus++) {
        Start-Sleep -Milliseconds 150
        try {
            $http = Invoke-WebRequest -Uri "$ApiUrl/$metoda/" -Method Post -Body $telo -TimeoutSec 60 -UseBasicParsing
        } catch {
            if ($pokus -eq 4) { throw }
            Start-Sleep -Seconds (2 * $pokus)
            continue
        }
        $odpoved = [Text.Encoding]::UTF8.GetString($http.RawContentStream.ToArray()) | ConvertFrom-Json
        if ($odpoved.status -eq 'ok') { return $odpoved.data }
        # obe chyby jsou docasne
        if ($odpoved.error.message -notin 'REQUEST_LIMIT_EXCEEDED', 'SOURCE_NOT_AVAILABLE') { break }
        Start-Sleep -Seconds $pokus
    }
    throw "Wargaming API ($metoda): $($odpoved.error.message)"
}

function Find-Klan($tag) {
    $nalezene = Get-Api 'wot/clans/list' @{ search = $tag; fields = 'clan_id,tag' }
    foreach ($k in @($nalezene)) { if ($k.tag -eq $tag) { return $k.clan_id } }
    return $null
}

function Get-ExpHodnoty {
    $cache = Join-Path $Slozka 'data\wn8exp-wg.json'
    $stare = -not (Test-Path -LiteralPath $cache) -or ((Get-Date) - (Get-Item -LiteralPath $cache).LastWriteTime).TotalDays -gt 7
    if ($stare) {
        try { Invoke-WebRequest -Uri $Wn8Url -OutFile $cache -UseBasicParsing -TimeoutSec 30 }
        catch { Write-Warning "Hodnoty pro WN8 se nepodařilo stáhnout: $($_.Exception.Message)" }
    }
    $mapa = @{}
    $json = Read-Json $cache
    if ($json) { foreach ($t in $json.data) { $mapa[[int]$t.IDNum] = $t } }
    # verze vypoctu: 6 = aktualni tabulka XVM (wg) + soucty z uctu; starsi zaznamy se jednou prepocitaji
    $script:Wn8Verze = 6
    return $mapa
}

# WN8 podle postupu autoru (FAQ): skutecne soucty z celeho uctu (account/info), ocekavane hodnoty
# z poctu bitev na jednotlivych tancich (account/tanks). Statistiky tanku z tanks/stats nepouzivame,
# protoze v nich jsou i jine rezimy (napr. Onslaught) a vysledek pak u nekterych hracu ujede.
function Get-Wn8Hrac($id, $exp) {
    $id = "$id"
    $tanky = (Get-Api 'wot/account/tanks' @{ account_id = $id; fields = 'tank_id,statistics.battles' }).$id
    $s = (Get-Api 'wot/account/info' @{ account_id = $id; fields = 'statistics.all.battles,statistics.all.damage_dealt,statistics.all.spotted,statistics.all.frags,statistics.all.dropped_capture_points,statistics.all.wins' }).$id.statistics.all
    if (-not $s -or -not $s.battles) { return $null }
    $eDmg = 0.0; $eSpot = 0.0; $eFrag = 0.0; $eDef = 0.0; $eWin = 0.0; $bezTabulky = 0
    foreach ($t in @($tanky)) {
        if (-not $t) { continue }
        $b = [double]$t.statistics.battles
        $e = $exp[[int]$t.tank_id]
        if (-not $e) { $bezTabulky += $b; continue }
        $eDmg += $e.expDamage * $b; $eSpot += $e.expSpot * $b; $eFrag += $e.expFrag * $b
        $eDef += $e.expDef * $b; $eWin += $e.expWinRate / 100.0 * $b
    }
    if ($eDmg -le 0 -or $bezTabulky -ge $s.battles) { return $null }
    # bitvy na tancich bez ocekavanych hodnot se z uctu odectou pomerne
    $q = ($s.battles - $bezTabulky) / [double]$s.battles
    return Get-Wn8ZeSouctu ($s.damage_dealt * $q / $eDmg) ($s.spotted * $q / $eSpot) ($s.frags * $q / $eFrag) ($s.dropped_capture_points * $q / $eDef) ($s.wins * $q / $eWin)
}

# vzorec WN8 z pomeru skutecnych a ocekavanych hodnot
function Get-Wn8ZeSouctu($dmg, $spot, $frag, $def, $win) {
    $rD = [Math]::Max(0.0, ($dmg - 0.22) / 0.78)
    $rW = [Math]::Max(0.0, ($win - 0.71) / 0.29)
    $rF = [Math]::Max(0.0, [Math]::Min($rD + 0.2, ($frag - 0.12) / 0.88))
    $rS = [Math]::Max(0.0, [Math]::Min($rD + 0.1, ($spot - 0.38) / 0.62))
    $rO = [Math]::Max(0.0, [Math]::Min($rD + 0.1, ($def - 0.10) / 0.90))
    $wn8 = 980 * $rD + 210 * $rD * $rF + 155 * $rF * $rS + 75 * $rO * $rF + 145 * [Math]::Min(1.8, $rW)
    return [int][Math]::Round($wn8)
}

# WN8 za posledni dny, ktere jednou denne pocita sber.ps1 (vetev "recent"): id hrace -> pole
function Get-Recent {
    $repo = if ($env:GITHUB_REPOSITORY) { $env:GITHUB_REPOSITORY } else { 'JacobyCus/wot-odchody' }
    $soubor = Join-Path ([IO.Path]::GetTempPath()) 'wot-recent.csv.gz'
    $mapa = @{}
    try {
        Invoke-WebRequest -Uri "https://raw.githubusercontent.com/$repo/recent/vysledky.csv.gz" -OutFile $soubor -UseBasicParsing -TimeoutSec 60
        $cteni = New-Object IO.StreamReader(New-Object IO.Compression.GZipStream([IO.File]::OpenRead($soubor), [IO.Compression.CompressionMode]::Decompress))
        try { while ($null -ne ($r = $cteni.ReadLine())) { $c = $r.Split(';'); $mapa[$c[0]] = $c } } finally { $cteni.Dispose() }
    } catch { Write-Warning "WN8 za poslední dny zatím není k dispozici: $($_.Exception.Message)" }
    return $mapa
}

function Set-Recent($zaznam, $c) {
    $i = 1
    foreach ($dni in 30, 60) {
        $hodnoty = @{ wn = $c[$i]; bitvy = $c[$i + 1]; dni = $c[$i + 2] }
        foreach ($k in $hodnoty.Keys) {
            $v = if ($hodnoty[$k]) { [int]$hodnoty[$k] } else { $null }
            $zaznam | Add-Member -NotePropertyName "$k$dni" -NotePropertyValue $v -Force
        }
        # hodnota ted pochazi z vlastniho sberu
        $zaznam | Add-Member -NotePropertyName "tomato$dni" -NotePropertyValue $null -Force
        $i += 3
    }
}

# datum posledni bitvy u vsech odchodu (po 100 hracich najednou)
function Update-Posledni($odchody) {
    $zaznamy = @($odchody | Where-Object { $_ -and $_.account_id })
    $ids = @($zaznamy | ForEach-Object { "$($_.account_id)" } | Sort-Object -Unique)
    $cas = @{}
    $ofenzivy = @{}
    for ($i = 0; $i -lt $ids.Count; $i += 100) {
        $davka = $ids[$i..([Math]::Min($i + 99, $ids.Count - 1))] -join ','
        $data = Get-Api 'wot/account/info' @{ account_id = $davka; fields = 'last_battle_time,statistics.stronghold_defense.battles' }
        foreach ($p in $data.PSObject.Properties) {
            if (-not $p.Value) { continue }
            if ($p.Value.last_battle_time) { $cas[$p.Name] = Get-Den ([DateTimeOffset]::FromUnixTimeSeconds([long]$p.Value.last_battle_time).LocalDateTime) }
            if ($null -ne $p.Value.statistics.stronghold_defense.battles) { $ofenzivy[$p.Name] = [int]$p.Value.statistics.stronghold_defense.battles }
        }
    }
    foreach ($o in $zaznamy) {
        $id = "$($o.account_id)"
        if ($cas[$id]) { $o | Add-Member -NotePropertyName posledni -NotePropertyValue $cas[$id] -Force }
        if ($ofenzivy.ContainsKey($id)) { $o | Add-Member -NotePropertyName ofenzivy -NotePropertyValue $ofenzivy[$id] -Force }
    }
    # sarvatky na X tieru jen jednou u kazdeho odchodu (potrebuji statistiky po tancich)
    $chybi = @($zaznamy | Where-Object { -not $_.PSObject.Properties['sx'] })
    if ($chybi.Count) {
        $tanky = Get-Tanky
        foreach ($o in $chybi) {
            try { $o | Add-Member -NotePropertyName sx -NotePropertyValue (Get-SarvatkyX $o.account_id $tanky) -Force }
            catch { Write-Warning "Šarvátky hráče $($o.account_id) se nepodařilo načíst: $($_.Exception.Message)" }
        }
    }
}

# pocet sarvatek odehranych na tancich X. tieru
function Get-SarvatkyX($id, $tanky) {
    $t = (Get-Api 'wot/tanks/stats' @{ account_id = "$id"; fields = 'tank_id,stronghold_skirmish.battles' })."$id"
    $n = 0
    foreach ($x in @($t)) { if ($x -and $tanky[[int]$x.tank_id].tier -eq 10) { $n += [int]$x.stronghold_skirmish.battles } }
    return $n
}

# fpcstat.cz slouzi jen ke kontrole: odchody od nich neprebirame, jen do logu behu vypiseme,
# kdo nam chybi ve sledovanych klanech (uz v klanu neni a nemame ho v odchodech z poslednich dni)
function Show-ChybejiciOdchody($stav, $odchody, $odesli) {
    $hraci = Invoke-RestMethod 'https://fpcstat.cz/api/odchody/players' -TimeoutSec 60 -UserAgent 'wot-odchody'
    $podleId = @{}
    foreach ($tag in @($stav.Keys)) { $podleId["$($stav[$tag].clan_id)"] = $tag }
    $mez = Get-Den -posunDni -2
    $zname = @{}
    foreach ($o in @($odchody | Where-Object { $_ -and $_.datum -ge $mez -and -not $_.zdroj })) { $zname["$($o.account_id)|$($o.klan)"] = $true }
    foreach ($o in @($odesli)) { $zname["$($o.account_id)|$($o.klan)"] = $true }
    $chybi = @()
    $vSeznamu = @{}
    foreach ($h in @($hraci)) {
        if ("$($h.emblems_small) $($h.emblems_large)" -notmatch '/(\d+)/emblem_') { continue }
        $tag = $podleId[$Matches[1]]
        if (-not $tag -or $zname["$($h.account_id)|$tag"]) { continue }
        $clen = @($stav[$tag].clenove | Where-Object { "$($_.account_id)" -eq "$($h.account_id)" })
        if ($clen.Count) { $vSeznamu["$($h.account_id)"] = @{ clen = $clen[0]; tag = $tag }; continue }
        $zname["$($h.account_id)|$tag"] = $true
        $chybi += "$($h.nickname) [$tag]"
    }
    # seznam clenu klanu se v API muze opozdit, proto se u techto hracu overi primo jejich ucet;
    # kdo uz v klanu neni, zapise se jako nas odchod
    $opozdeni = @()
    $ids = @($vSeznamu.Keys)
    for ($i = 0; $i -lt $ids.Count; $i += 100) {
        $davka = $ids[$i..([Math]::Min($i + 99, $ids.Count - 1))] -join ','
        $data = Get-Api 'wot/account/info' @{ account_id = $davka; fields = 'clan_id' }
        foreach ($p in $data.PSObject.Properties) {
            $v = $vSeznamu[$p.Name]
            if (-not $p.Value -or "$($p.Value.clan_id)" -eq "$($stav[$v.tag].clan_id)") { continue }
            $opozdeni += [pscustomobject]@{ account_id = $v.clen.account_id; jmeno = $v.clen.account_name; klan = $v.tag; bojovy = ($v.clen.role -eq 'combat_officer'); dorovnano = $true }
            $stav[$v.tag].clenove = @($stav[$v.tag].clenove | Where-Object { "$($_.account_id)" -ne $p.Name })
        }
    }
    if ($opozdeni.Count) { Write-Host "Kontrola podle fpcstat.cz, seznam členů byl opožděný, doplněno po ověření účtu ($($opozdeni.Count)): $(@($opozdeni | ForEach-Object { "$($_.jmeno) [$($_.klan)]" }) -join ', ')" }
    if ($chybi.Count) { Write-Host "Kontrola podle fpcstat.cz, v odchodech nám chybí ($($chybi.Count)): $($chybi -join ', ')" }
    elseif (-not $opozdeni.Count) { Write-Host 'Kontrola podle fpcstat.cz: nic nám nechybí.' }
    return $opozdeni
}

# vrati ty z ulozenych clenu, kteri maji podle sveho uctu klan porad nastaveny (nebo ucet nejde nacist)
function Confirm-Clenove($clenove, $klanId) {
    $vysledek = @()
    for ($i = 0; $i -lt $clenove.Count; $i += 100) {
        $davka = @($clenove[$i..([Math]::Min($i + 99, $clenove.Count - 1))])
        $data = Get-Api 'wot/account/info' @{ account_id = (@($davka | ForEach-Object { "$($_.account_id)" }) -join ','); fields = 'clan_id' }
        foreach ($c in $davka) {
            $u = $data."$($c.account_id)"
            if (-not $u -or "$($u.clan_id)" -eq "$klanId") { $vysledek += $c }
        }
    }
    return $vysledek
}

# porovna ulozeny seznam clenu s aktualnim
function Compare-Clenove($stare, $nove) {
    $ted = @{}
    foreach ($c in @($nove)) { if ($c) { $ted["$($c.account_id)"] = $true } }
    return @($stare | Where-Object { $_ -and -not $ted["$($_.account_id)"] })
}

function Read-Hraci($cesta) {
    $mapa = @{}
    $ulozene = Read-Json $cesta
    if ($ulozene) { foreach ($p in $ulozene.PSObject.Properties) { $mapa[$p.Name] = $p.Value } }
    return $mapa
}

# zjisti, kde sledovani hraci jsou; vrati ty, kteri od minula opustili klan
function Update-Hraci($hraci, $sledovaneKlany) {
    $sledovaneIds = @{}
    foreach ($k in @($sledovaneKlany)) { $sledovaneIds["$k"] = $true }
    $klice = @($hraci.Keys)
    $aktualni = @{}
    for ($i = 0; $i -lt $klice.Count; $i += 100) {
        $davka = $klice[$i..([Math]::Min($i + 99, $klice.Count - 1))] -join ','
        $data = Get-Api 'wot/account/info' @{ account_id = $davka; fields = 'clan_id' }
        foreach ($p in $data.PSObject.Properties) { if ($p.Value) { $aktualni[$p.Name] = "$($p.Value.clan_id)" } }
    }

    $zmenene = @($aktualni.Keys | Where-Object { $aktualni[$_] -ne "$($hraci[$_].clan_id)" })
    $tagy = @{}
    $noveKlany = @($zmenene | ForEach-Object { $aktualni[$_] } | Where-Object { $_ } | Sort-Object -Unique)
    for ($i = 0; $i -lt $noveKlany.Count; $i += 100) {
        $davka = $noveKlany[$i..([Math]::Min($i + 99, $noveKlany.Count - 1))] -join ','
        $data = Get-Api 'wot/clans/info' @{ clan_id = $davka; fields = 'tag' }
        foreach ($p in $data.PSObject.Properties) { if ($p.Value) { $tagy[$p.Name] = $p.Value.tag } }
    }

    $vysledek = @()
    foreach ($id in $zmenene) {
        $h = $hraci[$id]
        $puvodni = "$($h.clan_id)"
        # odchod ze sledovaneho klanu uz zachytilo porovnani seznamu clenu
        if ($puvodni -and -not $sledovaneIds[$puvodni]) {
            $vysledek += [pscustomobject]@{ account_id = [long]$id; jmeno = $h.jmeno; klan = $h.klan; klan_id = $puvodni }
        }
        $h.clan_id = $aktualni[$id]
        $h.klan = $tagy[$aktualni[$id]]
    }
    # ve sledovanem klanu ho hlida seznam clenu
    foreach ($id in $klice) { if ($sledovaneIds["$($hraci[$id].clan_id)"]) { $hraci.Remove($id) } }
    return $vysledek
}

# na webu se ukazuje jen tolik poslednich dni (vcetne dneska)
$DniNaWebu = 7

# starsi odchody se presunou do mesicnich souboru data/odchody-archiv/RRRR-MM.json, nic se nemaze;
# vraci ty, ktere zustavaji v odchody.json
function Save-Archiv($odchody, $dataDir) {
    $mez = Get-Den -posunDni (1 - $DniNaWebu)
    $stare = @($odchody | Where-Object { $_ -and $_.datum -lt $mez })
    if ($stare.Count) {
        $slozkaArchivu = Join-Path $dataDir 'odchody-archiv'
        New-Item -ItemType Directory -Force $slozkaArchivu | Out-Null
        foreach ($mesic in @($stare | Group-Object { $_.datum.Substring(0, 7) })) {
            $soubor = Join-Path $slozkaArchivu "$($mesic.Name).json"
            $ulozene = @(Read-Json $soubor | Where-Object { $_ })
            # po preruseni behu se stejny zaznam nesmi ulozit dvakrat
            $zname = @{}
            foreach ($o in $ulozene) { $zname["$($o.account_id)|$($o.klan)|$($o.datum)"] = $true }
            $nove = @($mesic.Group | Where-Object { -not $zname["$($_.account_id)|$($_.klan)|$($_.datum)"] })
            Save-Text $soubor (ConvertTo-Json -Depth 6 -Compress -InputObject @($ulozene + $nove))
        }
        Write-Host "Do archivu přesunuto starších odchodů: $($stare.Count)"
    }
    return @($odchody | Where-Object { $_ -and $_.datum -ge $mez })
}

function Write-Stranka($odchody, $klany) {
    $mez = Get-Den -posunDni (1 - $DniNaWebu)
    $data = ConvertTo-Json -Depth 7 -Compress -InputObject @{
        aktualizace = (Get-Date -Format 'd. M. yyyy HH:mm')
        dnes        = $script:Den
        klany       = @($klany)
        # drive prevzate zaznamy z fpcstat.cz (maji zdroj) zustavaji v datech, ale na webu se neukazuji
        odchody     = @($odchody | Where-Object { -not $_.zdroj -and $_.datum -ge $mez })
    }
    $data = $data.Replace('<', '\u003c')
    $sablona = Get-Content -LiteralPath (Join-Path $Slozka 'sablona.html') -Raw -Encoding UTF8
    Save-Text (Join-Path $Slozka 'odchody.html') $sablona.Replace('/*DATA*/null', $data)
}

function Invoke-Aktualizace {
    $nastaveni = Read-Nastaveni (Join-Path $Slozka 'nastaveni.txt')
    if ($nastaveni.klic -notmatch '^[0-9a-fA-F]{16,}$') { throw 'V souboru nastaveni.txt chybí API klíč (řádek klic=).' }
    if (-not $nastaveni.klany.Count) { throw 'V souboru nastaveni.txt chybí zkratky klanů (řádek klany=).' }
    $script:Klic = $nastaveni.klic
    $script:Den = Get-Den

    $dataDir = Join-Path $Slozka 'data'
    New-Item -ItemType Directory -Force $dataDir | Out-Null
    $stavSoubor = Join-Path $dataDir 'clenove.json'
    $odchodySoubor = Join-Path $dataDir 'odchody.json'

    $stav = @{}
    $ulozeny = Read-Json $stavSoubor
    if ($ulozeny) { foreach ($p in $ulozeny.PSObject.Properties) { $stav[$p.Name] = $p.Value } }
    $odchody = @()
    $ulozene = Read-Json $odchodySoubor
    if ($ulozene) { $odchody = @($ulozene) }

    # klany, ktere ma fpcstat.cz v odchodech a my ne; jejich seznam se o pulnoci maze, proto jen vecer (od 22:00) a pri rucnim spusteni
    # chyba tady nesmi zastavit aktualizaci
    if ((Get-Date).Hour -ge 22 -or $env:GITHUB_EVENT_NAME -eq 'workflow_dispatch') {
        try { Add-KlanyZFpc $dataDir } catch { Write-Warning "Klany z fpcstat.cz se nepodařilo doplnit: $($_.Exception.Message)" }
    }

    try { Add-KlanyZeSeznamuJazyku $dataDir } catch { Write-Warning "Klany podle jazyka se nepodařilo doplnit: $($_.Exception.Message)" }

    # id klanu: z minula, ze seznamu CZ/SK klanu, nebo vyhledanim zkratky
    $idKlanu = [ordered]@{}
    foreach ($tag in $nastaveni.klany) {
        if ($tag -eq 'CZSK') {
            $seznam = Join-Path $dataDir 'klany-czsk.csv'
            if (-not (Test-Path -LiteralPath $seznam)) { throw 'Chybí seznam CZ/SK klanů. Spusť nejdřív Najit-klany.bat.' }
            foreach ($r in Import-Csv -LiteralPath $seznam -Delimiter ';' -Encoding UTF8) {
                if ($r.czsk -eq 'ano') { $idKlanu[$r.tag] = $r.clan_id }
            }
            continue
        }
        $id = if ($stav[$tag]) { $stav[$tag].clan_id } else { Find-Klan $tag }
        if ($id) { $idKlanu[$tag] = $id } else { Write-Warning "Klan [$tag] jsem nenašel, přeskakuji." }
    }

    # seznamy clenu po 100 klanech najednou
    $infa = @{}
    $vsechna = @($idKlanu.Values)
    for ($i = 0; $i -lt $vsechna.Count; $i += 100) {
        $davka = $vsechna[$i..([Math]::Min($i + 99, $vsechna.Count - 1))] -join ','
        $data = Get-Api 'wot/clans/info' @{ clan_id = $davka; fields = 'tag,is_clan_disbanded,members.account_id,members.account_name,members.role' }
        foreach ($p in $data.PSObject.Properties) { $infa[$p.Name] = $p.Value }
    }

    # datum se bere az ted, kdy jsou seznamy clenu stazene; beh, ktery zacal tesne pred pulnoci, tak nezapise odchody ke starsimu dni
    $script:Den = Get-Den
    $odesli = @()
    $sledovane = @()
    foreach ($tag in @($idKlanu.Keys)) {
        $id = $idKlanu[$tag]
        $info = $infa["$id"]
        if (-not $info) { Write-Warning "Klan [$tag] nevrátil žádná data, přeskakuji."; continue }
        $clenove = @($info.members | Where-Object { $_ })
        if (-not $clenove.Count -and -not $info.is_clan_disbanded) {
            # prazdny seznam u existujiciho klanu muze byt chyba API, ulozene cleny proto overime primo na uctech
            $ulozeni = @(if ($stav[$tag] -and "$($stav[$tag].clan_id)" -eq "$id") { $stav[$tag].clenove | Where-Object { $_ } })
            if (-not $ulozeni.Count) { Write-Warning "Klan [$tag] vrátil prázdný seznam, přeskakuji."; continue }
            $clenove = @(Confirm-Clenove $ulozeni $id)
            Write-Host "Klan [$tag] vrátil prázdný seznam, ověřeno na účtech: v klanu zůstává $($clenove.Count) z $($ulozeni.Count)."
        }

        # stejnou zkratku muze mit jiny (novy) klan, ten se uklada jako poprve
        if ($stav[$tag] -and "$($stav[$tag].clan_id)" -eq "$id") {
            foreach ($c in Compare-Clenove $stav[$tag].clenove $clenove) {
                $odesli += [pscustomobject]@{ account_id = $c.account_id; jmeno = $c.account_name; klan = $tag; bojovy = ($c.role -eq 'combat_officer') }
            }
        } else {
            Write-Host "Klan [$tag]: první uložení, $($clenove.Count) členů."
        }
        $stav[$tag] = @{ clan_id = $id; clenove = $clenove }
        $sledovane += $tag
    }

    # odchod uz dorovnany drive se po zaktualizovani seznamu clenu nesmi zapsat podruhe
    $dorovnane = @{}
    foreach ($o in @($odchody | Where-Object { $_ -and $_.dorovnano -and $_.datum -ge (Get-Den -posunDni -2) })) { $dorovnane["$($o.account_id)|$($o.klan)"] = $true }
    $odesli = @($odesli | Where-Object { -not $dorovnane["$($_.account_id)|$($_.klan)"] })

    try { $odesli += @(Show-ChybejiciOdchody $stav $odchody $odesli) } catch { Write-Warning "Kontrola podle fpcstat.cz se nepovedla: $($_.Exception.Message)" }

    $hraciSoubor = Join-Path $dataDir 'hraci.json'
    $hraci = Read-Hraci $hraciSoubor
    # kdo odesel z klanu, toho sledujeme dal, i kdyz pujde do ciziho
    foreach ($o in $odesli) {
        $hraci["$($o.account_id)"] = [pscustomobject]@{ jmeno = $o.jmeno; clan_id = $null; klan = $null }
    }
    # i drive zachycene odchody patri mezi sledovane hrace
    foreach ($o in $odchody) {
        if (-not $hraci["$($o.account_id)"]) { $hraci["$($o.account_id)"] = [pscustomobject]@{ jmeno = $o.jmeno; clan_id = $null; klan = $null } }
    }
    try { Add-VolniZPrezdivek $hraci $dataDir } catch { Write-Warning "Hledání podle přezdívek selhalo: $($_.Exception.Message)" }
    $odesli += @(Update-Hraci $hraci @($idKlanu.Values))

    # tabulka WN8 se nacte vzdy, aby bylo jasne, ktera verze vypoctu plati
    $exp = Get-ExpHodnoty
    if ($odesli.Count) {
        $exp = Get-ExpHodnoty
        foreach ($o in $odesli) {
            $bitvy = $null; $wn8 = $null
            try {
                $ucet = (Get-Api 'wot/account/info' @{ account_id = "$($o.account_id)"; fields = 'statistics.all.battles' })."$($o.account_id)"
                if ($ucet) { $bitvy = $ucet.statistics.all.battles }
                $wn8 = Get-Wn8Hrac $o.account_id $exp
            } catch { Write-Warning "Statistiky hráče $($o.jmeno) se nepodařilo načíst: $($_.Exception.Message)" }
            $odchody += [pscustomobject]@{
                datum = $script:Den; account_id = $o.account_id; jmeno = $o.jmeno
                klan = $o.klan; bitvy = $bitvy; wn8 = $wn8; wn8ok = $true; wn8v = $script:Wn8Verze; bojovy = [bool]$o.bojovy; dorovnano = [bool]$o.dorovnano
            }
        }
    }

    # jednorazovy prepocet WN8 u zaznamu ze starsi, chybne verze
    $opravit = @($odchody | Where-Object { $_ -and (-not $_.wn8ok -or ($(if ($_.wn8v) { [int]$_.wn8v } else { 1 }) -lt $script:Wn8Verze)) })
    if ($opravit.Count) {
        $exp = Get-ExpHodnoty
        foreach ($o in $opravit) {
            try {
                $o | Add-Member -NotePropertyName wn8 -NotePropertyValue (Get-Wn8Hrac $o.account_id $exp) -Force
                $o | Add-Member -NotePropertyName wn8ok -NotePropertyValue $true -Force
                $o | Add-Member -NotePropertyName wn8v -NotePropertyValue $script:Wn8Verze -Force
            } catch { Write-Warning "WN8 hráče $($o.jmeno) se nepodařilo přepočítat: $($_.Exception.Message)" }
        }
    }

    # znak klanu, ze ktereho hrac odesel
    $bezIkony = @{}
    foreach ($o in $odchody) {
        if ($o.ikona) { continue }
        $kid = if ($o.klan_id) { "$($o.klan_id)" } else { "$($stav[$o.klan].clan_id)" }
        if ($kid) { $bezIkony[$kid] = @($bezIkony[$kid]) + $o }
    }
    $kids = @($bezIkony.Keys)
    try {
        for ($i = 0; $i -lt $kids.Count; $i += 100) {
            $davka = $kids[$i..([Math]::Min($i + 99, $kids.Count - 1))] -join ','
            $data = Get-Api 'wot/clans/info' @{ clan_id = $davka; fields = 'emblems.x64' }
            foreach ($p in $data.PSObject.Properties) {
                $url = $p.Value.emblems.x64.portal
                if (-not $url) { continue }
                foreach ($o in $bezIkony[$p.Name]) {
                    if ($o) { $o | Add-Member -NotePropertyName ikona -NotePropertyValue ($url -replace '^http:', 'https:') -Force }
                }
            }
        }
    } catch { Write-Warning "Znaky klanů se nepodařilo načíst: $($_.Exception.Message)" }

    # pocty bitev pro aktivitu a detail hrace; chyba tady nesmi shodit ulozeni odchodu
    $slozkaBitev = Join-Path $dataDir 'bitvy'
    try {
        $ids = @($stav.Values | ForEach-Object { $_.clenove } | ForEach-Object { "$($_.account_id)" }) + @($hraci.Keys)
        if (-not (Test-Path -LiteralPath (Join-Path $slozkaBitev "$($script:Den).csv"))) { Save-Bitvy $ids $slozkaBitev }
    } catch { Write-Warning "Počty bitev se nepodařilo uložit: $($_.Exception.Message)" }
    try { Add-Detail $odchody } catch { Write-Warning "Detaily hráčů se nepodařilo načíst: $($_.Exception.Message)" }
    try { Update-Posledni $odchody } catch { Write-Warning "Datum poslední bitvy se nepodařilo načíst: $($_.Exception.Message)" }
    Add-Aktivita $odchody $slozkaBitev
    $recent = Get-Recent
    # u odchodu se hodnota zapise jen jednou, ve stavu pri odchodu (ne pozdejsi)
    $vcera = Get-Den -posunDni -1
    foreach ($o in @($odchody | Where-Object { $_ -and $_.datum -ge $vcera -and $null -eq $_.wn30 })) {
        if ($recent["$($o.account_id)"]) { Set-Recent $o $recent["$($o.account_id)"] }
    }
    $tomato = @{}
    try { $tomato = Update-Tomato $odchody $dataDir } catch { Write-Warning "Čtení z tomato.gg selhalo: $($_.Exception.Message)" }
    try { Update-Volni $hraci $dataDir $recent $tomato } catch { Write-Warning "Volné hráče se nepodařilo zpracovat: $($_.Exception.Message)" }
    foreach ($klan in $KlanyZalozky) {
        try { Update-KlanZalozka $dataDir $klan $recent $tomato } catch { Write-Warning "Členy $($klan.tag) se nepodařilo zpracovat: $($_.Exception.Message)" }
    }

    # archiv se uklada driv nez zkracene odchody.json, aby se pri chybe nic neztratilo
    $odchody = @(Save-Archiv $odchody $dataDir)
    # odchody ulozit driv nez novy seznam clenu, aby se pri chybe neztratily
    Save-Text $odchodySoubor (ConvertTo-Json -Depth 6 -InputObject @($odchody))
    Save-Text $stavSoubor (ConvertTo-Json -Depth 5 -Compress -InputObject $stav)
    Save-Text $hraciSoubor (ConvertTo-Json -Depth 4 -Compress -InputObject $hraci)
    Write-Stranka $odchody $sledovane
    try { Add-KlanyZPrechodu $hraci $dataDir; Write-Klany (Read-Klany $dataDir) } catch { Write-Warning "Seznam klanů se nepodařilo doplnit: $($_.Exception.Message)" }
    Write-Host "Hotovo. Nových odchodů: $($odesli.Count)"
}

function Register-Uloha {
    $skript = Join-Path $Slozka 'odchody.ps1'
    $akce = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$skript`" -Tiche"
    $cas = New-ScheduledTaskTrigger -Daily -At '20:00'
    # kdyz je pocitac ve 20:00 vypnuty, spusti se po nejblizsim zapnuti
    $volby = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    Register-ScheduledTask -TaskName 'WoT odchody' -Action $akce -Trigger $cas -Settings $volby -Force | Out-Null
    Write-Host 'Nastaveno: program se spustí každý den ve 20:00.'
}

# ---------- spusteni ----------
if ($MyInvocation.InvocationName -ne '.') {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $ProgressPreference = 'SilentlyContinue'
    $chyba = $false
    try {
        if ($Naplanovat) { Register-Uloha }
        else {
            Invoke-Aktualizace
            if (-not $Tiche) { Start-Process (Join-Path $Slozka 'odchody.html') }
        }
    } catch {
        $chyba = $true
        Write-Host "CHYBA: $($_.Exception.Message)" -ForegroundColor Red
        Add-Content -LiteralPath (Join-Path $Slozka 'chyby.log') -Value "$(Get-Date -Format s) $($_.Exception.Message)" -Encoding UTF8
    }
    if (-not $Tiche -and ($chyba -or $Naplanovat)) { Read-Host 'Stiskni Enter' | Out-Null }
    if ($chyba) { exit 1 }
}

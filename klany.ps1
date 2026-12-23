# Seznam CZ/SK klanu (data\klany-czsk.csv): cteni, doplnovani a stranka s vypisem.

function Read-Klany($dataDir) {
    $mapa = [ordered]@{}
    $soubor = Join-Path $dataDir 'klany-czsk.csv'
    if (Test-Path -LiteralPath $soubor) {
        foreach ($r in Import-Csv -LiteralPath $soubor -Delimiter ';' -Encoding UTF8) {
            # "pridano" = od kdy je klan v seznamu (od povyseni na 'ano'); klany z doby pred evidenci maji 23. 12. 2026
            if (-not $r.pridano) { $r | Add-Member -NotePropertyName pridano -NotePropertyValue '2026-12-23' -Force }
            $mapa["$($r.clan_id)"] = $r
        }
    }
    return $mapa
}

# prida klan, nebo zvysi 'mozna' na 'ano'; nikdy nic nesnizuje, rucni 'ne' zustava
function Add-Klan($klany, $id, $tag, $nazev, $clenu, $jistota, $duvod) {
    $id = "$id"
    if ($klany.Contains($id)) {
        if ($klany[$id].czsk -eq 'mozna' -and $jistota -eq 'ano') { $klany[$id].czsk = 'ano'; $klany[$id].duvod = $duvod; $klany[$id].pridano = Get-Den; return $true }
        return $false
    }
    # zkratku po zaniklem klanu muze prevzit novy
    foreach ($stare in @($klany.Keys | Where-Object { $klany[$_].tag -eq $tag })) { $klany.Remove($stare) }
    $klany[$id] = [pscustomobject]@{ czsk = $jistota; tag = $tag; nazev = $nazev; clenu = $clenu; duvod = $duvod; clan_id = $id; pridano = Get-Den }
    return $true
}

function Save-Klany($klany, $dataDir) {
    $soubor = Join-Path $dataDir 'klany-czsk.csv'
    @($klany.Values) | Export-Csv -LiteralPath "$soubor.tmp" -Delimiter ';' -Encoding UTF8 -NoTypeInformation
    Move-Item -LiteralPath "$soubor.tmp" -Destination $soubor -Force
}

function Write-Klany($klany) {
    $radky = @($klany.Values | Where-Object { $_.czsk -ne 'ne' } | Sort-Object { -[int]$_.clenu } | ForEach-Object {
        , @($_.tag, $_.nazev, [int]$_.clenu, $_.czsk, $_.clan_id, $_.duvod)
    })
    $data = ConvertTo-Json -Depth 3 -Compress -InputObject $radky
    $sablona = Get-Content -LiteralPath (Join-Path $Slozka 'klany-sablona.html') -Raw -Encoding UTF8
    Save-Text (Join-Path $Slozka 'klany-czsk.html') $sablona.Replace('/*DATA*/null', $data.Replace('<', '\u003c'))
}

# klan, kam preslo aspon 5 nasich hracu a tvori aspon 30 % clenu, je taky CZ/SK
function Add-KlanyZPrechodu($hraci, $dataDir) {
    $klany = Read-Klany $dataDir
    $pocty = @{}
    foreach ($h in $hraci.Values) { if ($h.clan_id -and -not $klany.Contains("$($h.clan_id)")) { $pocty["$($h.clan_id)"]++ } }
    $kandidati = @($pocty.Keys | Where-Object { $pocty[$_] -ge 5 })
    $zmena = $false
    for ($i = 0; $i -lt $kandidati.Count; $i += 100) {
        $davka = $kandidati[$i..([Math]::Min($i + 99, $kandidati.Count - 1))] -join ','
        $data = Get-Api 'wot/clans/info' @{ clan_id = $davka; fields = 'tag,name,members_count' }
        foreach ($p in $data.PSObject.Properties) {
            $k = $p.Value
            if ($k -and $pocty[$p.Name] -ge 0.3 * $k.members_count) {
                if (Add-Klan $klany $p.Name $k.tag $k.name $k.members_count 'ano' "přešlo sem $($pocty[$p.Name]) hráčů z CZ/SK klanů") { $zmena = $true }
            }
        }
    }
    if ($zmena) { Save-Klany $klany $dataDir }
}

# klany z dnesnich odchodu na fpcstat.cz, ktere jeste nesledujeme; id klanu je v adrese znaku
function Add-KlanyZFpc($dataDir) {
    $klany = Read-Klany $dataDir
    $hraci = Invoke-RestMethod 'https://fpcstat.cz/api/odchody/players' -TimeoutSec 60 -UserAgent 'wot-odchody'
    $nove = @{}
    foreach ($h in @($hraci)) {
        $adresa = "$($h.emblems_small) $($h.emblems_large)"
        if ($adresa -match '/(\d+)/emblem_') {
            $id = $Matches[1]
            if (-not $klany.Contains($id) -and -not $nove.ContainsKey($id)) { $nove[$id] = $true }
        }
    }
    $ids = @($nove.Keys)
    $pridano = 0
    for ($i = 0; $i -lt $ids.Count; $i += 100) {
        $davka = $ids[$i..([Math]::Min($i + 99, $ids.Count - 1))] -join ','
        $data = Get-Api 'wot/clans/info' @{ clan_id = $davka; fields = 'tag,name,members_count,is_clan_disbanded' }
        foreach ($p in $data.PSObject.Properties) {
            $k = $p.Value
            if ($k -and -not $k.is_clan_disbanded -and $k.members_count -gt 0 -and (Add-Klan $klany $p.Name $k.tag $k.name $k.members_count 'ano' 'z odchodů na fpcstat.cz')) { $pridano++ }
        }
    }
    if ($pridano) { Save-Klany $klany $dataDir }
    Write-Host "Z fpcstat.cz nově přidáno klanů: $pridano"
}

# navrzene klany (mozna), ktere maji v profilu klanu cestinu nebo slovenstinu, se povysi na sledovane;
# verejny dotaz stranky klanu, bez API klice, po jednom klanu s pauzou
function Add-KlanyZJazyka($dataDir) {
    $klany = Read-Klany $dataDir
    $start = Get-Date
    $zmeneno = 0; $zkontrolovano = 0
    foreach ($k in @($klany.Values | Where-Object { $_.czsk -eq 'mozna' })) {
        if (((Get-Date) - $start).TotalMinutes -gt 20) { break }
        try {
            $jazyky = @(Get-JazykyKlanu $k.clan_id)
            $zkontrolovano++
            if ($jazyky -contains 'cs' -or $jazyky -contains 'sk') {
                $k.czsk = 'ano'
                $k.pridano = Get-Den
                $k.duvod = 'jazyk klanu: ' + (Get-JazykPopis $jazyky)
                $zmeneno++
            }
        } catch { }
        Start-Sleep -Milliseconds 300
    }
    if ($zmeneno) { Save-Klany $klany $dataDir }
    Write-Host "Podle jazyka klanu povýšeno: $zmeneno (zkontrolováno $zkontrolovano)"
}

# vsechny klany z nocniho pruchodu (data\jazyky.csv), ktere maji v profilu cestinu nebo slovenstinu, se sleduji;
# rucni 'ne' zustava
function Add-KlanyZeSeznamuJazyku($dataDir) {
    $soubor = Join-Path $dataDir 'jazyky.csv'
    if (-not (Test-Path -LiteralPath $soubor)) { return }
    $klany = Read-Klany $dataDir
    $pridano = 0
    foreach ($r in Import-Csv -LiteralPath $soubor -Delimiter ';' -Encoding UTF8) {
        if (Add-Klan $klany $r.clan_id $r.tag $r.nazev $r.clenu 'ano' "jazyk klanu: $($r.jazyky)") { $pridano++ }
    }
    if ($pridano) { Save-Klany $klany $dataDir }
    Write-Host "Podle jazyka klanu nově sledováno: $pridano"
}

# jazyky z profilu klanu; verejny dotaz stranky klanu, bez API klice
function Get-JazykyKlanu($id) {
    $r = Invoke-RestMethod "https://eu.wargaming.net/clans/wot/$id/api/claninfo/" -TimeoutSec 30 -UserAgent 'wot-odchody' -Headers @{ 'X-Requested-With' = 'XMLHttpRequest' }
    if (-not $r.clanview) { throw 'Odpověď bez údajů o klanu.' }
    return @($r.clanview.profiles | Where-Object { $_.type -eq 'clan' } | ForEach-Object { $_.languages_list } | Where-Object { $_ })
}

function Get-JazykPopis($jazyky) {
    return (@($jazyky | Where-Object { $_ -in 'cs', 'sk' } | ForEach-Object { if ($_ -eq 'cs') { 'čeština' } else { 'slovenština' } }) -join ', ')
}


# Zobrazeni aktualnich clenu jednoho klanu se stejnymi statistikami jako u volnych hracu.
# klany, ktere maji vlastni zalozku; soubory v datech i stranka se jmenuji podle zkratky (goway, 12atp)
$KlanyZalozky = @(
    @{ tag = 'GOWAY'; id = 500192303 }
    @{ tag = '12ATP'; id = 500188988 }
)

# seznam clenu se bere pri kazde aktualizaci, statistiky se obnovuji jednou denne
function Update-KlanZalozka($dataDir, $klan) {
    $tag = $klan.tag; $klanId = $klan.id
    $nazevSouboru = $tag.ToLower()
    $soubor = Join-Path $dataDir "$nazevSouboru.json"
    $ulozene = Read-Hraci $soubor
    $info = (Get-Api 'wot/clans/info' @{ clan_id = $klanId; fields = 'tag,name,members.account_id,members.account_name,members.role' })."$klanId"
    if (-not $info -or -not $info.members) { throw "Klan $tag se nepodařilo načíst." }
    $clenove = @{}
    foreach ($m in @($info.members)) { $clenove["$($m.account_id)"] = $m }
    # kdo odesel z klanu, z prehledu mizi
    foreach ($id in @($ulozene.Keys)) { if (-not $clenove[$id]) { $ulozene.Remove($id) } }

    $stare = @($clenove.Keys | Where-Object { -not $ulozene[$_] -or $ulozene[$_].den -ne $script:Den -or $ulozene[$_].wn8v -ne 6 -or -not $ulozene[$_].PSObject.Properties['ofenzivy'] -or -not $ulozene[$_].PSObject.Properties['nahodne'] })
    if ($stare.Count) {
        $exp = Get-ExpHodnoty
        $tanky = Get-Tanky
        $klany = Read-Klany $dataDir
        $wtr = @{}
        for ($i = 0; $i -lt $stare.Count; $i += 100) {
            $davka = $stare[$i..([Math]::Min($i + 99, $stare.Count - 1))] -join ','
            $data = Get-Api 'wot/account/wtr' @{ account_id = $davka }
            foreach ($p in $data.PSObject.Properties) { if ($p.Value) { $wtr[$p.Name] = $p.Value.rating } }
        }
        foreach ($id in $stare) {
            try {
                $u = (Get-Api 'wot/account/info' @{ account_id = $id; fields = 'nickname,global_rating,last_battle_time,statistics.all.battles,statistics.all.wins,statistics.all.battle_avg_xp,statistics.clan.battles,statistics.company.battles,statistics.team.battles,statistics.historical.battles,statistics.regular_team.battles,statistics.stronghold_defense.battles,statistics.stronghold_skirmish.battles' })."$id"
                if (-not $u -or -not $u.statistics.all.battles) { continue }
                $t = (Get-Api 'wot/tanks/stats' @{ account_id = $id; fields = 'tank_id,all.battles,stronghold_skirmish.battles' })."$id"
                $g = Get-Garaz $t $tanky
                $historie = @((Get-Api 'wot/clans/memberhistory' @{ account_id = $id })."$id" | Where-Object { $_ } | ForEach-Object { "$($_.clan_id)" } | Sort-Object -Unique)
                $pocetKlanu = @($historie | Where-Object { $klany.Contains($_) -and $klany[$_].czsk -eq 'ano' }).Count
                $s = $u.statistics.all
                $ulozene[$id] = [pscustomobject]@{
                    den = $script:Den; account_id = [long]$id; jmeno = $u.nickname; bitvy = $s.battles
                    winrate = [Math]::Round(100.0 * $s.wins / $s.battles, 2); wn8 = (Get-Wn8Hrac $id $exp); wn8v = 6
                    posledni = [DateTimeOffset]::FromUnixTimeSeconds([long]$u.last_battle_time).ToString('yyyy-MM-dd')
                    gr = $u.global_rating; wtr = $wtr[$id]; xp = $s.battle_avg_xp; tx = $g.tx; t8 = $g.t8; t6 = $g.t6
                    o279 = $g.o279; o907 = $g.o907; chf = $g.chf
                    klanu = $pocetKlanu; ofenzivy = [int]$u.statistics.stronghold_defense.battles
                    nahodne = [Math]::Max(0, [int]$s.battles - [int]$u.statistics.clan.battles - [int]$u.statistics.company.battles - [int]$u.statistics.team.battles - [int]$u.statistics.historical.battles - [int]$u.statistics.regular_team.battles); sarvatky = [int]$u.statistics.stronghold_skirmish.battles
                    sx = [int](@($t | Where-Object { $_ -and $tanky[[int]$_.tank_id].tier -eq 10 } | ForEach-Object { [int]$_.stronghold_skirmish.battles }) | Measure-Object -Sum).Sum
                    br = $g.br; dravec = $g.dravec; vict = $g.vict
                }
            } catch { Write-Warning "Člen $tag $id se nepodařilo načíst: $($_.Exception.Message)" }
        }
    }
    # role se bere z aktualniho seznamu clenu pri kazdem behu
    foreach ($id in @($ulozene.Keys)) {
        if ($clenove[$id]) { $ulozene[$id] | Add-Member -NotePropertyName role -NotePropertyValue $clenove[$id].role -Force }
    }
    Save-Text $soubor (ConvertTo-Json -Depth 4 -Compress -InputObject $ulozene)
    $historie = Join-Path $dataDir "$nazevSouboru-historie"
    Save-KlanSnimek $ulozene $historie
    Add-Klan30 @($ulozene.Values) $historie
    Write-KlanZalozka @($ulozene.Values) $info $tag
}

function Write-KlanZalozka($hraci, $info, $tag) {
    $data = ConvertTo-Json -Depth 4 -Compress -InputObject @{ aktualizace = (Get-Date -Format 'd. M. yyyy HH:mm'); klan = @{ tag = $info.tag; nazev = $info.name }; hraci = @($hraci) }
    $sablona = Get-Content -LiteralPath (Join-Path $Slozka 'goway-sablona.html') -Raw -Encoding UTF8
    $soubor = "$($tag.ToLower()).html"
    # zalozka tohoto klanu je v menu zvyraznena
    $sablona = $sablona.Replace('__TAG__', $tag).Replace("<a href=`"$soubor`">", "<a class=`"aktivni`" href=`"$soubor`">")
    Save-Text (Join-Path $Slozka $soubor) $sablona.Replace('/*DATA*/null', $data.Replace('<', '\u003c'))
}

# nahodne bitvy = vsechny bitvy z uctu bez klanovych, rot, tymovych, historickych a pravidelnych tymovych (ofenzivy a sarvatky jsou v uctu zvlast)
# denni snimek pocitadel (nahodne bitvy, ofenzivy, sarvatky) pro pozdejsi vypocet za poslednich N dni
function Save-KlanSnimek($hraci, $slozka) {
    New-Item -ItemType Directory -Force -Path $slozka | Out-Null
    $cesta = Join-Path $slozka "$($script:Den).csv"
    if (Test-Path -LiteralPath $cesta) { return }
    $radky = @('account_id;nahodne;vse;ofenzivy;sarvatky;sx')
    foreach ($h in @($hraci.Values | Where-Object { $_.PSObject.Properties['nahodne'] })) {
        $radky += "$($h.account_id);$($h.nahodne);$($h.bitvy);$($h.ofenzivy);$($h.sarvatky);$($h.sx)"
    }
    Save-Text $cesta ($radky -join "`n")
    # starsi nez pul roku se maze
    $mez = (Get-Date).AddDays(-180).ToString('yyyy-MM-dd')
    Get-ChildItem -LiteralPath $slozka -Filter '*.csv' | Where-Object { $_.BaseName -lt $mez } | Remove-Item -Force
}

# prirustky za poslednich 30 dni: porovnani se nejstarsim snimkem v okne (kdo v nem je); dokud historie nema 30 dni, jde o kratsi obdobi
function Add-Klan30($hraci, $slozka) {
    $mez = (Get-Date).AddDays(-30).ToString('yyyy-MM-dd')
    $snimky = @()
    foreach ($f in @(Get-ChildItem -LiteralPath $slozka -Filter '*.csv' -ErrorAction SilentlyContinue | Where-Object { $_.BaseName -ge $mez -and $_.BaseName -lt $script:Den } | Sort-Object BaseName)) {
        $mapa = @{}
        foreach ($r in @(Import-Csv -LiteralPath $f.FullName -Delimiter ';' -Encoding UTF8)) { $mapa["$($r.account_id)"] = $r }
        $snimky += [pscustomobject]@{ den = $f.BaseName; mapa = $mapa }
    }
    # nahodne bitvy jdou doplnit i z celkovych poctu bitev v data\bitvy (sbiraji se driv nez nase snimky)
    $bitvy = @()
    foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path (Split-Path $slozka) 'bitvy') -Filter '????-??-??.csv' -ErrorAction SilentlyContinue | Where-Object { $_.BaseName -ge $mez -and $_.BaseName -lt $script:Den } | Sort-Object BaseName)) {
        $mapa = @{}
        foreach ($radek in [IO.File]::ReadAllLines($f.FullName)) { $c = $radek.Split(';'); $mapa[$c[0]] = $c[1] }
        $bitvy += [pscustomobject]@{ den = $f.BaseName; mapa = $mapa }
    }
    foreach ($h in @($hraci)) {
        $dn30 = $null; $odDne = $null
        $n30 = $null; $o30 = $null; $s30 = $null; $d30 = $null
        if ($h.PSObject.Properties['nahodne']) {
            foreach ($s in $snimky) {
                $r = $s.mapa["$($h.account_id)"]
                if ($r) {
                    $n30 = [int]$h.nahodne - [int]$r.nahodne
                    $o30 = [int]$h.ofenzivy - [int]$r.ofenzivy
                    $s30 = [int]$h.sarvatky - [int]$r.sarvatky
                    $d30 = ([datetime]$script:Den - [datetime]$s.den).Days
                    $odDne = $s.den; $dn30 = $d30
                    break
                }
            }
        }
        # starsi udaj o celkovych bitvach ma prednost pred kratsim nasim snimkem
        foreach ($b in $bitvy) {
            if ($odDne -and $b.den -ge $odDne) { break }
            $pred = $b.mapa["$($h.account_id)"]
            if ($pred -and $h.bitvy) {
                $n30 = [Math]::Max(0, [int]$h.bitvy - [int]$pred)
                $dn30 = ([datetime]$script:Den - [datetime]$b.den).Days
                break
            }
        }
        $h | Add-Member -NotePropertyName dn30 -NotePropertyValue $dn30 -Force
        $h | Add-Member -NotePropertyName n30 -NotePropertyValue $n30 -Force
        $h | Add-Member -NotePropertyName o30 -NotePropertyValue $o30 -Force
        $h | Add-Member -NotePropertyName s30 -NotePropertyValue $s30 -Force
        $h | Add-Member -NotePropertyName d30 -NotePropertyValue $d30 -Force
    }
}

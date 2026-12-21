# Zobrazeni aktualnich clenu jednoho klanu se stejnymi statistikami jako u volnych hracu.
$GowayId = 500192303
$GowayTag = 'GOWAY'

# seznam clenu se bere pri kazde aktualizaci, statistiky se obnovuji jednou denne
function Update-Goway($dataDir) {
    $soubor = Join-Path $dataDir 'goway.json'
    $ulozene = Read-Hraci $soubor
    $info = (Get-Api 'wot/clans/info' @{ clan_id = $GowayId; fields = 'tag,name,members.account_id,members.account_name,members.role' })."$GowayId"
    if (-not $info -or -not $info.members) { throw 'Klan GOWAY se nepodařilo načíst.' }
    $clenove = @{}
    foreach ($m in @($info.members)) { $clenove["$($m.account_id)"] = $m }
    # kdo odesel z klanu, z prehledu mizi
    foreach ($id in @($ulozene.Keys)) { if (-not $clenove[$id]) { $ulozene.Remove($id) } }

    $stare = @($clenove.Keys | Where-Object { -not $ulozene[$_] -or $ulozene[$_].den -ne $script:Den -or $ulozene[$_].wn8v -ne 6 -or -not $ulozene[$_].PSObject.Properties['ofenzivy'] })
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
                $u = (Get-Api 'wot/account/info' @{ account_id = $id; fields = 'nickname,global_rating,last_battle_time,statistics.all.battles,statistics.all.wins,statistics.all.battle_avg_xp,statistics.stronghold_defense.battles' })."$id"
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
                    sx = [int](@($t | Where-Object { $_ -and $tanky[[int]$_.tank_id].tier -eq 10 } | ForEach-Object { [int]$_.stronghold_skirmish.battles }) | Measure-Object -Sum).Sum
                    br = $g.br; dravec = $g.dravec; vict = $g.vict
                }
            } catch { Write-Warning "Člen GOWAY $id se nepodařilo načíst: $($_.Exception.Message)" }
        }
    }
    # role se bere z aktualniho seznamu clenu pri kazdem behu
    foreach ($id in @($ulozene.Keys)) {
        if ($clenove[$id]) { $ulozene[$id] | Add-Member -NotePropertyName role -NotePropertyValue $clenove[$id].role -Force }
    }
    Save-Text $soubor (ConvertTo-Json -Depth 4 -Compress -InputObject $ulozene)
    Write-Goway @($ulozene.Values) $info
}

function Write-Goway($hraci, $info) {
    $data = ConvertTo-Json -Depth 4 -Compress -InputObject @{ aktualizace = (Get-Date -Format 'd. M. yyyy HH:mm'); klan = @{ tag = $info.tag; nazev = $info.name }; hraci = @($hraci) }
    $sablona = Get-Content -LiteralPath (Join-Path $Slozka 'goway-sablona.html') -Raw -Encoding UTF8
    Save-Text (Join-Path $Slozka 'goway.html') $sablona.Replace('/*DATA*/null', $data.Replace('<', '\u003c'))
}

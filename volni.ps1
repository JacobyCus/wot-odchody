# CZ/SK hraci bez klanu: ti, kdo odesli ze sledovanych klanu a zatim nikam nevstoupili.

function Get-Tanky {
    $tanky = @{}
    for ($strana = 1; $strana -le 30; $strana++) {
        $data = Get-Api 'wot/encyclopedia/vehicles' @{ fields = 'tier,short_name'; limit = 100; page_no = $strana }
        $polozky = @($data.PSObject.Properties)
        foreach ($p in $polozky) { $tanky[[int]$p.Name] = $p.Value }
        if ($polozky.Count -lt 100) { break }
    }
    return $tanky
}

# pocty tanku podle tieru a vybrane odmenove tanky (podle odehranych vozidel)
function Get-Garaz($odehrane, $tanky) {
    $g = @{ tx = 0; t8 = 0; t6 = 0; o279 = $false; o907 = $false; chf = $false; br = $false; dravec = $false; vict = $false }
    foreach ($t in @($odehrane)) {
        if (-not $t) { continue }
        $v = $tanky[[int]$t.tank_id]
        if (-not $v) { continue }
        if ($v.short_name -eq 'Black Rock') { $g.br = $true }
        if ($v.short_name -eq 'Dravec') { $g.dravec = $true }
        if ($v.short_name -eq 'Victorious') { $g.vict = $true }
        if ($v.tier -eq 10) {
            $g.tx++
            if ($v.short_name -match '279') { $g.o279 = $true }
            if ($v.short_name -match '\b907\b') { $g.o907 = $true }
            # jen T95/FV4201 Chieftain; Chieftain Mk. 6 se nepocita
            if ([int]$t.tank_id -eq 57937) { $g.chf = $true }
        }
        if ($v.tier -eq 8) { $g.t8++ }
        if ($v.tier -eq 6) { $g.t6++ }
    }
    return $g
}

# kolik minut smi jeden beh obnovovat statistiky volnych hracu; na zbytek dojde v dalsich bezich
$VolniMinutNaBeh = 15

# statistiky se obnovuji jednou denne
function Update-Volni($hraci, $dataDir, $recent, $tomato) {
    $soubor = Join-Path $dataDir 'volni.json'
    $volni = Read-Hraci $soubor
    $ids = @($hraci.Keys | Where-Object { -not $hraci[$_].clan_id })
    $bezKlanu = @{}
    foreach ($id in $ids) { $bezKlanu[$id] = $true }
    foreach ($id in @($volni.Keys)) { if (-not $bezKlanu[$id]) { $volni.Remove($id) } }

    $stare = @($ids | Where-Object { -not $volni[$_] -or $volni[$_].den -ne $script:Den -or -not $volni[$_].PSObject.Properties['klanu'] -or $volni[$_].wn8v -ne 6 -or -not $volni[$_].posledni -or -not $volni[$_].PSObject.Properties['ofenzivy'] -or $volni[$_].garazv -ne 3 })
    if ($stare.Count) {
        $exp = Get-ExpHodnoty
        $tanky = Get-Tanky
        $klany = Read-Klany $dataDir
        # WTR se da zjistit po 100 hracich najednou
        $wtr = @{}
        for ($i = 0; $i -lt $stare.Count; $i += 100) {
            $davka = $stare[$i..([Math]::Min($i + 99, $stare.Count - 1))] -join ','
            $data = Get-Api 'wot/account/wtr' @{ account_id = $davka }
            foreach ($p in $data.PSObject.Properties) { if ($p.Value) { $wtr[$p.Name] = $p.Value.rating } }
        }
        # nejdriv ti, kdo jeste nemaji zadne udaje, pak od nejstarsich; cely seznam by se do limitu behu nevesel
        $stare = @($stare | Sort-Object { "$($volni[$_].den)" })
        $stopky = [Diagnostics.Stopwatch]::StartNew()
        $hotovo = 0
        foreach ($id in $stare) {
            if ($stopky.Elapsed.TotalMinutes -ge $VolniMinutNaBeh) {
                Write-Host "Volní hráči: obnoveno $hotovo z $($stare.Count), zbytek v dalších bězích."
                break
            }
            $hotovo++
            try {
                $u = (Get-Api 'wot/account/info' @{ account_id = $id; fields = 'nickname,global_rating,last_battle_time,statistics.all.battles,statistics.all.wins,statistics.all.battle_avg_xp,statistics.stronghold_defense.battles' })."$id"
                if (-not $u -or -not $u.statistics.all.battles) { continue }
                $t = (Get-Api 'wot/tanks/stats' @{ account_id = $id; fields = 'tank_id,all.battles,stronghold_skirmish.battles' })."$id"
                $g = Get-Garaz $t $tanky
                # v kolika ruznych CZ/SK klanech uz byl
                $historie = @((Get-Api 'wot/clans/memberhistory' @{ account_id = $id })."$id" | Where-Object { $_ } | ForEach-Object { "$($_.clan_id)" } | Sort-Object -Unique)
                $pocetKlanu = @($historie | Where-Object { $klany.Contains($_) -and $klany[$_].czsk -eq 'ano' }).Count
                $s = $u.statistics.all
                $volni[$id] = [pscustomobject]@{
                    den = $script:Den; account_id = [long]$id; jmeno = $u.nickname; bitvy = $s.battles
                    winrate = [Math]::Round(100.0 * $s.wins / $s.battles, 2); wn8 = (Get-Wn8Hrac $id $exp); wn8v = 6
                    posledni = (Get-Den ([DateTimeOffset]::FromUnixTimeSeconds([long]$u.last_battle_time).LocalDateTime))
                    gr = $u.global_rating; wtr = $wtr[$id]; xp = $s.battle_avg_xp; tx = $g.tx; t8 = $g.t8; t6 = $g.t6
                    o279 = $g.o279; o907 = $g.o907; chf = $g.chf; garazv = 3
                    klanu = $pocetKlanu; ofenzivy = [int]$u.statistics.stronghold_defense.battles
                    sx = [int](@($t | Where-Object { $_ -and $tanky[[int]$_.tank_id].tier -eq 10 } | ForEach-Object { [int]$_.stronghold_skirmish.battles }) | Measure-Object -Sum).Sum; br = $g.br; dravec = $g.dravec; vict = $g.vict
                }
            } catch { Write-Warning "Volný hráč $id se nepodařilo načíst: $($_.Exception.Message)" }
        }
    }
    # WN8 za posledni dny se prepise pri kazdem behu z nocniho sberu
    if ($recent.Count) {
        foreach ($id in @($volni.Keys)) { Set-Recent $volni[$id] $(if ($recent[$id]) { $recent[$id] } else { @($id, '', '', '', '', '', '') }) }
    }
    foreach ($id in @($volni.Keys)) { if ($tomato -and $tomato[$id]) { Set-Tomato $volni[$id] $tomato[$id] } }
    Save-Text $soubor (ConvertTo-Json -Depth 4 -Compress -InputObject $volni)
    # na strance jen hraci s aspon 500 bitvami (data se sbiraji dal pro vsechny)
    Write-Nabor @($volni.Values | Where-Object { $_.bitvy -ge 500 }) (Join-Path $dataDir 'bitvy')
}

function Write-Nabor($hraci, $slozkaBitev) {
    Add-Aktivita $hraci $slozkaBitev @(7, 14, 30, 60)
    $data = ConvertTo-Json -Depth 4 -Compress -InputObject @{ aktualizace = (Get-Date -Format 'd. M. yyyy HH:mm'); hraci = @($hraci) }
    $sablona = Get-Content -LiteralPath (Join-Path $Slozka 'nabor-sablona.html') -Raw -Encoding UTF8
    Save-Text (Join-Path $Slozka 'nabor.html') $sablona.Replace('/*DATA*/null', $data.Replace('<', '\u003c'))
}

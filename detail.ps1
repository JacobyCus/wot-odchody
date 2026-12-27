# Udaje pro detail hrace: statistiky, historie klanu a pocty bitev za obdobi.

# jednou denne ulozi pocet bitev vsech sledovanych hracu; z rozdilu se pocita aktivita
function Save-Bitvy($ids, $slozkaBitev) {
    New-Item -ItemType Directory -Force $slozkaBitev | Out-Null
    $ids = @($ids | Sort-Object -Unique)
    # posledni zname prezdivky; kdyz se nektera zmeni, stara se zapamatuje
    $jmena = @{}
    # staci par poslednich dni; cist vsech az 70 souboru by beh zbytecne zdrzovalo
    foreach ($f in @(Get-ChildItem -LiteralPath $slozkaBitev -Filter '????-??-??.csv' | Sort-Object BaseName | Select-Object -Last 3)) {
        foreach ($radek in [IO.File]::ReadAllLines($f.FullName)) {
            $c = $radek.Split(';')
            if ($c.Count -ge 3) { $jmena[$c[0]] = $c[2] }
        }
    }
    $prezdivkySoubor = Join-Path (Split-Path $slozkaBitev) 'prezdivky.json'
    $prezdivky = Read-Hraci $prezdivkySoubor
    $radky = New-Object Collections.Generic.List[string]
    for ($i = 0; $i -lt $ids.Count; $i += 100) {
        $davka = $ids[$i..([Math]::Min($i + 99, $ids.Count - 1))] -join ','
        $data = Get-Api 'wot/account/info' @{ account_id = $davka; fields = 'nickname,statistics.all.battles' }
        foreach ($p in $data.PSObject.Properties) {
            if (-not $p.Value) { continue }
            $nick = $p.Value.nickname
            $radky.Add("$($p.Name);$($p.Value.statistics.all.battles);$nick")
            if ($jmena[$p.Name] -and $jmena[$p.Name] -cne $nick) {
                $prezdivky[$p.Name] = @(@($jmena[$p.Name]) + @($prezdivky[$p.Name]) | Where-Object { $_ } | Select-Object -Unique)
            }
        }
    }
    Save-Text (Join-Path $slozkaBitev "$(Get-Den).csv") ($radky -join "`n")
    Save-Text $prezdivkySoubor (ConvertTo-Json -Depth 3 -Compress -InputObject $prezdivky)
    # starsi nez 70 dni uz potreba nejsou
    $mez = Get-Den -posunDni -70
    Get-ChildItem -LiteralPath $slozkaBitev -Filter '????-??-??.csv' | Where-Object { $_.BaseName -lt $mez } | Remove-Item
}

function Read-Bitvy($soubor) {
    $mapa = @{}
    foreach ($radek in [IO.File]::ReadAllLines($soubor)) {
        $c = $radek.Split(';')
        $mapa[$c[0]] = [int]$c[1]
    }
    return $mapa
}

# bitvy za 7, 30 a 60 dni; dokud tak stara data nejsou, zustane prazdne
function Add-Aktivita($odchody, $slozkaBitev, $intervaly = @(7, 30, 60)) {
    $soubory = @(Get-ChildItem -LiteralPath $slozkaBitev -Filter '????-??-??.csv' -ErrorAction SilentlyContinue | Sort-Object BaseName)
    if (-not $soubory.Count) { return }
    $ted = Read-Bitvy $soubory[-1].FullName
    $prezdivky = Read-Hraci (Join-Path (Split-Path $slozkaBitev) 'prezdivky.json')
    $obdobi = @{}
    foreach ($dni in $intervaly) {
        $mez = Get-Den -posunDni (-$dni)
        $stary = @($soubory | Where-Object { $_.BaseName -le $mez })
        # o vic nez par dni starsi soubor by obdobi zkreslil
        if ($stary.Count -and $stary[-1].BaseName -ge (Get-Den -posunDni (-$dni - 3))) {
            $obdobi[$dni] = Read-Bitvy $stary[-1].FullName
        }
    }
    foreach ($o in @($odchody)) {
        $id = "$($o.account_id)"
        foreach ($dni in $intervaly) {
            $rozdil = $null
            if ($obdobi[$dni] -and $ted.ContainsKey($id) -and $obdobi[$dni].ContainsKey($id)) { $rozdil = $ted[$id] - $obdobi[$dni][$id] }
            $o | Add-Member -NotePropertyName "d$dni" -NotePropertyValue $rozdil -Force
        }
        $o | Add-Member -NotePropertyName prezdivky -NotePropertyValue @($prezdivky[$id] | Where-Object { $_ }) -Force
        $o | Add-Member -NotePropertyName od_data -NotePropertyValue $soubory[0].BaseName -Force
    }
}

# doplni statistiky, nazev klanu a historii klanu tem, kdo je jeste nemaji
function Add-Detail($odchody) {
    $chybi = @($odchody | Where-Object { $_ -and -not $_.PSObject.Properties['historie'] })
    if (-not $chybi.Count) { return }

    $historie = @{}
    $statistiky = @{}
    $klanIds = @{}
    foreach ($o in $chybi) {
        $id = "$($o.account_id)"
        $s = (Get-Api 'wot/account/info' @{ account_id = $id; fields = 'statistics.all' })."$id".statistics.all
        if ($s -and $s.battles) {
            $statistiky[$id] = @{
                winrate = [Math]::Round(100.0 * $s.wins / $s.battles, 2)
                damage  = [Math]::Round($s.damage_dealt / $s.battles, 0)
                kills   = [Math]::Round($s.frags / $s.battles, 2)
                spotted = [Math]::Round($s.spotted / $s.battles, 2)
                defend  = [Math]::Round($s.dropped_capture_points / $s.battles, 2)
            }
        }
        $h = @((Get-Api 'wot/clans/memberhistory' @{ account_id = $id })."$id" | Where-Object { $_ } | Sort-Object left_at -Descending)
        $historie[$id] = $h
        foreach ($z in $h) { $klanIds["$($z.clan_id)"] = $true }
    }

    $klany = @{}
    $vse = @($klanIds.Keys)
    for ($i = 0; $i -lt $vse.Count; $i += 100) {
        $davka = $vse[$i..([Math]::Min($i + 99, $vse.Count - 1))] -join ','
        $data = Get-Api 'wot/clans/info' @{ clan_id = $davka; fields = 'tag,name,emblems.x32' }
        foreach ($p in $data.PSObject.Properties) { if ($p.Value) { $klany[$p.Name] = $p.Value } }
    }

    foreach ($o in $chybi) {
        $id = "$($o.account_id)"
        if ($statistiky[$id]) {
            foreach ($n in $statistiky[$id].Keys) { $o | Add-Member -NotePropertyName $n -NotePropertyValue $statistiky[$id][$n] -Force }
        }
        $videne = @{}
        $seznam = @()
        foreach ($z in $historie[$id]) {
            $k = $klany["$($z.clan_id)"]
            if (-not $k) { continue }
            if ($k.tag -eq $o.klan) { $o | Add-Member -NotePropertyName klan_nazev -NotePropertyValue $k.name -Force }
            if ($videne[$k.tag]) { continue }
            $videne[$k.tag] = $true
            $seznam += [pscustomobject]@{
                tag = $k.tag; nazev = $k.name; ikona = ("$($k.emblems.x32.portal)" -replace '^http:', 'https:')
                odesel = ([DateTimeOffset]::FromUnixTimeSeconds($z.left_at)).LocalDateTime.ToString('d. M. yyyy')
            }
        }
        $o | Add-Member -NotePropertyName historie -NotePropertyValue @($seznam) -Force
    }
}

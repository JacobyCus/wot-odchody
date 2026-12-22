# Historie klanu hracu z CZ/SK klanu. Dotaz je po jednom hraci, proto bezi ve vice castech soucasne.
param([int]$Cast = 0, [int]$Casti = 1, [switch]$Zapsat)
$volby = @{ cast = $Cast; casti = $Casti; zapsat = [bool]$Zapsat }
. "$PSScriptRoot\odchody.ps1"

# radek souboru: id hrace;id klanu,id klanu
function Read-Historie($soubor) {
    $mapa = @{}
    if (Test-Path -LiteralPath $soubor) {
        foreach ($radek in [IO.File]::ReadAllLines($soubor)) {
            $id, $klany = $radek.Split(';')
            if ($id) { $mapa[$id] = "$klany" }
        }
    }
    return $mapa
}

# projde svou cast dosud neprojitych hracu a prubezne zapisuje do $vystup
function Get-HistorieHracu($dataDir, $hotovo, $vystup, $cast, $casti) {
    $klany = Read-Klany $dataDir
    $stav = Read-Json (Join-Path $dataDir 'clenove.json')
    $zbyva = @(foreach ($p in $stav.PSObject.Properties) {
        $zaznam = $klany["$($p.Value.clan_id)"]
        if ($zaznam -and $zaznam.czsk -eq 'ano') {
            foreach ($c in $p.Value.clenove) {
                $id = [long]$c.account_id
                if ($id % $casti -eq $cast -and -not $hotovo.ContainsKey("$id")) { "$id" }
            }
        }
    })
    Write-Host "Část $($cast + 1)/${casti}: hráčů k projití $($zbyva.Count)"
    [IO.File]::WriteAllText($vystup, '')
    $radky = New-Object Collections.Generic.List[string]
    $chyby = 0; $n = 0
    foreach ($id in $zbyva) {
        try {
            $h = (Get-Api 'wot/clans/memberhistory' @{ account_id = $id })."$id"
            $chyby = 0
            $radky.Add("$id;$((@($h | ForEach-Object { $_.clan_id } | Where-Object { $_ } | Sort-Object -Unique)) -join ',')")
        } catch {
            # jeden vadny ucet nevadi, ale rada chyb znamena vypadek
            if (++$chyby -ge 20) { Write-Warning "Historie přerušena: $($_.Exception.Message)"; break }
        }
        if ($radky.Count -ge 500) { [IO.File]::AppendAllLines($vystup, $radky); $radky.Clear() }
        if (++$n % 2000 -eq 0) { Write-Host "Projito $n z $($zbyva.Count)" }
    }
    [IO.File]::AppendAllLines($vystup, $radky)
}

# klan, kterym proslo aspon 10 nasich hracu, navrhne ke kontrole; pokud se v klanu mluvi cesky ci slovensky, je rovnou sledovany
function Add-ZHistorie($dataDir, $historie) {
    $klany = Read-Klany $dataDir
    $pocty = @{}
    foreach ($radek in $historie.Values) {
        # pocita se i klan, ktery uz je jen navrzeny ke kontrole; sledovane ('ano') a vyloucene ('ne') se preskakuji
        foreach ($k in $radek.Split(',')) { if ($k -and (-not $klany.Contains($k) -or $klany[$k].czsk -eq 'mozna')) { $pocty[$k]++ } }
    }
    $kandidati = @($pocty.Keys | Where-Object { $pocty[$_] -ge 10 })
    $pridano = 0
    for ($i = 0; $i -lt $kandidati.Count; $i += 100) {
        $davka = $kandidati[$i..([Math]::Min($i + 99, $kandidati.Count - 1))] -join ','
        $data = Get-Api 'wot/clans/info' @{ clan_id = $davka; fields = 'tag,name,members_count' }
        foreach ($p in $data.PSObject.Properties) {
            $k = $p.Value
            $jistota = 'mozna'; $duvod = "prošlo jím $($pocty[$p.Name]) hráčů z CZ/SK klanů"
            # hned se zkontroluje jazyk klanu: cestina nebo slovenstina = rovnou sledovany
            # stejna pravidla jako u nocniho pruchodu: pauza, a pri odmitnuti zastavit a dal se neptat
            $stop = Join-Path $dataDir 'jazyky-stop.txt'
            if ($k -and -not (Test-Path -LiteralPath $stop)) {
                Start-Sleep -Milliseconds (Get-Random -Minimum 3000 -Maximum 5000)
                try { $j = @(Get-JazykyKlanu $p.Name); if ($j -contains 'cs' -or $j -contains 'sk') { $jistota = 'ano'; $duvod = 'jazyk klanu: ' + (Get-JazykPopis $j) } }
                catch {
                    if ([int]$_.Exception.Response.StatusCode -ne 404) {
                        [IO.File]::WriteAllText($stop, "$(Get-Date -Format s) klan $($p.Name), $($_.Exception.Message)")
                        Write-Warning "Zjišťování jazyka zastaveno: $($_.Exception.Message)"
                    }
                }
            }
            if ($k -and $k.members_count -gt 0 -and (Add-Klan $klany $p.Name $k.tag $k.name $k.members_count $jistota $duvod)) { $pridano++ }
        }
    }
    Save-Klany $klany $dataDir
    Write-Host "Z historie nově navrženo: $pridano"
}

if ($MyInvocation.InvocationName -ne '.') {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $ProgressPreference = 'SilentlyContinue'
    $ErrorActionPreference = 'Stop'
    $script:Klic = (Read-Nastaveni (Join-Path $Slozka 'nastaveni.txt')).klic
    $dataDir = Join-Path $Slozka 'data'
    $historie = Read-Historie (Join-Path $Slozka 'hist\historie.txt')
    if ($volby.zapsat) { Add-ZHistorie $dataDir $historie }
    else { Get-HistorieHracu $dataDir $historie (Join-Path $Slozka "cast-$($volby.cast).txt") $volby.cast $volby.casti }
}

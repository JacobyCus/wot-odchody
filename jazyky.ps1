# Nocni pruchod vsech klanu: jazyk z profilu klanu (verejny dotaz stranky klanu, bez klice).
#   -Seznam   vypise id klanu z API (potrebuje klic)
#   bez prepinace   projde dnesni davku klanu (viz Select-Dnesni)
#   -Zapsat   slozi vysledky do data\jazyky.csv a navrzene klany s cestinou ci slovenstinou povysi na sledovane
param([switch]$Seznam, [switch]$Zapsat, [int]$MinClenu = 2)
$volby = @{ seznam = [bool]$Seznam; zapsat = [bool]$Zapsat; minimum = $MinClenu }
. "$PSScriptRoot\odchody.ps1"

function Save-SeznamKlanu($minimum) {
    $ids = New-Object Collections.Generic.List[object]
    for ($strana = 1; ; $strana++) {
        $klany = @(Get-Api 'wot/clans/list' @{ page_no = $strana; limit = 100; fields = 'clan_id,tag,name,members_count' } | ForEach-Object { $_ })
        foreach ($k in $klany) { if ($k.members_count -ge $minimum) { $ids.Add([pscustomobject]@{ clan_id = $k.clan_id; tag = $k.tag; nazev = $k.name; clenu = $k.members_count }) } }
        if ($strana % 100 -eq 0) { Write-Host "Seznam klanů: strana $strana, vybráno $($ids.Count)" }
        if ($klany.Count -lt 100) { break }
    }
    $ids | Export-Csv -LiteralPath (Join-Path $Slozka 'jazyky-ids.csv') -Delimiter ';' -Encoding UTF8 -NoTypeInformation
    Write-Host "Klanů k projití: $($ids.Count)"
}

# dnesni davka: klany od 5 clenu se projdou za 30 noci, pak prijdou na radu male (2-4 clenove)
# v davkach nejvys 2725 klanu za noc, aby se pocet dotazu za noc nezvysil; pak zase od zacatku
function Select-Dnesni($ids, $dnes) {
    $velke = @($ids | Where-Object { [int]$_.clenu -ge 5 })
    $male = @($ids | Where-Object { [int]$_.clenu -lt 5 })
    $den = ($dnes.Date - [datetime]'2025-12-31').Days   # pocita se dal i pres Novy rok
    $nociMale = [int][Math]::Ceiling($male.Count / 2725.0)
    $skupina = $velke; $cast = $den % 30; $casti = 30; $popis = 'od 5 členů'
    # male klany poprve od 22. 1. 2027, az dobehne rozdelany pruchod velkych
    $p = $den - 387
    if ($nociMale -and $p -ge 0 -and ($p % ($nociMale + 30)) -lt $nociMale) {
        $skupina = $male; $cast = $p % ($nociMale + 30); $casti = $nociMale; $popis = '2-4 členové'
    }
    Write-Host "Klany ${popis}, část $($cast + 1)/$casti"
    return @(for ($i = $cast; $i -lt $skupina.Count; $i += $casti) { $skupina[$i] })
}

function Get-JazykyCast {
    $vystup = Join-Path $Slozka 'jazyky-cast-dnes.csv'
    [IO.File]::WriteAllText($vystup, '')
    $moje = @(Select-Dnesni (Import-Csv -LiteralPath (Join-Path $Slozka 'jazyky-ids.csv') -Delimiter ';' -Encoding UTF8) (Get-Date))
    Write-Host "Dnes projdu klanů: $($moje.Count)"
    $radky = New-Object Collections.Generic.List[string]
    $start = Get-Date; $vypadky = 0; $n = 0
    foreach ($k in $moje) {
        if (((Get-Date) - $start).TotalMinutes -gt 300) { Write-Warning 'Časový limit části, zbytek zítra.'; break }
        try {
            $j = @(Get-JazykyKlanu $k.clan_id)
            $vypadky = 0
            $radky.Add("$($k.clan_id);$($j -join ',')")
        } catch {
            $kod = [int]$_.Exception.Response.StatusCode
            # zaniklý klan (404) nevadi; jina chybova odpoved nebo stranka bez udaju o klanu (napr. kontrola proti botum)
            # muze znamenat odmitnuti, proto se hned konci a nic se nezkousi znovu; bez odpovedi az po trech za sebou
            if ($kod -eq 404) { $vypadky = 0; $radky.Add("$($k.clan_id);") }
            elseif ($kod -or "$($_.Exception.Message)" -match 'bez údajů o klanu' -or ++$vypadky -ge 3) {
                $duvod = "$(Get-Date -Format s) klan $($k.clan_id), HTTP $kod, $($_.Exception.Message)"
                [IO.File]::WriteAllText((Join-Path $Slozka 'jazyky-stop.txt'), $duvod)
                Write-Warning "Průchod zastaven: $duvod"
                break
            }
        }
        if ($radky.Count -ge 500) { [IO.File]::AppendAllLines($vystup, $radky); $radky.Clear() }
        if (++$n % 2000 -eq 0) { Write-Host "Projito $n z $($moje.Count)" }
        # siroky rozestup, at stranku zbytecne nezatezujeme
        Start-Sleep -Milliseconds (Get-Random -Minimum 3000 -Maximum 5000)
    }
    [IO.File]::AppendAllLines($vystup, $radky)
}

function Save-Jazyky($dataDir) {
    $info = @{}
    foreach ($r in Import-Csv -LiteralPath (Join-Path $Slozka 'jazyky-ids.csv') -Delimiter ';' -Encoding UTF8) { $info["$($r.clan_id)"] = $r }
    $jazyky = @{}
    foreach ($f in Get-ChildItem -LiteralPath (Join-Path $Slozka 'casti') -Filter 'jazyky-cast-*.csv' -ErrorAction SilentlyContinue) {
        foreach ($radek in [IO.File]::ReadAllLines($f.FullName)) {
            $id, $j = $radek.Split(';')
            if ($id) { $jazyky[$id] = "$j" }
        }
    }
    # zastaveni se ulozi do dat, dalsi noci se uz neprochazi, dokud se soubor nesmaze
    $stop = Join-Path $Slozka 'casti\jazyky-stop.txt'
    if (Test-Path -LiteralPath $stop) { Copy-Item -LiteralPath $stop -Destination (Join-Path $dataDir 'jazyky-stop.txt') -Force }
    $soubor = Join-Path $dataDir 'jazyky.csv'
    # klany, ktere se tentokrat neprosly (vypadek casti), zustanou z minula
    $vysledek = [ordered]@{}
    if (Test-Path -LiteralPath $soubor) {
        foreach ($r in Import-Csv -LiteralPath $soubor -Delimiter ';' -Encoding UTF8) { if (-not $jazyky.ContainsKey("$($r.clan_id)") -and $info.ContainsKey("$($r.clan_id)")) { $vysledek["$($r.clan_id)"] = $r } }
    }
    foreach ($id in $jazyky.Keys) {
        $j = @($jazyky[$id].Split(',') | Where-Object { $_ })
        if (($j -contains 'cs' -or $j -contains 'sk') -and $info.ContainsKey($id)) {
            $vysledek[$id] = [pscustomobject]@{ clan_id = $id; tag = $info[$id].tag; nazev = $info[$id].nazev; clenu = $info[$id].clenu; jazyky = (Get-JazykPopis $j) }
        }
    }
    @($vysledek.Values) | Export-Csv -LiteralPath "$soubor.tmp" -Delimiter ';' -Encoding UTF8 -NoTypeInformation
    Move-Item -LiteralPath "$soubor.tmp" -Destination $soubor -Force

    # navrzene klany, kde se mluvi cesky ci slovensky, se hned sleduji
    $klany = Read-Klany $dataDir
    $povyseno = 0
    foreach ($k in @($klany.Values | Where-Object { $_.czsk -eq 'mozna' })) {
        if ($vysledek.Contains("$($k.clan_id)")) { $k.czsk = 'ano'; $k.pridano = Get-Den; $k.duvod = 'jazyk klanu: ' + $vysledek["$($k.clan_id)"].jazyky; $povyseno++ }
    }
    if ($povyseno) { Save-Klany $klany $dataDir }
    Write-Host "Projito klanů: $($jazyky.Count), s češtinou či slovenštinou: $($vysledek.Count), návrhů povýšeno: $povyseno"
}

if ($MyInvocation.InvocationName -ne '.') {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $ProgressPreference = 'SilentlyContinue'
    $ErrorActionPreference = 'Stop'
    if ($volby.seznam) {
        $script:Klic = (Read-Nastaveni (Join-Path $Slozka 'nastaveni.txt')).klic
        Save-SeznamKlanu $volby.minimum
    }
    elseif ($volby.zapsat) { Save-Jazyky (Join-Path $Slozka 'data') }
    else { Get-JazykyCast }
}

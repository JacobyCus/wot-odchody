# Vlastni WN8 za poslednich 30 a 60 dni pro vsechny sledovane hrace (cleny klanu i volne), aby byl k dispozici hned pri odchodu.
# Jednou denne: u vsech nacte soucty z uctu, u tech, komu pribyly bitvy, i pocty bitev na tancich (po 100 hracich).
# Ve slozce recent (vetev "recent") je pro kazdou z 16 casti:
#   stav-XX.gz      posledni stav: id;od;bitvy;damage;spot;frags;obrana;vyhry;tank:bitvy ...
#   prirustky-XX.gz denni prirustky: den;id;bitvy;sTabulkou;damage;spot;frags;obrana;vyhry;eDmg;eSpot;eFrag;eDef;eWin
# a soubor vysledky.csv.gz: id;wn30;bitvy30;dni30;wn60;bitvy60;dni60
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\odchody.ps1"
$Casti = 16
$inv = [Globalization.CultureInfo]::InvariantCulture

function Read-Gz($cesta) {
    if (-not (Test-Path -LiteralPath $cesta)) { return }
    $proud = New-Object IO.Compression.GZipStream([IO.File]::OpenRead($cesta), [IO.Compression.CompressionMode]::Decompress)
    $cteni = New-Object IO.StreamReader($proud)
    try { while ($null -ne ($radek = $cteni.ReadLine())) { if ($radek) { $radek } } } finally { $cteni.Dispose() }
}

function Save-Gz($cesta, $radky) {
    $proud = New-Object IO.Compression.GZipStream([IO.File]::Create($cesta), [IO.Compression.CompressionMode]::Compress)
    $zapis = New-Object IO.StreamWriter($proud)
    try { foreach ($r in $radky) { $zapis.WriteLine($r) } } finally { $zapis.Dispose() }
}

# rozdil oproti minulemu stavu; $tanky = aktualni bitvy na tancich
function Get-Prirustek($stare, $s, $tanky, $exp) {
    $c = $stare.Split(';')
    $bitvy = [long]$s.battles - [long]$c[2]
    if ($bitvy -le 0) { return $null }
    $pred = @{}
    foreach ($p in $c[8].Split(' ')) { if ($p) { $t, $b = $p.Split(':'); $pred[[int]$t] = [long]$b } }
    $eDmg = 0.0; $eSpot = 0.0; $eFrag = 0.0; $eDef = 0.0; $eWin = 0.0; $celkem = 0; $sTabulkou = 0
    foreach ($t in $tanky) {
        $b = [long]$t.statistics.battles - [long]$pred[[int]$t.tank_id]
        if ($b -le 0) { continue }
        $celkem += $b
        $e = $exp[[int]$t.tank_id]
        if (-not $e) { continue }
        $sTabulkou += $b
        $eDmg += $e.expDamage * $b; $eSpot += $e.expSpot * $b; $eFrag += $e.expFrag * $b
        $eDef += $e.expDef * $b; $eWin += $e.expWinRate / 100.0 * $b
    }
    if (-not $sTabulkou) { return $null }
    # podil bitev bez ocekavanych hodnot se ze skutecnych souctu odecte pomerne
    $q = $sTabulkou / [double]$celkem
    $cisla = @(
        (($s.damage_dealt - [long]$c[3]) * $q), (($s.spotted - [long]$c[4]) * $q), (($s.frags - [long]$c[5]) * $q),
        (($s.dropped_capture_points - [long]$c[6]) * $q), (($s.wins - [long]$c[7]) * $q), $eDmg, $eSpot, $eFrag, $eDef, $eWin)
    return "$bitvy;$sTabulkou;" + (@($cisla | ForEach-Object { [Math]::Round($_, 3).ToString($inv) }) -join ';')
}

# WN8 z prirustku za poslednich $dni dni
function Get-ZPrirustku($radky, $dni) {
    $mez = Get-Den -posunDni (-$dni)
    $bitvy = 0; $soucet = @(0.0) * 10
    foreach ($r in $radky) {
        $c = $r.Split(';')
        if ($c[0] -le $mez) { continue }
        $bitvy += [int]$c[2]
        for ($i = 0; $i -lt 10; $i++) { $soucet[$i] += [double]::Parse($c[4 + $i], $inv) }
    }
    if (-not $bitvy -or $soucet[5] -le 0) { return $null }
    $pomery = 0..4 | ForEach-Object { $soucet[$_] / $soucet[5 + $_] }
    return @{ bitvy = $bitvy; wn8 = (Get-Wn8ZeSouctu @pomery) }
}

# dlouhy sber nesmi spadnout na kratkem vypadku API; davka, ktera neprojde ani potreti, se dozene dalsi den
function Get-ApiSber($metoda, $parametry) {
    for ($pokus = 1; $pokus -le 3; $pokus++) {
        try { $data = Get-Api $metoda $parametry; $script:Selhani = 0; return $data }
        catch {
            Write-Warning "Dotaz $metoda selhal ($pokus. pokus): $($_.Exception.Message)"
            if ($pokus -lt 3) { Start-Sleep -Seconds (30 * $pokus) }
        }
    }
    if (++$script:Selhani -ge 10) { throw 'Wargaming API opakovaně neodpovídá, sběr končí.' }
    return $null
}

# zpracuje jednu cast hracu; vraci radky vysledku
function Update-Cast($ids, $cislo, $cil, $exp) {
    $xx = '{0:d2}' -f $cislo
    $stav = @{}
    foreach ($r in Read-Gz (Join-Path $cil "stav-$xx.gz")) { $stav[$r.Split(';')[0]] = $r }
    $mez = Get-Den -posunDni -60
    $prirustky = @{}
    foreach ($r in Read-Gz (Join-Path $cil "prirustky-$xx.gz")) {
        $den, $id = $r.Split(';')[0, 1]
        if ($den -le $mez) { continue }
        if (-not $prirustky[$id]) { $prirustky[$id] = New-Object Collections.Generic.List[string] }
        $prirustky[$id].Add($r)
    }

    $zmenene = New-Object Collections.Generic.List[string]
    $ucty = @{}
    for ($i = 0; $i -lt $ids.Count; $i += 100) {
        $davka = $ids[$i..([Math]::Min($i + 99, $ids.Count - 1))] -join ','
        $data = Get-ApiSber 'wot/account/info' @{ account_id = $davka; fields = 'statistics.all.battles,statistics.all.damage_dealt,statistics.all.spotted,statistics.all.frags,statistics.all.dropped_capture_points,statistics.all.wins' }
        if (-not $data) { continue }
        foreach ($p in $data.PSObject.Properties) {
            if (-not $p.Value -or -not $p.Value.statistics.all.battles) { continue }
            $s = $p.Value.statistics.all
            if ($stav[$p.Name] -and [long]$stav[$p.Name].Split(';')[2] -eq $s.battles) { continue }
            $ucty[$p.Name] = $s
            $zmenene.Add($p.Name)
        }
    }

    for ($i = 0; $i -lt $zmenene.Count; $i += 100) {
        $davka = @($zmenene[$i..([Math]::Min($i + 99, $zmenene.Count - 1))])
        $data = Get-ApiSber 'wot/account/tanks' @{ account_id = ($davka -join ','); fields = 'tank_id,statistics.battles' }
        if (-not $data) { continue }
        foreach ($id in $davka) {
            $tanky = @($data.$id | Where-Object { $_ })
            if (-not $tanky.Count) { continue }
            $s = $ucty[$id]
            $od = $script:Den
            if ($stav[$id]) {
                $od = $stav[$id].Split(';')[1]
                $p = Get-Prirustek $stav[$id] $s $tanky $exp
                if ($p) {
                    if (-not $prirustky[$id]) { $prirustky[$id] = New-Object Collections.Generic.List[string] }
                    $prirustky[$id].Add("$($script:Den);$id;$p")
                }
            }
            $seznam = @($tanky | ForEach-Object { "$($_.tank_id):$($_.statistics.battles)" }) -join ' '
            $stav[$id] = "$id;$od;$($s.battles);$($s.damage_dealt);$($s.spotted);$($s.frags);$($s.dropped_capture_points);$($s.wins);$seznam"
        }
    }

    Save-Gz (Join-Path $cil "stav-$xx.gz") $stav.Values
    Save-Gz (Join-Path $cil "prirustky-$xx.gz") @($prirustky.Values | ForEach-Object { $_ })

    Write-Host "Část $($cislo + 1)/${Casti}: hráčů $($ids.Count), hrálo od minula $($zmenene.Count)"
    foreach ($id in $prirustky.Keys) {
        if (-not $stav[$id]) { continue }
        $od = $stav[$id].Split(';')[1]
        $stari = ([datetime]$script:Den - [datetime]$od).Days
        $pole = @($id)
        foreach ($dni in 30, 60) {
            # 60 dni ma smysl az kdyz sahame dal nez 30
            $v = if ($dni -eq 60 -and $stari -le 30) { $null } else { Get-ZPrirustku $prirustky[$id] $dni }
            $pole += if ($v) { $v.wn8, $v.bitvy, [Math]::Min($dni, $stari) } else { '', '', '' }
        }
        if ("$($pole[1])$($pole[4])") { $pole -join ';' }
    }
}

# $cil se nesmi jmenovat $slozka: to je slozka programu, kterou pouziva odchody.ps1
function Invoke-Sber($dataDir, $cil) {
    New-Item -ItemType Directory -Force $cil | Out-Null
    $script:Den = Get-Den
    $exp = Get-ExpHodnoty
    if (-not $exp.Count) { throw 'Chybí tabulka očekávaných hodnot.' }
    $vsichni = @{}
    foreach ($k in (Read-Json (Join-Path $dataDir 'clenove.json')).PSObject.Properties) { foreach ($c in $k.Value.clenove) { $vsichni["$($c.account_id)"] = $true } }
    foreach ($id in (Read-Hraci (Join-Path $dataDir 'hraci.json')).Keys) { $vsichni["$id"] = $true }
    $rozdeleni = @{}
    foreach ($id in $vsichni.Keys) {
        $c = [int]([long]$id % $Casti)
        if (-not $rozdeleni[$c]) { $rozdeleni[$c] = New-Object Collections.Generic.List[string] }
        $rozdeleni[$c].Add($id)
    }
    Write-Host "Sledovaných hráčů: $($vsichni.Count)"
    $vysledky = New-Object Collections.Generic.List[string]
    for ($c = 0; $c -lt $Casti; $c++) {
        foreach ($r in Update-Cast @($rozdeleni[$c] | Where-Object { $_ }) $c $cil $exp) { $vysledky.Add($r) }
    }
    Save-Gz (Join-Path $cil 'vysledky.csv.gz') $vysledky
    Write-Host "Hotovo. Hráčů s WN8 za poslední dny: $($vysledky.Count)"
}

if ($MyInvocation.InvocationName -ne '.') {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $ProgressPreference = 'SilentlyContinue'
    $script:Klic = (Read-Nastaveni (Join-Path $Slozka 'nastaveni.txt')).klic
    Invoke-Sber (Join-Path $Slozka 'data') (Join-Path $Slozka 'recent')
}

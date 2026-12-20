# Tydenni doplneni CZ/SK klanu: popisky a prezdivky vsech klanu, pak po castech historie hracu.
param([int]$HracuNaBeh = 15000)
$limit = $HracuNaBeh
. "$PSScriptRoot\najit-klany.ps1"

function Test-JmenoCzSk($jmeno) {
    return $jmeno -match '^(cz|cze|svk)_|_(cz|sk|cze|svk|czsk)_*\d{0,4}_*$|czech|slovak|czsk'
}

# popisek (jiste i nejiste) a podil CZ/SK prezdivek (jen navrh)
function Add-ZeVsechKlanu($klany, $minimum = 5) {
    $ids = New-Object Collections.Generic.List[string]
    for ($strana = 1; ; $strana++) {
        $cast = @(Get-Api 'wot/clans/list' @{ page_no = $strana; limit = 100; fields = 'clan_id,members_count' } | ForEach-Object { $_ })
        foreach ($k in $cast) { if ($k.members_count -ge $minimum) { $ids.Add("$($k.clan_id)") } }
        if ($cast.Count -lt 100) { break }
    }
    Write-Host "Klanů k prohledání: $($ids.Count)"

    $pridano = 0
    for ($i = 0; $i -lt $ids.Count; $i += 100) {
        $davka = $ids.GetRange($i, [Math]::Min(100, $ids.Count - $i)) -join ','
        $data = Get-Api 'wot/clans/info' @{ clan_id = $davka; fields = 'tag,name,motto,description,members_count,members.account_name' }
        foreach ($p in $data.PSObject.Properties) {
            $k = $p.Value
            if (-not $k) { continue }
            $v = Test-CzSk $k.tag $k.name "$($k.motto) $($k.description)"
            if (-not $v -or $v[0] -ne 'ano') {
                $nicky = @($k.members | Where-Object { $_ -and (Test-JmenoCzSk $_.account_name) }).Count
                if ($nicky -ge 3 -and $nicky -ge 0.3 * $k.members_count) { $v = 'mozna', "CZ/SK přezdívku má $nicky členů" }
            }
            if ($v -and (Add-Klan $klany $p.Name $k.tag $k.name $k.members_count $v[0] $v[1])) { $pridano++ }
        }
    }
    Write-Host "Z popisků a přezdívek nově: $pridano"
}

# v jakych neznamych klanech uz byli dnesni hraci CZ/SK klanu; zpracovava se postupne
function Add-ZHistorie($klany, $dataDir, $limit) {
    $stav = Read-Json (Join-Path $dataDir 'clenove.json')
    $projiteSoubor = Join-Path $dataDir 'historie-projito.txt'
    $poctySoubor = Join-Path $dataDir 'historie-pocty.json'
    $projite = New-Object Collections.Generic.HashSet[string]
    if (Test-Path -LiteralPath $projiteSoubor) { foreach ($r in [IO.File]::ReadAllLines($projiteSoubor)) { [void]$projite.Add($r) } }
    $pocty = Read-Hraci $poctySoubor

    $zbyva = @(foreach ($p in $stav.PSObject.Properties) {
        $zaznam = $klany["$($p.Value.clan_id)"]
        if ($zaznam -and $zaznam.czsk -eq 'ano') {
            foreach ($c in $p.Value.clenove) { if (-not $projite.Contains("$($c.account_id)")) { "$($c.account_id)" } }
        }
    })
    $davka = @($zbyva | Select-Object -First $limit)
    Write-Host "Historie hráčů: zbývá $($zbyva.Count), teď $($davka.Count)"

    $chyby = 0
    foreach ($id in $davka) {
        try { $h = (Get-Api 'wot/clans/memberhistory' @{ account_id = $id })."$id" }
        catch {
            # jeden vadny ucet nevadi, ale rada chyb znamena vypadek
            if (++$chyby -ge 20) { Write-Warning "Historie přerušena: $($_.Exception.Message)"; break }
            continue
        }
        $chyby = 0
        foreach ($k in @($h | ForEach-Object { "$($_.clan_id)" } | Sort-Object -Unique)) {
            if ($k -and -not $klany.Contains($k)) { $pocty[$k] = 1 + $pocty[$k] }
        }
        [void]$projite.Add($id)
    }
    Save-Text $projiteSoubor (@($projite) -join "`n")
    Save-Text $poctySoubor (ConvertTo-Json -Compress -InputObject $pocty)

    $kandidati = @($pocty.Keys | Where-Object { $pocty[$_] -ge 10 -and -not $klany.Contains($_) })
    $pridano = 0
    for ($i = 0; $i -lt $kandidati.Count; $i += 100) {
        $cast = $kandidati[$i..([Math]::Min($i + 99, $kandidati.Count - 1))] -join ','
        $data = Get-Api 'wot/clans/info' @{ clan_id = $cast; fields = 'tag,name,members_count' }
        foreach ($p in $data.PSObject.Properties) {
            $k = $p.Value
            if ($k -and $k.members_count -gt 0 -and (Add-Klan $klany $p.Name $k.tag $k.name $k.members_count 'mozna' "prošlo jím $($pocty[$p.Name]) hráčů z CZ/SK klanů")) { $pridano++ }
        }
    }
    Write-Host "Z historie nově navrženo: $pridano"
}

if ($MyInvocation.InvocationName -ne '.') {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $ProgressPreference = 'SilentlyContinue'
    $ErrorActionPreference = 'Stop'
    $script:Klic = (Read-Nastaveni (Join-Path $Slozka 'nastaveni.txt')).klic
    $dataDir = Join-Path $Slozka 'data'
    $klany = Read-Klany $dataDir
    Add-ZeVsechKlanu $klany
    Save-Klany $klany $dataDir
    Add-ZHistorie $klany $dataDir $limit
    Save-Klany $klany $dataDir
}

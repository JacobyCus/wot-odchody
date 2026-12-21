# WN8 za celou dobu, 7 a 30 dni ze stranky hrace na wot-life.com (verejna stranka, jeden pomaly dotaz na hrace).
# Vysledky jsou v data\wotlife-recent.json, ktery se obnovuje po malych davkach.

function ConvertTo-WlCislo($s) { return [double](("$s" -replace '\.', '') -replace ',', '.') }

function Get-WotLife($jmeno) {
    $url = 'https://wot-life.com/eu/player/' + [uri]::EscapeDataString($jmeno)
    $r = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 40 -UserAgent 'Mozilla/5.0 (compatible; wot-odchody)'
    $t = $r.Content -replace '(?s)<script.*?</script>|<style.*?</style>', ' '
    $t = [Net.WebUtility]::HtmlDecode(($t -replace '<[^>]+>', ' '))
    $t = $t -replace '\s+', ' '
    $celkem = [regex]::Match($t, 'WN8 ([\d.,]+) ([\d.,]+) ([\d.,]+) ([\d.,]+) Total Battles')
    $bitvy = [regex]::Match($t, 'Past 24 hours Past 7 days Past 30 days Battles (\d+) (\d+) (\d+) (\d+)')
    if (-not $celkem.Success -or -not $bitvy.Success) { return $null }
    $o = @{ wn8 = [Math]::Round((ConvertTo-WlCislo $celkem.Groups[1].Value), 1) }
    if ([int]$bitvy.Groups[3].Value -gt 0) { $o.b7 = [int]$bitvy.Groups[3].Value; $o.w7 = [int][Math]::Round((ConvertTo-WlCislo $celkem.Groups[3].Value)) }
    if ([int]$bitvy.Groups[4].Value -gt 0) { $o.b30 = [int]$bitvy.Groups[4].Value; $o.w30 = [int][Math]::Round((ConvertTo-WlCislo $celkem.Groups[4].Value)) }
    return $o
}

# doplni nejvyse $max hracu, kteri v mezipameti chybi nebo jsou starsi nez 7 dni (nejdriv nove odchody, pak volni hraci)
function Update-WotLife($odchody, $hraci, $dataDir, $max) {
    $soubor = Join-Path $dataDir 'wotlife-recent.json'
    $cache = Read-Hraci $soubor
    $kandidati = New-Object Collections.Generic.List[object]
    foreach ($o in @($odchody | Where-Object { $_ } | Sort-Object { $_.datum } -Descending)) { $kandidati.Add(@("$($o.account_id)", $o.jmeno)) }
    foreach ($id in @($hraci.Keys | Where-Object { -not $hraci[$_].clan_id })) { $kandidati.Add(@("$id", $hraci[$id].jmeno)) }
    $dnes = Get-Date; $hotovo = 0; $chyb = 0; $videno = @{}
    foreach ($k in $kandidati) {
        if ($hotovo -ge $max) { break }
        if ($videno[$k[0]] -or -not $k[1]) { continue }
        $videno[$k[0]] = $true
        $c = $cache[$k[0]]
        if ($c -and $c.den -and (($dnes - [datetime]$c.den).TotalDays -lt 7)) { continue }
        # po neuspechu se stejny hrac zkousi nejdriv za den
        if ($c -and $c.chyba -and $c.den -eq (Get-Date -Format 'yyyy-MM-dd')) { continue }
        try {
            $w = Get-WotLife $k[1]
            if ($w) { $w.den = (Get-Date -Format 'yyyy-MM-dd'); $cache[$k[0]] = [pscustomobject]$w }
            else { $cache[$k[0]] = [pscustomobject]@{ den = (Get-Date -Format 'yyyy-MM-dd'); chyba = $true } }
        } catch { Write-Warning "wot-life: $($k[1]): $($_.Exception.Message)"; $chyb++; if ($chyb -ge 5) { break } }
        $hotovo++
        Start-Sleep -Milliseconds 1500
    }
    if ($hotovo) { Save-Text $soubor (ConvertTo-Json -Depth 3 -Compress -InputObject $cache) }
    Write-Host "wot-life: doplněno hráčů $hotovo"
}

# priradi k hracum recent hodnoty z wot-life (dlouhodobe WN8 zustava nase vlastni)
function Add-WotLifeData($hraci, $dataDir) {
    $cache = Read-Hraci (Join-Path $dataDir 'wotlife-recent.json')
    foreach ($h in @($hraci | Where-Object { $_ })) {
        $c = $cache["$($h.account_id)"]
        if (-not $c -or $c.chyba -or $null -eq $c.wn8) { continue }
        foreach ($p in 'w7', 'b7', 'w30', 'b30') { if ($null -ne $c.$p) { $h | Add-Member -NotePropertyName $p -NotePropertyValue $c.$p -Force } }
    }
}

# Projde klany na EU serveru a podle popisku vybere ceske a slovenske.
param([int]$MinClenu = 5)
$minimum = $MinClenu
. "$PSScriptRoot\odchody.ps1"

function Test-CzSk($tag, $nazev, $text) {
    $vse = "$nazev $text"
    if ($vse -match '[řěůľĺŕ]') { return 'ano', 'české/slovenské písmeno v popisku' }
    if ($vse -match '\b(cz\s*[/&+\-_|,]?\s*sk|sk\s*[/&+\-_|,]?\s*cz)\b') { return 'ano', "zmínka CZ/SK: $($Matches[0])" }
    if ($vse -match '(česk|\bcesk[ayeéý]|\bčeši|\bcesi a |slovensk[áéý]|slováci|\bslovaci\b|\bczech|\bslovak)') { return 'ano', "slovo: $($Matches[0])" }
    if ($vse -match '\b(hled[aá]me|hlad[aá]me|nab[ií]r[aá]me|jsme|v[ií]t[aá]me|p[řr]idej|pridaj sa)\b') { return 'ano', "slovo: $($Matches[0])" }
    if ("$tag $nazev" -match '(czsk|\bcz\b|^cz[_\-]|[_\-]cz[_\-]*(\s|$))') { return 'mozna', 'CZ ve zkratce nebo názvu' }
    if ($vse -match '(\bpohodov|\bhr[aá][čc]i\b|\bahoj\b|\bzdar\b|slovensko|\bcz\b|[ťďň])') { return 'mozna', "slovo nebo písmeno: $($Matches[0])" }
    return $null
}

function Find-CzSkKlany($minimum) {
    $nastaveni = Read-Nastaveni (Join-Path $Slozka 'nastaveni.txt')
    if ($nastaveni.klic -notmatch '^[0-9a-fA-F]{16,}$') { throw 'V souboru nastaveni.txt chybí API klíč (řádek klic=).' }
    $script:Klic = $nastaveni.klic

    $ids = New-Object Collections.Generic.List[string]
    for ($strana = 1; ; $strana++) {
        $klany = @(Get-Api 'wot/clans/list' @{ page_no = $strana; limit = 100; fields = 'clan_id,members_count' } | ForEach-Object { $_ })
        foreach ($k in $klany) { if ($k.members_count -ge $minimum) { $ids.Add("$($k.clan_id)") } }
        if ($strana % 25 -eq 0) { Write-Host "Seznam klanů: strana $strana, vybráno $($ids.Count)" }
        if ($klany.Count -lt 100) { break }
    }

    $nalezene = @()
    for ($i = 0; $i -lt $ids.Count; $i += 100) {
        $davka = $ids.GetRange($i, [Math]::Min(100, $ids.Count - $i)) -join ','
        $data = Get-Api 'wot/clans/info' @{ clan_id = $davka; fields = 'clan_id,tag,name,motto,description,members_count' }
        foreach ($p in $data.PSObject.Properties) {
            $k = $p.Value
            if (-not $k) { continue }
            $v = Test-CzSk $k.tag $k.name "$($k.motto) $($k.description)"
            if ($v) {
                $nalezene += [pscustomobject]@{ czsk = $v[0]; tag = $k.tag; nazev = $k.name; clenu = $k.members_count; duvod = $v[1]; clan_id = $k.clan_id; pridano = '' }
            }
        }
        if (($i / 100) % 25 -eq 0) { Write-Host "Popisky: $i z $($ids.Count), nalezeno $($nalezene.Count)" }
    }

    $dataDir = Join-Path $Slozka 'data'
    New-Item -ItemType Directory -Force $dataDir | Out-Null
    $soubor = Join-Path $dataDir 'klany-czsk.csv'
    # klany uz jednou potvrzene jako CZ/SK zustanou potvrzene
    if (Test-Path -LiteralPath $soubor) {
        $drive = @{}
        Import-Csv -LiteralPath $soubor -Delimiter ';' -Encoding UTF8 | ForEach-Object { $drive[$_.clan_id] = $_ }
        foreach ($n in $nalezene) {
            $d = $drive["$($n.clan_id)"]
            if ($d.czsk -eq 'ano') { $n.czsk = 'ano' }
            $n.pridano = if ($d -and $d.czsk -eq $n.czsk) { "$($d.pridano)" } else { Get-Den }
        }
    }
    $nalezene | Sort-Object czsk, tag | Export-Csv -LiteralPath $soubor -Delimiter ';' -Encoding UTF8 -NoTypeInformation
    $jiste = @($nalezene | Where-Object { $_.czsk -eq 'ano' }).Count
    Write-Host "Hotovo. CZ/SK klanů: $jiste, k ruční kontrole: $($nalezene.Count - $jiste)"
    return $soubor
}

if ($MyInvocation.InvocationName -ne '.') {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $ProgressPreference = 'SilentlyContinue'
    try { $vysledek = Find-CzSkKlany $minimum; Invoke-Item -LiteralPath $vysledek }
    catch { Write-Host "CHYBA: $($_.Exception.Message)" -ForegroundColor Red }
    Read-Host 'Stiskni Enter' | Out-Null
}

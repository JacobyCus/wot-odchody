# WN8 za 30 a 60 dni ze stranek hracu na tomato.gg. Nacita se jen obycejna stranka hrace (robots.txt ji povoluje),
# zadne API. Kdyz stranka data neobsahuje, nechame hrace bez nich. Pri odmitnuti se cteni zastavi a zustane stat,
# dokud nekdo nesmaze soubor tomato-stop.txt ve vetvi data. Ochrany se neobchazeji a klient se za nic nevydava.
$TomatoNaBeh = 20       # nejvys stranek za jeden beh
$TomatoPauza = 8, 16    # nahodna pauza mezi strankami v sekundach
$TomatoObnova = 7       # po kolika dnech znovu nacist volneho hrace

# cisla z dat vlozenych primo ve strance; $null = stranka je neobsahuje
function Get-TomatoHodnoty($html) {
    $i = $html.IndexOf('recents:$R')
    if ($i -lt 0) { return $null }
    $cast = $html.Substring($i)
    $v = @{}
    foreach ($dni in 30, 60) {
        if ($cast -match "[{,]${dni}:\`$R\[\d+\]=\{overall:\`$R\[\d+\]=\{battles:(\d+),[^{}]*?[{,]wn8:([0-9.]+)" -and [int]$matches[1] -gt 0) {
            $v["bitvy$dni"] = [int]$matches[1]
            $v["wn$dni"] = [int][Math]::Round([double]::Parse($matches[2], [Globalization.CultureInfo]::InvariantCulture))
        }
    }
    return $v
}

function Get-TomatoStranka($jmeno, $id) {
    Start-Sleep -Seconds (Get-Random -Minimum $TomatoPauza[0] -Maximum ($TomatoPauza[1] + 1))
    return (Invoke-WebRequest -Uri "https://tomato.gg/stats/$([uri]::EscapeDataString($jmeno))-$id/EU" -UserAgent 'wot-odchody' -UseBasicParsing -TimeoutSec 30).Content
}

# hodnoty z tomato maji prednost, dokud vlastni sber nema cele obdobi
function Set-Tomato($zaznam, $t) {
    foreach ($dni in 30, 60) {
        if ($null -eq $t."wn$dni" -or ($zaznam."dni$dni" -ge $dni -and -not $zaznam."tomato$dni")) { continue }
        foreach ($p in @(@("wn$dni", $t."wn$dni"), @("bitvy$dni", $t."bitvy$dni"), @("dni$dni", $dni), @("tomato$dni", $t.den))) {
            $zaznam | Add-Member -NotePropertyName $p[0] -NotePropertyValue $p[1] -Force
        }
    }
}

# nacte nejdriv nove odeslé hrace, potom pomalu volne; vraci ulozene hodnoty (id -> zaznam)
function Update-Tomato($odchody, $dataDir) {
    $soubor = Join-Path $dataDir 'tomato.json'
    $stop = Join-Path $dataDir 'tomato-stop.txt'
    $tomato = Read-Hraci $soubor
    if (Test-Path -LiteralPath $stop) {
        Write-Host "::warning::Čtení z tomato.gg je zastavené: $(Get-Content -LiteralPath $stop -Raw)"
        return $tomato
    }
    $vcera = Get-Den -posunDni -1
    $fronta = New-Object Collections.Generic.List[object]
    $zarazeni = @{}
    foreach ($o in @($odchody | Where-Object { $_ -and $_.datum -ge $vcera -and -not $_.tomato -and -not $_.zdroj })) {
        $id = "$($o.account_id)"
        if (-not $zarazeni[$id]) { $zarazeni[$id] = $true; $fronta.Add(@{ id = $id; jmeno = $o.jmeno; odchod = $o }) }
    }
    $stare = Get-Den -posunDni (-$TomatoObnova)
    # potom clenove klanu se zalozkou a nakonec volni hraci, vzdy od nejdele nenactenych
    $dalsi = @(foreach ($klan in $KlanyZalozky) { (Read-Hraci (Join-Path $dataDir "$($klan.tag.ToLower()).json")).Values })
    $dalsi = @($dalsi | Sort-Object { $tomato["$($_.account_id)"].den }) + @((Read-Hraci (Join-Path $dataDir 'volni.json')).Values | Where-Object { $_.bitvy -ge 500 } | Sort-Object { $tomato["$($_.account_id)"].den })
    foreach ($h in $dalsi) {
        $id = "$($h.account_id)"
        if (-not $zarazeni[$id] -and (-not $tomato[$id] -or $tomato[$id].den -le $stare)) { $fronta.Add(@{ id = $id; jmeno = $h.jmeno }) }
    }

    $nacteno = 0; $sData = 0; $divne = 0
    foreach ($f in $fronta) {
        if ($nacteno -ge $TomatoNaBeh) { break }
        $html = $null
        try { $html = Get-TomatoStranka $f.jmeno $f.id }
        catch {
            $kod = [int]$_.Exception.Response.StatusCode
            if ($kod -in 401, 403, 429, 503) {
                Save-Text $stop "$($script:Den): tomato.gg odmítl požadavek (HTTP $kod)."
                Write-Host "::warning::tomato.gg odmítl požadavek (HTTP $kod), čtení je zastavené."
                break
            }
            if ($kod -ne 404) { Write-Warning "tomato.gg neodpovídá: $($_.Exception.Message)"; break }
        }
        $nacteno++
        # stranka bez obvyklych dat (napr. kontrola proti botum) = odmitnuti
        if ($html -and $html.IndexOf('dehydratedData') -lt 0) {
            if (++$divne -ge 3) {
                Save-Text $stop "$($script:Den): tomato.gg vrací jiné stránky než obvykle."
                Write-Host '::warning::tomato.gg vrací jiné stránky než obvykle, čtení je zastavené.'
                break
            }
            continue
        }
        $divne = 0
        $v = if ($html) { Get-TomatoHodnoty $html }
        $t = [pscustomobject]@{ den = $script:Den; wn30 = $v.wn30; bitvy30 = $v.bitvy30; wn60 = $v.wn60; bitvy60 = $v.bitvy60 }
        $tomato[$f.id] = $t
        if ($null -ne $t.wn30 -or $null -ne $t.wn60) { $sData++ }
        if ($f.odchod) {
            Set-Tomato $f.odchod $t
            $f.odchod | Add-Member -NotePropertyName tomato -NotePropertyValue $script:Den -Force
        }
    }
    Save-Text $soubor (ConvertTo-Json -Depth 3 -Compress -InputObject $tomato)
    Write-Host "tomato.gg: načteno stránek $nacteno, s daty $sData, ve frontě bylo $($fronta.Count)"
    return $tomato
}

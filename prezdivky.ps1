# Aktivni hraci bez klanu s CZ/SK zacatkem prezdivky.

function Find-Prezdivky($zacatek, $nalezeni) {
    $data = @(Get-Api 'wot/account/list' @{ search = $zacatek; limit = 100 } | ForEach-Object { $_ })
    foreach ($u in $data) { $nalezeni["$($u.account_id)"] = $u.nickname }
    # skoro plna stranka znamena, ze jich je vic (server par uctu vynechava): rozdelit podle dalsiho znaku
    if ($data.Count -ge 90 -and $zacatek.Length -lt 10) {
        foreach ($z in 'abcdefghijklmnopqrstuvwxyz0123456789_'.ToCharArray()) { Find-Prezdivky "$zacatek$z" $nalezeni }
    }
}

# jednou tydne; prida je mezi sledovane hrace, tabulku volnych hracu z nich udela Update-Volni
function Add-VolniZPrezdivek($hraci, $dataDir) {
    $znacka = Join-Path $dataDir 'hledani-prezdivek.txt'
    if (Test-Path -LiteralPath $znacka) {
        if ([IO.File]::ReadAllText($znacka).Trim() -gt (Get-Date).AddDays(-7).ToString('yyyy-MM-dd')) { return }
    }
    $nalezeni = @{}
    foreach ($z in 'cz_', 'cze_', 'svk_', 'czech', 'slovak') { Find-Prezdivky $z $nalezeni }

    $mez = [DateTimeOffset]::UtcNow.AddDays(-30).ToUnixTimeSeconds()
    $ids = @($nalezeni.Keys | Where-Object { -not $hraci[$_] })
    $pridano = 0
    for ($i = 0; $i -lt $ids.Count; $i += 100) {
        $davka = $ids[$i..([Math]::Min($i + 99, $ids.Count - 1))] -join ','
        $data = Get-Api 'wot/account/info' @{ account_id = $davka; fields = 'nickname,clan_id,last_battle_time' }
        foreach ($p in $data.PSObject.Properties) {
            $u = $p.Value
            if ($u -and -not $u.clan_id -and $u.last_battle_time -ge $mez) {
                $hraci[$p.Name] = [pscustomobject]@{ jmeno = $u.nickname; clan_id = $null; klan = $null }
                $pridano++
            }
        }
    }
    [IO.File]::WriteAllText($znacka, (Get-Date -Format 'yyyy-MM-dd'))
    Write-Host "Podle přezdívky: $($nalezeni.Count) účtů, aktivních bez klanu přidáno $pridano"
}

# Kontrola: WN8 hrstky hracu z odchodu se starou a s aktualni tabulkou XVM (nic neuklada)
. "$PSScriptRoot\odchody.ps1"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$ErrorActionPreference = 'Stop'
$script:Klic = (Read-Nastaveni (Join-Path $Slozka 'nastaveni.txt')).klic
function Get-Tabulka($url) { $m = @{}; foreach ($t in (Invoke-RestMethod -Uri $url -TimeoutSec 30).data) { $m[[int]$t.IDNum] = $t }; return $m }
$stara = Get-Tabulka 'https://static.modxvm.com/wn8-data-exp/json/wn8exp.json'
$nova = Get-Tabulka 'https://static.modxvm.com/wn8-data-exp/json/wg/wn8exp.json'
Write-Host "Tanků: stará $($stara.Count), nová $($nova.Count)"
$vsechny = Read-Json (Join-Path $Slozka 'data\odchody.json')
$vzorek = @($vsechny | ForEach-Object { $_ } | Where-Object { $_ -and $_.account_id } | Sort-Object { if ($_.jmeno -eq 'JouWie') { 0 } else { 1 } } | Select-Object -First 15)
foreach ($o in $vzorek) {
    try {
        $tanky = (Get-Api 'wot/tanks/stats' @{ account_id = "$($o.account_id)"; fields = 'tank_id,all.battles,all.damage_dealt,all.spotted,all.frags,all.dropped_capture_points,all.wins' })."$($o.account_id)"
        Write-Host ("KONTROLA {0}: stará {1} -> nová {2}" -f $o.jmeno, (Get-Wn8 $tanky $stara), (Get-Wn8 $tanky $nova))
    } catch { Write-Warning "Kontrola $($o.jmeno): $($_.Exception.Message)" }
    Start-Sleep -Milliseconds 300
}

# Rozbor WN8 podle FAQ autoru: bitvy po tancich (account/tanks) + souhrny uctu (account/info)
. "$PSScriptRoot\odchody.ps1"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$ErrorActionPreference = 'Stop'
$script:Klic = (Read-Nastaveni (Join-Path $Slozka 'nastaveni.txt')).klic
$exp = Get-ExpHodnoty
foreach ($id in '500765132') {
  $tanky = (Get-Api 'wot/account/tanks' @{ account_id = $id; fields = 'tank_id,statistics' }).$id
  $u = (Get-Api 'wot/account/info' @{ account_id = $id; fields = 'statistics.all' }).$id.statistics.all
  $b=0;$bb=0;$ed=0;$ef=0;$es=0;$edf=0;$ew=0
  foreach ($t in @($tanky)) { $n = $t.statistics.battles; $b += $n; $e = $exp[[int]$t.tank_id]; if (-not $e) { continue }
    $bb += $n; $ed += $e.expDamage*$n; $ef += $e.expFrag*$n; $es += $e.expSpot*$n; $edf += $e.expDef*$n; $ew += $e.expWinRate/100*$n }
  Write-Host "Ucet bitev $($u.battles); soucet bitev tanku $b; s tabulkou $bb"
  $rD = $u.damage_dealt/$ed; $rF=$u.frags/$ef; $rS=$u.spotted/$es; $rO=$u.dropped_capture_points/$edf; $rW=$u.wins/$ew
  Write-Host ("Pomery: dmg {0:N3} frag {1:N3} spot {2:N3} def {3:N3} win {4:N3}" -f $rD,$rF,$rS,$rO,$rW)
  $cD=[Math]::Max(0,($rD-0.22)/0.78); $cW=[Math]::Max(0,($rW-0.71)/0.29)
  $cF=[Math]::Max(0,[Math]::Min($cD+0.2,($rF-0.12)/0.88)); $cS=[Math]::Max(0,[Math]::Min($cD+0.1,($rS-0.38)/0.62)); $cO=[Math]::Max(0,[Math]::Min($cD+0.1,($rO-0.10)/0.90))
  Write-Host ("WN8 podle FAQ: {0:N0}" -f (980*$cD + 210*$cD*$cF + 155*$cF*$cS + 75*$cO*$cF + 145*[Math]::Min(1.8,$cW)))
}

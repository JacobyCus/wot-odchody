# Rozbor vypoctu WN8 jednoho hrace (jen soucty a pomery, nic neuklada)
. "$PSScriptRoot\odchody.ps1"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$ErrorActionPreference = 'Stop'
$script:Klic = (Read-Nastaveni (Join-Path $Slozka 'nastaveni.txt')).klic
$exp = Get-ExpHodnoty
$id = '500765132'
$tanky = (Get-Api 'wot/tanks/stats' @{ account_id = $id; fields = 'tank_id,random.battles,random.damage_dealt,random.spotted,random.frags,random.dropped_capture_points,random.wins' }).$id
$ucet = (Get-Api 'wot/account/info' @{ account_id = $id; fields = 'statistics.all' }).$id.statistics.all
Write-Host "Ucet: bitvy $($ucet.battles) dmg $($ucet.damage_dealt) frags $($ucet.frags) spot $($ucet.spotted) def $($ucet.dropped_capture_points) wins $($ucet.wins)"
$b=0;$bb=0;$d=0;$f=0;$s=0;$df=0;$w=0;$ed=0;$ef=0;$es=0;$edf=0;$ew=0;$chybi=0
foreach ($t in @($tanky)) { $a = $t.random; $b += $a.battles; $e = $exp[[int]$t.tank_id]
  if (-not $e) { $chybi += $a.battles; continue }
  $bb += $a.battles; $d += $a.damage_dealt; $f += $a.frags; $s += $a.spotted; $df += $a.dropped_capture_points; $w += $a.wins
  $ed += $e.expDamage*$a.battles; $ef += $e.expFrag*$a.battles; $es += $e.expSpot*$a.battles; $edf += $e.expDef*$a.battles; $ew += $e.expWinRate/100*$a.battles }
Write-Host "Tanky: $(@($tanky).Count), bitvy celkem $b, s tabulkou $bb, bez tabulky $chybi"
Write-Host ("Skutecne prumery: dmg {0:N1} frag {1:N3} spot {2:N3} def {3:N3} win {4:P2}" -f ($d/$bb),($f/$bb),($s/$bb),($df/$bb),($w/$bb))
Write-Host ("Ocekavane prumery: dmg {0:N1} frag {1:N3} spot {2:N3} def {3:N3} win {4:P2}" -f ($ed/$bb),($ef/$bb),($es/$bb),($edf/$bb),($ew/$bb))
Write-Host ("Pomery: dmg {0:N3} frag {1:N3} spot {2:N3} def {3:N3} win {4:N3}" -f ($d/$ed),($f/$ef),($s/$es),($df/$edf),($w/$ew))
foreach ($t in @($tanky)) { $t | Add-Member -NotePropertyName all -NotePropertyValue $t.random -Force }
Write-Host "WN8 nase: $(Get-Wn8 $tanky $exp)"
$ukazka = @($tanky | Sort-Object { -$_.all.battles } | Select-Object -First 5)
foreach ($t in $ukazka) { $e=$exp[[int]$t.tank_id]; Write-Host ("Tank {0}: bitev {1}, dmg/b {2:N0} (exp {3}), frag/b {4:N2} (exp {5})" -f $t.tank_id,$t.all.battles,($t.all.damage_dealt/$t.all.battles),$e.expDamage,($t.all.frags/$t.all.battles),$e.expFrag) }

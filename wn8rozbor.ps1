# Porovnani metod vypoctu WN8 na vzorku hracu (nic neuklada)
. "$PSScriptRoot\odchody.ps1"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$ErrorActionPreference = 'Stop'
$script:Klic = (Read-Nastaveni (Join-Path $Slozka 'nastaveni.txt')).klic
$exp = Get-ExpHodnoty
function Get-Vzorec($rD,$rF,$rS,$rO,$rW) {
  $cD=[Math]::Max(0.0,($rD-0.22)/0.78); $cW=[Math]::Max(0.0,($rW-0.71)/0.29)
  $cF=[Math]::Max(0.0,[Math]::Min($cD+0.2,($rF-0.12)/0.88)); $cS=[Math]::Max(0.0,[Math]::Min($cD+0.1,($rS-0.38)/0.62)); $cO=[Math]::Max(0.0,[Math]::Min($cD+0.1,($rO-0.10)/0.90))
  return [int](980*$cD + 210*$cD*$cF + 155*$cF*$cS + 75*$cO*$cF + 145*[Math]::Min(1.8,$cW)) }
foreach ($id in '500765132','688009383','538682537') {
  $ts = (Get-Api 'wot/tanks/stats' @{ account_id = $id; fields = 'tank_id,all.battles,all.damage_dealt,all.spotted,all.frags,all.dropped_capture_points,all.wins' }).$id
  $at = (Get-Api 'wot/account/tanks' @{ account_id = $id; fields = 'tank_id,statistics' }).$id
  $u = (Get-Api 'wot/account/info' @{ account_id = $id; fields = 'nickname,statistics.all' }).$id
  $s = $u.statistics.all
  $poTanku = @{}; foreach ($t in @($at)) { $poTanku[[int]$t.tank_id] = $t.statistics.battles }
  # metoda C: po tancich z tanks/stats, ale skutecne hodnoty kazdeho tanku zmensene na podil bitev z account/tanks
  $d=0;$f=0;$sp=0;$df=0;$w=0;$ed=0;$ef=0;$es=0;$edf=0;$ew=0;$extra=0
  foreach ($t in @($ts)) { $e = $exp[[int]$t.tank_id]; $a=$t.all; if (-not $e -or -not $a.battles) { continue }
    $n = $poTanku[[int]$t.tank_id]; if (-not $n) { $extra += $a.battles; continue }
    $k = [Math]::Min(1.0, $n / $a.battles)
    $d+=$a.damage_dealt*$k; $f+=$a.frags*$k; $sp+=$a.spotted*$k; $df+=$a.dropped_capture_points*$k; $w+=$a.wins*$k
    $ed+=$e.expDamage*$n; $ef+=$e.expFrag*$n; $es+=$e.expSpot*$n; $edf+=$e.expDef*$n; $ew+=$e.expWinRate/100*$n }
  $C = Get-Vzorec ($d/$ed) ($f/$ef) ($sp/$es) ($df/$edf) ($w/$ew)
  # metoda B (FAQ): soucty uctu / ocekavane z bitev po tancich
  $ed=0;$ef=0;$es=0;$edf=0;$ew=0;$bez=0
  foreach ($t in @($at)) { $n=$t.statistics.battles; $e=$exp[[int]$t.tank_id]; if (-not $e) { $bez+=$n; continue }
    $ed+=$e.expDamage*$n; $ef+=$e.expFrag*$n; $es+=$e.expSpot*$n; $edf+=$e.expDef*$n; $ew+=$e.expWinRate/100*$n }
  $q = ($s.battles - $bez) / $s.battles
  $B = Get-Vzorec ($s.damage_dealt*$q/$ed) ($s.frags*$q/$ef) ($s.spotted*$q/$es) ($s.dropped_capture_points*$q/$edf) ($s.wins*$q/$ew)
  $sumTs = (@($ts) | ForEach-Object { $_.all.battles } | Measure-Object -Sum).Sum
  Write-Host ("POROVNANI {0}: ucet {1} bitev, tanks/stats {2}; A (dosavadni) {3}; B (FAQ) {4}; C (tanky zmensene) {5}" -f $u.nickname, $s.battles, $sumTs, (Get-Wn8 $ts $exp), $B, $C)
}

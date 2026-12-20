# Denni doplneni CZ/SK klanu podle popisku a prezdivek vsech klanu. Historii resi historie.ps1.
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

if ($MyInvocation.InvocationName -ne '.') {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $ProgressPreference = 'SilentlyContinue'
    $ErrorActionPreference = 'Stop'
    $script:Klic = (Read-Nastaveni (Join-Path $Slozka 'nastaveni.txt')).klic
    $dataDir = Join-Path $Slozka 'data'
    $klany = Read-Klany $dataDir
    Add-ZeVsechKlanu $klany
    Save-Klany $klany $dataDir
}

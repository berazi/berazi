<#
.SYNOPSIS
    Contrôle de santé de DocFlow Compta.

.DESCRIPTION
    Produit le rapport de supervision décrit dans docs/08 : volumétrie,
    cohérence SharePoint/index, anomalies de classement, erreurs en attente,
    délai d'indexation, échéances de rétention.

    À exécuter mensuellement, et après chaque campagne d'import (-CampagneId).

.EXAMPLE
    ./Get-EtatSolution.ps1 -SiteUrl "https://x.sharepoint.com/sites/CabinetCompta"

.EXAMPLE
    ./Get-EtatSolution.ps1 -SiteUrl "..." -SearchUrl "..." -AdminKey $k -Complet
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string] $SiteUrl,
    [string] $Bibliotheque = 'DocumentsComptables',
    [string] $SearchUrl,
    [string] $AdminKey,
    [string] $NomIndex = 'documents-compta',
    [string] $CampagneId,
    [switch] $Complet,
    [string] $ExportPath
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Titre { param([string]$m) Write-Host "`n$m" -ForegroundColor Cyan; Write-Host ('─' * 64) -ForegroundColor DarkGray }
function Ligne { param([string]$l, $v, [string]$Couleur = 'Gray')
    Write-Host ("  {0,-38} {1}" -f $l, $v) -ForegroundColor $Couleur }

Connect-PnPOnline -Url $SiteUrl -Interactive

$alertes = New-Object System.Collections.Generic.List[string]

# ═══════════════════════════════════════════════════ Volumétrie

Titre "VOLUMÉTRIE"

$liste = Get-PnPList -Identity $Bibliotheque
$nbDocs = $liste.ItemCount
Ligne "Documents dans la bibliothèque" $nbDocs

$tous = @(Get-PnPListItem -List $Bibliotheque -PageSize 2000 -Fields `
    'FileLeafRef','DocAnnee','DocClientTexte','DocTypeDocument','DocStatutTraitement',
    'DocIndexEtat','DocIndexDate','MailDateReception','DocDateCapture','DocTailleOctets',
    'DocOcrApplique','DocTexteExtrait','MailInternetMessageId','DocDatePurge','FactConfiance')

$octets = ($tous | ForEach-Object { [int64]($_['DocTailleOctets']) } | Measure-Object -Sum).Sum
Ligne "Volume total" ("{0:N2} Go" -f ($octets / 1GB))
Ligne "Taille moyenne" ("{0:N0} Ko" -f (($octets / [math]::Max($nbDocs,1)) / 1KB))

$parAnnee = $tous | Group-Object { $_['DocAnnee'] } | Sort-Object Name -Descending
Write-Host "`n  Répartition par année" -ForegroundColor DarkGray
foreach ($g in $parAnnee | Select-Object -First 8) { Ligne "    $($g.Name)" $g.Count }

$parType = $tous | Group-Object { $_['DocTypeDocument'] } | Sort-Object Count -Descending
Write-Host "`n  Répartition par type" -ForegroundColor DarkGray
foreach ($g in $parType | Select-Object -First 12) { Ligne "    $($g.Name)" $g.Count }

# ═══════════════════════════════════════════════════ Qualité du classement

Titre "QUALITÉ DU CLASSEMENT"

$nonClasses = @($tous | Where-Object { "$($_['DocClientTexte'])" -like '_NON CLASSE*' })
$tauxNC = if ($nbDocs) { [math]::Round(100 * $nonClasses.Count / $nbDocs, 1) } else { 0 }
Ligne "Documents non rattachés à un client" "$($nonClasses.Count) ($tauxNC %)" $(
    if ($tauxNC -gt 15) { 'Red' } elseif ($tauxNC -gt 5) { 'Yellow' } else { 'Green' })
if ($tauxNC -gt 15) { $alertes.Add("Taux de non-classés à $tauxNC % — alimenter la liste Clients") }

$sansType = @($tous | Where-Object { "$($_['DocTypeDocument'])" -in @('', 'Non déterminé') })
Ligne "Documents sans type déterminé" $sansType.Count $(if ($sansType.Count -gt $nbDocs * 0.2) { 'Yellow' } else { 'Green' })

$sansMessageId = @($tous | Where-Object { -not $_['MailInternetMessageId'] })
Ligne "Documents sans ID de message" $sansMessageId.Count $(if ($sansMessageId.Count -gt 0) { 'Yellow' } else { 'Green' })

$faibleConfiance = @($tous | Where-Object {
    $_['FactConfiance'] -and [double]$_['FactConfiance'] -gt 0 -and [double]$_['FactConfiance'] -lt 0.8 })
Ligne "Montants extraits à vérifier (<0,80)" $faibleConfiance.Count

# Top expéditeurs non rattachés : la liste de travail la plus rentable,
# chaque ligne ajoutée au référentiel supprime des dizaines de non-classés.
if ($nonClasses.Count -gt 0) {
    Write-Host "`n  Expéditeurs non rattachés les plus fréquents" -ForegroundColor DarkGray
    $nonClasses | Get-PnPProperty -Property FieldValuesAsText -ErrorAction SilentlyContinue | Out-Null
    $tousNC = Get-PnPListItem -List $Bibliotheque -PageSize 2000 -Fields 'MailExpediteurAdresse','DocClientTexte' |
              Where-Object { "$($_['DocClientTexte'])" -like '_NON CLASSE*' }
    $tousNC | Group-Object { $_['MailExpediteurAdresse'] } | Sort-Object Count -Descending |
        Select-Object -First 10 | ForEach-Object { Ligne "    $($_.Name)" $_.Count 'Yellow' }
}

# ═══════════════════════════════════════════════════ Traitement

Titre "TRAITEMENT"

$parStatut = $tous | Group-Object { $_['DocStatutTraitement'] }
foreach ($g in $parStatut) {
    $c = switch ($g.Name) { 'En erreur' { 'Red' } 'Quarantaine' { 'Yellow' } 'Validé' { 'Green' } default { 'Gray' } }
    Ligne "  $($g.Name)" $g.Count $c
}

$enErreur = @($tous | Where-Object { "$($_['DocStatutTraitement'])" -eq 'En erreur' })
if ($enErreur.Count -gt 0) { $alertes.Add("$($enErreur.Count) document(s) en erreur") }

$journal = @(Get-PnPListItem -List 'JournalTraitement' -PageSize 2000 -Query @"
<View><Query><Where><And>
  <Eq><FieldRef Name='JrnNiveau'/><Value Type='Choice'>Erreur</Value></Eq>
  <Eq><FieldRef Name='JrnStatutReprise'/><Value Type='Choice'>À reprendre</Value></Eq>
</And></Where></Query></View>
"@)
Ligne "Erreurs à reprendre (journal)" $journal.Count $(if ($journal.Count -gt 10) { 'Red' } elseif ($journal.Count -gt 0) { 'Yellow' } else { 'Green' })
if ($journal.Count -gt 10) { $alertes.Add("$($journal.Count) erreurs en attente de reprise manuelle") }

# ═══════════════════════════════════════════════════ Indexation

Titre "INDEXATION"

$parEtat = $tous | Group-Object { $_['DocIndexEtat'] }
foreach ($g in $parEtat) {
    $c = switch ($g.Name) { 'Indexé' { 'Green' } 'Erreur' { 'Red' } default { 'Yellow' } }
    Ligne "  $($g.Name)" $g.Count $c
}

$nonIndexes = @($tous | Where-Object { "$($_['DocIndexEtat'])" -ne 'Indexé' })
if ($nonIndexes.Count -gt 10) { $alertes.Add("$($nonIndexes.Count) document(s) non indexés") }

$sansTexte = @($tous | Where-Object { -not $_['DocTexteExtrait'] -and "$($_['DocExtension'])" -eq 'pdf' })
Ligne "PDF sans texte extrait" $sansTexte.Count $(if ($sansTexte.Count -gt 0) { 'Yellow' } else { 'Green' })
if ($sansTexte.Count -gt 0) {
    $alertes.Add("$($sansTexte.Count) PDF sans texte : introuvables par recherche de contenu")
}

$avecOcr = @($tous | Where-Object { [bool]$_['DocOcrApplique'] })
Ligne "Documents océrisés" "$($avecOcr.Count) ($([math]::Round(100 * $avecOcr.Count / [math]::Max($nbDocs,1), 1)) %)"

# Délai réel entre réception et indexation — l'indicateur qui dit si la
# promesse « instantané » est tenue.
$delais = $tous | Where-Object { $_['MailDateReception'] -and $_['DocIndexDate'] } | ForEach-Object {
    ([datetime]$_['DocIndexDate'] - [datetime]$_['MailDateReception']).TotalSeconds
} | Where-Object { $_ -ge 0 -and $_ -lt 86400 }

if ($delais.Count -gt 0) {
    $tries = $delais | Sort-Object
    $p50 = $tries[[int]($tries.Count * 0.50)]
    $p95 = $tries[[int][math]::Min($tries.Count - 1, $tries.Count * 0.95)]
    Ligne "Délai réception → indexation (P50)" ("{0:N0} s" -f $p50)
    Ligne "Délai réception → indexation (P95)" ("{0:N0} s" -f $p95) $(if ($p95 -gt 300) { 'Yellow' } else { 'Green' })
    if ($p95 -gt 300) { $alertes.Add("P95 du délai d'indexation à $([math]::Round($p95)) s (cible < 90 s)") }
}

# Cohérence avec l'index
if ($SearchUrl -and $AdminKey) {
    try {
        $stats = Invoke-RestMethod -Method Get `
                    -Uri "$($SearchUrl.TrimEnd('/'))/indexes/$NomIndex/stats?api-version=2024-07-01" `
                    -Headers @{ 'api-key' = $AdminKey }
        Ligne "Documents dans l'index Azure" $stats.documentCount
        Ligne "Stockage de l'index" ("{0:N1} Mo" -f ($stats.storageSize / 1MB)) $(
            if ($stats.storageSize -gt 1.8GB) { 'Red' } elseif ($stats.storageSize -gt 1.5GB) { 'Yellow' } else { 'Green' })

        $ecart = [math]::Abs($stats.documentCount - $nbDocs)
        $tauxEcart = if ($nbDocs) { [math]::Round(100 * $ecart / $nbDocs, 1) } else { 0 }
        Ligne "Écart SharePoint / index" "$ecart ($tauxEcart %)" $(if ($tauxEcart -gt 2) { 'Red' } else { 'Green' })
        if ($tauxEcart -gt 2) { $alertes.Add("Désynchronisation index/SharePoint : $tauxEcart %") }

        if ($stats.storageSize -gt 1.8GB) { $alertes.Add("Index proche du quota Basic (2 Go) — envisager S1") }
    }
    catch { Ligne "Index Azure" "injoignable : $($_.Exception.Message)" 'Red' }
}

# ═══════════════════════════════════════════════════ Rétention

Titre "RÉTENTION"

$echus = @($tous | Where-Object { $_['DocDatePurge'] -and [datetime]$_['DocDatePurge'] -lt (Get-Date) })
Ligne "Documents arrivés à échéance de purge" $echus.Count $(if ($echus.Count -gt 0) { 'Yellow' } else { 'Green' })
Write-Host "  (Aucune suppression automatique — décision manuelle, cf. docs/06 §6.4)" -ForegroundColor DarkGray

$prochains = @($tous | Where-Object {
    $_['DocDatePurge'] -and [datetime]$_['DocDatePurge'] -ge (Get-Date) -and
    [datetime]$_['DocDatePurge'] -lt (Get-Date).AddMonths(6) })
Ligne "Échéances dans les 6 mois" $prochains.Count

# ═══════════════════════════════════════════════════ Campagne d'import

if ($CampagneId) {
    Titre "CAMPAGNE $CampagneId"
    $camp = @(Get-PnPListItem -List 'ImportsHistoriques' `
        -Query "<View><Query><Where><Eq><FieldRef Name='Title'/><Value Type='Text'>$CampagneId</Value></Eq></Where></Query></View>") |
        Select-Object -First 1
    if ($camp) {
        Ligne "Statut"          $camp['ImpStatut']
        Ligne "Période"         "$([datetime]$camp['ImpDateDebut'] | Get-Date -Format 'yyyy-MM-dd') → $([datetime]$camp['ImpDateFin'] | Get-Date -Format 'yyyy-MM-dd')"
        Ligne "Mails lus"       $camp['ImpNbMailsLus']
        Ligne "Fichiers"        $camp['ImpNbFichiers']
        Ligne "Doublons"        $camp['ImpNbDoublons']
        Ligne "Erreurs"         $camp['ImpNbErreurs'] $(if ([int]$camp['ImpNbErreurs'] -gt 0) { 'Yellow' } else { 'Green' })
        if ($camp['ImpCurseur']) { Ligne "Curseur" $camp['ImpCurseur'] }
    } else { Ligne "Campagne" "introuvable" 'Red' }
}

# ═══════════════════════════════════════════════════ Échantillon

if ($Complet) {
    Titre "ÉCHANTILLON DE 10 DOCUMENTS (contrôle visuel)"
    $tous | Get-Random -Count ([math]::Min(10, $tous.Count)) | ForEach-Object {
        Write-Host ("  {0}`n      {1} · {2} · {3} · index={4}" -f `
            $_['FileLeafRef'], $_['DocClientTexte'], $_['DocTypeDocument'],
            $(if ($_['MailDateReception']) { ([datetime]$_['MailDateReception']).ToString('dd/MM/yyyy') } else { '—' }),
            $_['DocIndexEtat']) -ForegroundColor DarkGray
    }
}

# ═══════════════════════════════════════════════════ Synthèse

Titre "SYNTHÈSE"

if ($alertes.Count -eq 0) {
    Write-Host "  Aucune alerte. Solution en bon état." -ForegroundColor Green
} else {
    Write-Host "  $($alertes.Count) point(s) à traiter :" -ForegroundColor Yellow
    foreach ($a in $alertes) { Write-Host "    • $a" -ForegroundColor Yellow }
}

if ($ExportPath) {
    $tous | ForEach-Object {
        [pscustomobject]@{
            Fichier = $_['FileLeafRef']; Annee = $_['DocAnnee']; Client = $_['DocClientTexte']
            Type = $_['DocTypeDocument']; Statut = $_['DocStatutTraitement']
            Index = $_['DocIndexEtat']; DateReception = $_['MailDateReception']
            TailleOctets = $_['DocTailleOctets']; OCR = $_['DocOcrApplique']
        }
    } | Export-Csv -Path $ExportPath -NoTypeInformation -Encoding UTF8
    Write-Host "`n  Export : $ExportPath" -ForegroundColor Cyan
}

Write-Host ""

<#
.SYNOPSIS
    Reconstruit l'index Azure AI Search à partir de la bibliothèque SharePoint.

.DESCRIPTION
    Parcourt DocumentsComptables et repousse chaque document dans l'index par
    lots. Utilise le texte déjà stocké dans DocTexteExtrait : aucun appel à
    Document Intelligence, donc aucun coût d'OCR — c'est la raison d'être de
    cette colonne.

    À lancer après un changement de schéma (Deploy-AzureAISearch.ps1 -Recreer),
    après une corruption, ou en test annuel de reconstruction.

    -SeulementEnAttente ne traite que les documents dont DocIndexEtat ≠ Indexé :
    c'est le mode de rattrapage quotidien, appelé aussi par le flux 04-supervision.

.EXAMPLE
    ./Reindex-Complet.ps1 -SiteUrl "https://x.sharepoint.com/sites/CabinetCompta" `
        -SearchUrl "https://docflow-compta.search.windows.net" -AdminKey $k

.EXAMPLE
    ./Reindex-Complet.ps1 -SiteUrl "..." -SearchUrl "..." -AdminKey $k -SeulementEnAttente
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][string] $SiteUrl,
    [Parameter(Mandatory)][string] $SearchUrl,
    [Parameter(Mandatory)][string] $AdminKey,
    [string] $Bibliotheque = 'DocumentsComptables',
    [string] $NomIndex     = 'documents-compta',
    [int]    $TailleLot    = 500,
    [switch] $SeulementEnAttente
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$ApiVersion = '2024-07-01'
$entetes = @{ 'api-key' = $AdminKey; 'Content-Type' = 'application/json; charset=utf-8' }

Connect-PnPOnline -Url $SiteUrl -Interactive
Write-Host "Connecté à $SiteUrl" -ForegroundColor Green

# L'API d'indexation plafonne à 1 000 documents ou 16 Mo par appel.
# 500 documents porteurs de texte extrait restent confortablement sous les 16 Mo.
if ($TailleLot -gt 1000) {
    Write-Host "TailleLot ramené à 1000 (limite de l'API)." -ForegroundColor Yellow
    $TailleLot = 1000
}

$requete = if ($SeulementEnAttente) {
    "<View><Query><Where><Neq><FieldRef Name='DocIndexEtat'/><Value Type='Choice'>Indexé</Value></Neq></Where></Query></View>"
} else { "<View><Query></Query></View>" }

Write-Host "Lecture de la bibliothèque…" -ForegroundColor Cyan
$items = Get-PnPListItem -List $Bibliotheque -Query $requete -PageSize 1000
Write-Host "$($items.Count) document(s) à traiter" -ForegroundColor Cyan

if ($items.Count -eq 0) { Write-Host "Rien à faire." -ForegroundColor Green; return }

$lot        = New-Object System.Collections.Generic.List[hashtable]
$idsDuLot   = New-Object System.Collections.Generic.List[int]
$total      = 0
$echecs     = 0
$chrono     = [System.Diagnostics.Stopwatch]::StartNew()

function Send-Lot {
    param([System.Collections.Generic.List[hashtable]]$Documents,
          [System.Collections.Generic.List[int]]$ItemIds)

    if ($Documents.Count -eq 0) { return $true }

    $corps = @{ value = $Documents } | ConvertTo-Json -Depth 6
    try {
        $r = Invoke-RestMethod -Method Post `
                -Uri "$($SearchUrl.TrimEnd('/'))/indexes/$NomIndex/docs/index?api-version=$ApiVersion" `
                -Headers $entetes -Body ([System.Text.Encoding]::UTF8.GetBytes($corps))

        # Le service renvoie 200 même si certains documents ont échoué :
        # il faut lire le statut de chaque élément, pas seulement le code HTTP.
        $ko = @($r.value | Where-Object { -not $_.status })
        if ($ko.Count -gt 0) {
            Write-Host "  $($ko.Count) document(s) refusé(s) dans ce lot :" -ForegroundColor Yellow
            $ko | Select-Object -First 5 | ForEach-Object {
                Write-Host "    $($_.key) — $($_.errorMessage)" -ForegroundColor Yellow
            }
        }

        # Marquage SharePoint pour les documents acceptés
        $okKeys = @($r.value | Where-Object { $_.status } | ForEach-Object { $_.key })
        for ($i = 0; $i -lt $Documents.Count; $i++) {
            if ($okKeys -contains $Documents[$i].id) {
                Set-PnPListItem -List $Bibliotheque -Identity $ItemIds[$i] `
                    -Values @{ DocIndexEtat = 'Indexé'; DocIndexDate = (Get-Date) } `
                    -UpdateType SystemUpdate | Out-Null
            }
        }
        return ($ko.Count -eq 0)
    }
    catch {
        Write-Host "  Lot rejeté : $($_.Exception.Message)" -ForegroundColor Red
        return $false
    }
}

foreach ($item in $items) {

    $hash = [string]$item['DocHash']
    if (-not $hash) {
        # Sans empreinte, pas de clé stable : on retombe sur l'ID SharePoint,
        # préfixé pour ne jamais entrer en collision avec un vrai hash.
        $hash = "spitem-$($item.Id)"
    }

    $client = [string]$item['DocClientTexte']
    $type   = if ($item['DocTypeDocument']) { [string]$item['DocTypeDocument'] } else { 'Non déterminé' }
    $url    = if ($item['FileRef']) { "$($SiteUrl.Split('/sites/')[0])$($item['FileRef'])" } else { '' }
    $lien   = if ($item['MailWebLink']) { [string]$item['MailWebLink'].Url } else { '' }

    $doc = @{
        '@search.action'  = 'mergeOrUpload'
        id                = $hash
        nomFichier        = [string]$item['FileLeafRef']
        contenu           = [string]$item['DocTexteExtrait']
        mailObjet         = [string]$item['MailObjet']
        mailCorps         = [string]$item['MailCorpsTexte']
        expediteurAdresse = [string]$item['MailExpediteurAdresse']
        expediteurNom     = [string]$item['MailExpediteurNom']
        client            = if ($client) { $client } else { '_NON CLASSE' }
        typeDocument      = $type
        extension         = [string]$item['DocExtension']
        annee             = if ($item['DocAnnee']) { [int]$item['DocAnnee'] } else { 0 }
        numeroFacture     = [string]$item['FactNumero']
        fournisseur       = [string]$item['FactFournisseur']
        montantTTC        = if ($item['FactMontantTTC']) { [double]$item['FactMontantTTC'] } else { 0.0 }
        montantHT         = if ($item['FactMontantHT'])  { [double]$item['FactMontantHT'] }  else { 0.0 }
        confiance         = if ($item['FactConfiance'])  { [double]$item['FactConfiance'] }  else { 0.0 }
        confidentialite   = if ($item['DocConfidentialite']) { [string]$item['DocConfidentialite'] } else { 'Standard' }
        tailleOctets      = if ($item['DocTailleOctets']) { [int64]$item['DocTailleOctets'] } else { 0 }
        ocrApplique       = [bool]$item['DocOcrApplique']
        sharePointUrl     = $url
        itemId            = [string]$item.Id
        mailWebLink       = $lien
    }
    if ($item['MailDateReception']) { $doc['dateReception'] = ([datetime]$item['MailDateReception']).ToString('o') }
    if ($item['FactDateFacture'])   { $doc['dateFacture']   = ([datetime]$item['FactDateFacture']).ToString('o') }
    if ($item['FactDateEcheance'])  { $doc['dateEcheance']  = ([datetime]$item['FactDateEcheance']).ToString('o') }

    # Les pièces marquées « Secret professionnel » restent hors index si la
    # politique du cabinet l'exige (docs/06 §6.2, point 7).
    if ($doc.confidentialite -eq 'Secret professionnel' -and $env:DOCFLOW_EXCLURE_SECRET -eq 'true') {
        continue
    }

    $lot.Add($doc)
    $idsDuLot.Add($item.Id)

    if ($lot.Count -ge $TailleLot) {
        if ($PSCmdlet.ShouldProcess("$($lot.Count) documents", "Indexer")) {
            if (-not (Send-Lot -Documents $lot -ItemIds $idsDuLot)) { $echecs++ }
        }
        $total += $lot.Count
        Write-Host ("  {0}/{1} — {2:hh\:mm\:ss}" -f $total, $items.Count, $chrono.Elapsed) -ForegroundColor DarkCyan
        $lot.Clear(); $idsDuLot.Clear()
        Start-Sleep -Milliseconds 300
    }
}

if ($lot.Count -gt 0 -and $PSCmdlet.ShouldProcess("$($lot.Count) documents", "Indexer")) {
    if (-not (Send-Lot -Documents $lot -ItemIds $idsDuLot)) { $echecs++ }
    $total += $lot.Count
}

$chrono.Stop()

$stats = Invoke-RestMethod -Method Get `
            -Uri "$($SearchUrl.TrimEnd('/'))/indexes/$NomIndex/stats?api-version=$ApiVersion" `
            -Headers $entetes

Write-Host @"

════════════════════════════════════════════════════════════════
  Réindexation terminée
    Documents traités ......... $total
    Lots en échec partiel ..... $echecs
    Durée ..................... $($chrono.Elapsed.ToString('hh\:mm\:ss'))

  État de l'index
    Documents ................. $($stats.documentCount)
    Stockage .................. $([math]::Round($stats.storageSize / 1MB, 1)) Mo
════════════════════════════════════════════════════════════════
"@ -ForegroundColor $(if ($echecs -gt 0) { 'Yellow' } else { 'Green' })

if ($stats.documentCount -ne $items.Count -and -not $SeulementEnAttente) {
    Write-Host "  Écart entre SharePoint ($($items.Count)) et l'index ($($stats.documentCount))." -ForegroundColor Yellow
    Write-Host "  Causes usuelles : doublons de hash (normal), documents exclus pour confidentialité." -ForegroundColor Yellow
}

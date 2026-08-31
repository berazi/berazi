<#
.SYNOPSIS
    Provisionne le socle SharePoint de DocFlow Compta : site, colonnes de site,
    type de contenu, bibliothèque, listes de référence, index, vues et dossiers.

.DESCRIPTION
    Script idempotent : chaque objet est créé s'il n'existe pas, ignoré sinon.
    Peut donc être relancé sans risque après une interruption ou pour appliquer
    un ajout de colonne.

    Prérequis :
        Install-Module PnP.PowerShell -Scope CurrentUser
        Droits d'administrateur SharePoint pour la création du site
        (utiliser -SiteExistant si le site est déjà créé).

.PARAMETER TenantUrl
    Racine du tenant, ex. https://moncabinet.sharepoint.com

.PARAMETER SiteAlias
    Alias du site, ex. CabinetCompta (donne /sites/CabinetCompta)

.PARAMETER Proprietaire
    UPN de l'expert-comptable — contrôle total.

.PARAMETER Assistant
    UPN de l'assistant désigné — contribution sans suppression.

.PARAMETER CompteService
    UPN du compte de service portant les connexions Power Automate.

.PARAMETER SiteExistant
    Ne tente pas de créer le site ; se contente de le configurer.

.EXAMPLE
    ./Provision-SharePoint.ps1 -TenantUrl "https://moncabinet.sharepoint.com" `
        -SiteAlias "CabinetCompta" -Proprietaire "moi@moncabinet.fr" `
        -Assistant "assistant@moncabinet.fr"
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][string] $TenantUrl,
    [Parameter(Mandatory)][string] $SiteAlias,
    [Parameter(Mandatory)][string] $Proprietaire,
    [string] $Assistant,
    [string] $CompteService,
    [string] $Titre         = "Cabinet — Documents comptables",
    [string] $Bibliotheque  = "DocumentsComptables",
    [switch] $SiteExistant
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$SiteUrl     = "$($TenantUrl.TrimEnd('/'))/sites/$SiteAlias"
$GroupeChamp = "DocFlow Compta"
$CtNom       = "Document comptable"

# ───────────────────────────────────────────────────────────────── Utilitaires

function Write-Etape { param([string]$m) Write-Host "`n=== $m" -ForegroundColor Cyan }
function Write-Ok    { param([string]$m) Write-Host "  [OK]   $m" -ForegroundColor Green }
function Write-Skip  { param([string]$m) Write-Host "  [--]   $m" -ForegroundColor DarkGray }
function Write-Warn2 { param([string]$m) Write-Host "  [!]    $m" -ForegroundColor Yellow }

function Test-PnPFieldExists {
    param([string]$InternalName, [string]$List)
    try {
        if ($List) { $null = Get-PnPField -List $List -Identity $InternalName -ErrorAction Stop }
        else       { $null = Get-PnPField -Identity $InternalName -ErrorAction Stop }
        return $true
    } catch { return $false }
}

function Test-PnPListExists {
    param([string]$Title)
    try { $null = Get-PnPList -Identity $Title -ErrorAction Stop; return $true }
    catch { return $false }
}

<#  Crée une colonne de site si elle n'existe pas déjà.
    Type Choice  -> passer -Choices
    Type Lookup  -> passer -ListeCible (le champ est créé par XML, Add-PnPField
                    ne gérant pas proprement les lookups) #>
function New-ChampSite {
    param(
        [Parameter(Mandatory)][string] $InternalName,
        [Parameter(Mandatory)][string] $DisplayName,
        [Parameter(Mandatory)][string] $Type,
        [string[]] $Choices,
        [string]   $ListeCible,
        [string]   $Description = "",
        [int]      $MaxLength   = 255,
        [int]      $Decimals    = -1,
        [switch]   $RichText
    )

    if (Test-PnPFieldExists -InternalName $InternalName) {
        Write-Skip "champ $InternalName (déjà présent)"
        return
    }

    switch ($Type) {
        'Lookup' {
            $liste = Get-PnPList -Identity $ListeCible
            $xml = @"
<Field Type="Lookup" DisplayName="$DisplayName" Name="$InternalName" StaticName="$InternalName"
       ID="{$([guid]::NewGuid())}" Group="$GroupeChamp" List="{$($liste.Id)}" ShowField="Title"
       Description="$Description" />
"@
            Add-PnPFieldFromXml -FieldXml $xml | Out-Null
        }
        'Note' {
            $rich = if ($RichText) { 'TRUE' } else { 'FALSE' }
            $xml = @"
<Field Type="Note" DisplayName="$DisplayName" Name="$InternalName" StaticName="$InternalName"
       ID="{$([guid]::NewGuid())}" Group="$GroupeChamp" NumLines="6" RichText="$rich"
       RestrictedMode="TRUE" Description="$Description" />
"@
            Add-PnPFieldFromXml -FieldXml $xml | Out-Null
        }
        'Choice' {
            Add-PnPField -DisplayName $DisplayName -InternalName $InternalName `
                         -Type Choice -Choices $Choices -Group $GroupeChamp | Out-Null
        }
        'Number' {
            $dec = if ($Decimals -ge 0) { "Decimals=`"$Decimals`"" } else { "" }
            $xml = @"
<Field Type="Number" DisplayName="$DisplayName" Name="$InternalName" StaticName="$InternalName"
       ID="{$([guid]::NewGuid())}" Group="$GroupeChamp" $dec Description="$Description" />
"@
            Add-PnPFieldFromXml -FieldXml $xml | Out-Null
        }
        'Currency' {
            $xml = @"
<Field Type="Currency" DisplayName="$DisplayName" Name="$InternalName" StaticName="$InternalName"
       ID="{$([guid]::NewGuid())}" Group="$GroupeChamp" Decimals="2" LCID="1036"
       Description="$Description" />
"@
            Add-PnPFieldFromXml -FieldXml $xml | Out-Null
        }
        'Text' {
            $xml = @"
<Field Type="Text" DisplayName="$DisplayName" Name="$InternalName" StaticName="$InternalName"
       ID="{$([guid]::NewGuid())}" Group="$GroupeChamp" MaxLength="$MaxLength"
       Description="$Description" />
"@
            Add-PnPFieldFromXml -FieldXml $xml | Out-Null
        }
        default {
            Add-PnPField -DisplayName $DisplayName -InternalName $InternalName `
                         -Type $Type -Group $GroupeChamp | Out-Null
        }
    }
    Write-Ok "champ $InternalName ($Type)"
}

function Set-ChampIndexe {
    param([string]$List, [string]$InternalName)
    try {
        Set-PnPField -List $List -Identity $InternalName -Values @{ Indexed = $true } -ErrorAction Stop
        Write-Ok "index sur $InternalName"
    } catch {
        Write-Warn2 "index impossible sur $InternalName : $($_.Exception.Message)"
    }
}

# ────────────────────────────────────────────────────────────── 1. Site

Write-Etape "Connexion et création du site"

if (-not $SiteExistant) {
    Connect-PnPOnline -Url $TenantUrl -Interactive
    $existe = $null
    try { $existe = Get-PnPTenantSite -Identity $SiteUrl -ErrorAction Stop } catch { }

    if ($existe) {
        Write-Skip "site $SiteUrl (déjà présent)"
    }
    elseif ($PSCmdlet.ShouldProcess($SiteUrl, "Créer le site")) {
        # Site d'équipe SANS groupe M365 : pas de boîte mail ni de Teams parasites,
        # permissions gérées par groupes SharePoint classiques (cf. docs/02 §2.1).
        New-PnPSite -Type TeamSiteWithoutMicrosoft365Group `
                    -Title $Titre -Url $SiteUrl -Owner $Proprietaire `
                    -TimeZone 3 -Lcid 1036 | Out-Null      # 3 = UTC+01 Paris, 1036 = fr-FR
        Write-Ok "site créé : $SiteUrl"
        Start-Sleep -Seconds 20
    }
}

Connect-PnPOnline -Url $SiteUrl -Interactive
Write-Ok "connecté à $SiteUrl"

# ──────────────────────────────────────────── 2. Listes de référence (avant les lookups)

Write-Etape "Listes de référence"

foreach ($l in @(
    @{ Nom = 'Clients';              Modele = 'GenericList' },
    @{ Nom = 'ReglesClassification'; Modele = 'GenericList' },
    @{ Nom = 'JournalTraitement';    Modele = 'GenericList' },
    @{ Nom = 'ImportsHistoriques';   Modele = 'GenericList' },
    @{ Nom = 'ParametresApplication';Modele = 'GenericList' },
    @{ Nom = 'ExpediteursIgnores';   Modele = 'GenericList' }
)) {
    if (Test-PnPListExists -Title $l.Nom) { Write-Skip "liste $($l.Nom)" }
    else {
        New-PnPList -Title $l.Nom -Template $l.Modele -OnQuickLaunch:$false | Out-Null
        Write-Ok "liste $($l.Nom)"
    }
}

# --- Colonnes de la liste Clients
Write-Etape "Colonnes — Clients"
$champsClients = @(
    @{ N='CliCode';            D='Code dossier';        T='Text' },
    @{ N='CliDomaines';        D='Domaines mail';       T='Note'; Desc='Un domaine par ligne, ex. dupont-sarl.fr' },
    @{ N='CliEmails';          D='Adresses exactes';    T='Note'; Desc='Une adresse par ligne — prioritaire sur le domaine' },
    @{ N='CliSiren';           D='SIREN';               T='Text'; Max=9 },
    @{ N='CliDossierUrl';      D='Dossier cible';       T='URL' },
    @{ N='CliActif';           D='Actif';               T='Boolean' },
    @{ N='CliRetentionAnnees'; D='Rétention (années)';  T='Number'; Dec=0 }
)
foreach ($c in $champsClients) {
    if (Test-PnPFieldExists -InternalName $c.N -List 'Clients') { Write-Skip "Clients.$($c.N)"; continue }
    switch ($c.T) {
        'Note'   { Add-PnPFieldFromXml -List 'Clients' -FieldXml "<Field Type='Note' DisplayName='$($c.D)' Name='$($c.N)' StaticName='$($c.N)' ID='{$([guid]::NewGuid())}' NumLines='6' RichText='FALSE' RestrictedMode='TRUE' Description='$($c.Desc)' />" | Out-Null }
        'Number' { Add-PnPFieldFromXml -List 'Clients' -FieldXml "<Field Type='Number' DisplayName='$($c.D)' Name='$($c.N)' StaticName='$($c.N)' ID='{$([guid]::NewGuid())}' Decimals='0' />" | Out-Null }
        'Text'   { $max = if ($c.ContainsKey('Max')) { $c.Max } else { 255 }
                   Add-PnPFieldFromXml -List 'Clients' -FieldXml "<Field Type='Text' DisplayName='$($c.D)' Name='$($c.N)' StaticName='$($c.N)' ID='{$([guid]::NewGuid())}' MaxLength='$max' />" | Out-Null }
        default  { Add-PnPField -List 'Clients' -DisplayName $c.D -InternalName $c.N -Type $c.T -AddToDefaultView | Out-Null }
    }
    Write-Ok "Clients.$($c.N)"
}

# --- Colonnes de la liste ReglesClassification
Write-Etape "Colonnes — ReglesClassification"
$typesDoc = @(
    'Facture fournisseur','Facture client','Relevé bancaire','Note de frais',
    'Déclaration fiscale','Bulletin de paie','Contrat','Courrier administratif',
    'Justificatif divers','Corps de mail','Non déterminé'
)
if (-not (Test-PnPFieldExists -InternalName 'RegChampCible' -List 'ReglesClassification')) {
    Add-PnPField -List 'ReglesClassification' -DisplayName 'Champ cible' -InternalName 'RegChampCible' `
                 -Type Choice -Choices 'Objet','Expéditeur','Nom de fichier','Texte extrait' -AddToDefaultView | Out-Null
    Add-PnPFieldFromXml -List 'ReglesClassification' -FieldXml "<Field Type='Note' DisplayName='Mots-clés' Name='RegMotsCles' StaticName='RegMotsCles' ID='{$([guid]::NewGuid())}' NumLines='8' RichText='FALSE' RestrictedMode='TRUE' Description='Un motif par ligne' />" | Out-Null
    Add-PnPField -List 'ReglesClassification' -DisplayName 'Type de document' -InternalName 'RegTypeDocument' `
                 -Type Choice -Choices $typesDoc -AddToDefaultView | Out-Null
    Add-PnPFieldFromXml -List 'ReglesClassification' -FieldXml "<Field Type='Number' DisplayName='Priorité' Name='RegPriorite' StaticName='RegPriorite' ID='{$([guid]::NewGuid())}' Decimals='0' />" | Out-Null
    Add-PnPField -List 'ReglesClassification' -DisplayName 'Actif' -InternalName 'RegActif' -Type Boolean -AddToDefaultView | Out-Null
    Write-Ok "colonnes ReglesClassification"
} else { Write-Skip "colonnes ReglesClassification" }

# --- Colonnes de la liste JournalTraitement
Write-Etape "Colonnes — JournalTraitement"
if (-not (Test-PnPFieldExists -InternalName 'JrnNiveau' -List 'JournalTraitement')) {
    Add-PnPFieldFromXml -List 'JournalTraitement' -FieldXml "<Field Type='Text' DisplayName='Flux' Name='JrnFlux' StaticName='JrnFlux' ID='{$([guid]::NewGuid())}' MaxLength='100' />" | Out-Null
    Add-PnPFieldFromXml -List 'JournalTraitement' -FieldXml "<Field Type='Text' DisplayName='Étape' Name='JrnEtape' StaticName='JrnEtape' ID='{$([guid]::NewGuid())}' MaxLength='100' />" | Out-Null
    Add-PnPField -List 'JournalTraitement' -DisplayName 'Niveau' -InternalName 'JrnNiveau' -Type Choice -Choices 'Info','Avertissement','Erreur' -AddToDefaultView | Out-Null
    Add-PnPFieldFromXml -List 'JournalTraitement' -FieldXml "<Field Type='Note' DisplayName='Message' Name='JrnMessage' StaticName='JrnMessage' ID='{$([guid]::NewGuid())}' NumLines='4' RichText='FALSE' RestrictedMode='TRUE' />" | Out-Null
    Add-PnPFieldFromXml -List 'JournalTraitement' -FieldXml "<Field Type='Note' DisplayName='Détail technique' Name='JrnDetailTechnique' StaticName='JrnDetailTechnique' ID='{$([guid]::NewGuid())}' NumLines='8' RichText='FALSE' RestrictedMode='TRUE' />" | Out-Null
    Add-PnPFieldFromXml -List 'JournalTraitement' -FieldXml "<Field Type='Text' DisplayName='ID message' Name='JrnMailMessageId' StaticName='JrnMailMessageId' ID='{$([guid]::NewGuid())}' MaxLength='255' />" | Out-Null
    Add-PnPField -List 'JournalTraitement' -DisplayName 'Lien vers le mail' -InternalName 'JrnMailWebLink' -Type URL -AddToDefaultView | Out-Null
    Add-PnPFieldFromXml -List 'JournalTraitement' -FieldXml "<Field Type='Text' DisplayName='Fichier' Name='JrnFichier' StaticName='JrnFichier' ID='{$([guid]::NewGuid())}' MaxLength='255' />" | Out-Null
    Add-PnPField -List 'JournalTraitement' -DisplayName 'Statut de reprise' -InternalName 'JrnStatutReprise' -Type Choice -Choices 'À reprendre','Repris','Ignoré','Sans objet' -AddToDefaultView | Out-Null
    Add-PnPFieldFromXml -List 'JournalTraitement' -FieldXml "<Field Type='Number' DisplayName='Tentatives' Name='JrnTentatives' StaticName='JrnTentatives' ID='{$([guid]::NewGuid())}' Decimals='0' />" | Out-Null
    Add-PnPField -List 'JournalTraitement' -DisplayName 'Date événement' -InternalName 'JrnDateEvenement' -Type DateTime -AddToDefaultView | Out-Null
    Write-Ok "colonnes JournalTraitement"
    foreach ($i in 'JrnNiveau','JrnStatutReprise','JrnMailMessageId','JrnDateEvenement') {
        Set-ChampIndexe -List 'JournalTraitement' -InternalName $i
    }
} else { Write-Skip "colonnes JournalTraitement" }

# --- Colonnes de la liste ImportsHistoriques
Write-Etape "Colonnes — ImportsHistoriques"
if (-not (Test-PnPFieldExists -InternalName 'ImpStatut' -List 'ImportsHistoriques')) {
    Add-PnPField -List 'ImportsHistoriques' -DisplayName 'Date début' -InternalName 'ImpDateDebut' -Type DateTime -AddToDefaultView | Out-Null
    Add-PnPField -List 'ImportsHistoriques' -DisplayName 'Date fin'   -InternalName 'ImpDateFin'   -Type DateTime -AddToDefaultView | Out-Null
    Add-PnPFieldFromXml -List 'ImportsHistoriques' -FieldXml "<Field Type='Text' DisplayName='Dossier Outlook' Name='ImpDossier' StaticName='ImpDossier' ID='{$([guid]::NewGuid())}' MaxLength='255' />" | Out-Null
    foreach ($n in 'ImpNbMailsLus','ImpNbFichiers','ImpNbDoublons','ImpNbErreurs') {
        Add-PnPFieldFromXml -List 'ImportsHistoriques' -FieldXml "<Field Type='Number' DisplayName='$n' Name='$n' StaticName='$n' ID='{$([guid]::NewGuid())}' Decimals='0' />" | Out-Null
    }
    Add-PnPField -List 'ImportsHistoriques' -DisplayName 'Statut' -InternalName 'ImpStatut' -Type Choice -Choices 'En cours','Terminé','Interrompu','Échec' -AddToDefaultView | Out-Null
    Add-PnPFieldFromXml -List 'ImportsHistoriques' -FieldXml "<Field Type='Text' DisplayName='Curseur' Name='ImpCurseur' StaticName='ImpCurseur' ID='{$([guid]::NewGuid())}' MaxLength='60' Description='Dernier receivedDateTime traité — permet la reprise exacte' />" | Out-Null
    Add-PnPField -List 'ImportsHistoriques' -DisplayName 'Journal' -InternalName 'ImpJournalUrl' -Type URL -AddToDefaultView | Out-Null
    Write-Ok "colonnes ImportsHistoriques"
} else { Write-Skip "colonnes ImportsHistoriques" }

# --- Colonnes ExpediteursIgnores / ParametresApplication
if (-not (Test-PnPFieldExists -InternalName 'IgnMotif' -List 'ExpediteursIgnores')) {
    Add-PnPFieldFromXml -List 'ExpediteursIgnores' -FieldXml "<Field Type='Text' DisplayName='Motif' Name='IgnMotif' StaticName='IgnMotif' ID='{$([guid]::NewGuid())}' MaxLength='255' />" | Out-Null
    Add-PnPField -List 'ExpediteursIgnores' -DisplayName 'Actif' -InternalName 'IgnActif' -Type Boolean -AddToDefaultView | Out-Null
    Write-Ok "colonnes ExpediteursIgnores"
}
if (-not (Test-PnPFieldExists -InternalName 'ParValeur' -List 'ParametresApplication')) {
    Add-PnPFieldFromXml -List 'ParametresApplication' -FieldXml "<Field Type='Note' DisplayName='Valeur' Name='ParValeur' StaticName='ParValeur' ID='{$([guid]::NewGuid())}' NumLines='4' RichText='FALSE' RestrictedMode='TRUE' />" | Out-Null
    Add-PnPFieldFromXml -List 'ParametresApplication' -FieldXml "<Field Type='Text' DisplayName='Description' Name='ParDescription' StaticName='ParDescription' ID='{$([guid]::NewGuid())}' MaxLength='255' />" | Out-Null
    Write-Ok "colonnes ParametresApplication"
}

# ─────────────────────────────────────────── 3. Colonnes de site du document

Write-Etape "Colonnes de site — Document comptable"

$statuts   = 'À vérifier','Validé','En erreur','Doublon','Quarantaine','Archivé'
$sources   = 'Flux temps réel','Import historique','Dépôt manuel','Reprise erreur'
$confid    = 'Standard','Sensible','Secret professionnel'
$etatsIdx  = 'Indexé','En attente','Erreur','Non applicable'

# Identification
New-ChampSite -InternalName 'DocHash'          -DisplayName 'Empreinte SHA-256' -Type Text -MaxLength 128 -Description 'Clé de déduplication'
New-ChampSite -InternalName 'DocExtension'     -DisplayName 'Extension'         -Type Text -MaxLength 10
New-ChampSite -InternalName 'DocTailleOctets'  -DisplayName 'Taille (octets)'   -Type Number -Decimals 0
New-ChampSite -InternalName 'DocSourceImport'  -DisplayName 'Source'            -Type Choice -Choices $sources
New-ChampSite -InternalName 'DocDateCapture'   -DisplayName 'Date de capture'   -Type DateTime

# Rattachement métier
New-ChampSite -InternalName 'DocAnnee'         -DisplayName 'Année'             -Type Number -Decimals 0
New-ChampSite -InternalName 'DocClient'        -DisplayName 'Client'            -Type Lookup -ListeCible 'Clients'
New-ChampSite -InternalName 'DocClientTexte'   -DisplayName 'Client (texte)'    -Type Text -Description 'Doublon dénormalisé — indexable et raffinable'
New-ChampSite -InternalName 'DocTypeDocument'  -DisplayName 'Type de document'  -Type Choice -Choices $typesDoc
New-ChampSite -InternalName 'DocPeriode'       -DisplayName 'Période concernée' -Type Text -MaxLength 7 -Description 'Format AAAA-MM'
New-ChampSite -InternalName 'DocStatutTraitement' -DisplayName 'Statut'         -Type Choice -Choices $statuts
New-ChampSite -InternalName 'DocConfidentialite'  -DisplayName 'Confidentialité'-Type Choice -Choices $confid

# Provenance email
New-ChampSite -InternalName 'MailInternetMessageId' -DisplayName 'ID Internet du message' -Type Text -Description 'Anti-rejeu'
New-ChampSite -InternalName 'MailExpediteurAdresse' -DisplayName 'Expéditeur (email)'     -Type Text
New-ChampSite -InternalName 'MailExpediteurNom'     -DisplayName 'Expéditeur (nom)'       -Type Text
New-ChampSite -InternalName 'MailDestinataires'     -DisplayName 'Destinataires'          -Type Note
New-ChampSite -InternalName 'MailObjet'             -DisplayName 'Objet du mail'          -Type Text
New-ChampSite -InternalName 'MailDateReception'     -DisplayName 'Date de réception'      -Type DateTime
New-ChampSite -InternalName 'MailCorpsTexte'        -DisplayName 'Corps du mail'          -Type Note
New-ChampSite -InternalName 'MailWebLink'           -DisplayName 'Lien vers l''email'     -Type URL
New-ChampSite -InternalName 'MailNbPiecesJointes'   -DisplayName 'Nb de pièces jointes'   -Type Number -Decimals 0
New-ChampSite -InternalName 'MailDossier'           -DisplayName 'Dossier Outlook'        -Type Text

# Contenu extrait / indexation
New-ChampSite -InternalName 'DocTexteExtrait' -DisplayName 'Texte extrait'   -Type Note -Description 'Sortie OCR — alimente la recherche et évite de repayer l''OCR à chaque réindexation'
New-ChampSite -InternalName 'DocOcrApplique'  -DisplayName 'OCR appliqué'    -Type Boolean
New-ChampSite -InternalName 'DocNbPages'      -DisplayName 'Nombre de pages' -Type Number -Decimals 0
New-ChampSite -InternalName 'DocIndexEtat'    -DisplayName 'État d''indexation' -Type Choice -Choices $etatsIdx
New-ChampSite -InternalName 'DocIndexDate'    -DisplayName 'Date d''indexation' -Type DateTime

# Facture
New-ChampSite -InternalName 'FactNumero'      -DisplayName 'N° de facture'   -Type Text -MaxLength 60
New-ChampSite -InternalName 'FactFournisseur' -DisplayName 'Fournisseur'     -Type Text
New-ChampSite -InternalName 'FactMontantHT'   -DisplayName 'Montant HT'      -Type Currency
New-ChampSite -InternalName 'FactMontantTVA'  -DisplayName 'TVA'             -Type Currency
New-ChampSite -InternalName 'FactMontantTTC'  -DisplayName 'Montant TTC'     -Type Currency
New-ChampSite -InternalName 'FactDevise'      -DisplayName 'Devise'          -Type Text -MaxLength 3
New-ChampSite -InternalName 'FactDateFacture' -DisplayName 'Date de facture' -Type DateTime
New-ChampSite -InternalName 'FactDateEcheance'-DisplayName 'Date d''échéance'-Type DateTime
New-ChampSite -InternalName 'FactConfiance'   -DisplayName 'Indice de confiance' -Type Number -Decimals 2 -Description '0 à 1 — sous 0,80 la valeur est signalée comme à vérifier'

# Conformité
New-ChampSite -InternalName 'DocDatePurge'    -DisplayName 'Date de purge'   -Type DateTime
New-ChampSite -InternalName 'DocContientDCP'  -DisplayName 'Données personnelles' -Type Boolean

# ──────────────────────────────────────────── 4. Type de contenu

Write-Etape "Type de contenu « $CtNom »"

$ct = $null
try { $ct = Get-PnPContentType -Identity $CtNom -ErrorAction Stop } catch { }
if ($ct) { Write-Skip "type de contenu (déjà présent)" }
else {
    Add-PnPContentType -Name $CtNom -Group $GroupeChamp `
                       -ParentContentType (Get-PnPContentType -Identity "Document") `
                       -Description "Document comptable capté depuis Outlook" | Out-Null
    Write-Ok "type de contenu créé"
}

$champsCt = @(
    'DocHash','DocExtension','DocTailleOctets','DocSourceImport','DocDateCapture',
    'DocAnnee','DocClient','DocClientTexte','DocTypeDocument','DocPeriode',
    'DocStatutTraitement','DocConfidentialite',
    'MailInternetMessageId','MailExpediteurAdresse','MailExpediteurNom','MailDestinataires',
    'MailObjet','MailDateReception','MailCorpsTexte','MailWebLink','MailNbPiecesJointes','MailDossier',
    'DocTexteExtrait','DocOcrApplique','DocNbPages','DocIndexEtat','DocIndexDate',
    'FactNumero','FactFournisseur','FactMontantHT','FactMontantTVA','FactMontantTTC',
    'FactDevise','FactDateFacture','FactDateEcheance','FactConfiance',
    'DocDatePurge','DocContientDCP'
)
foreach ($f in $champsCt) {
    try {
        Add-PnPFieldToContentType -Field $f -ContentType $CtNom -ErrorAction Stop
    } catch {
        # Déjà rattaché : silencieux, le script doit rester relançable
    }
}
Write-Ok "$($champsCt.Count) champs rattachés au type de contenu"

# ──────────────────────────────────────────── 5. Bibliothèque

Write-Etape "Bibliothèque $Bibliotheque"

if (Test-PnPListExists -Title $Bibliotheque) { Write-Skip "bibliothèque (déjà présente)" }
else {
    New-PnPList -Title $Bibliotheque -Template DocumentLibrary -OnQuickLaunch | Out-Null
    Write-Ok "bibliothèque créée"
}

Set-PnPList -Identity $Bibliotheque `
            -EnableVersioning $true -MajorVersions 50 `
            -EnableContentTypes $true `
            -ForceCheckout $false | Out-Null
Write-Ok "versioning 50, types de contenu activés, extraction obligatoire désactivée"

try {
    Add-PnPContentTypeToList -List $Bibliotheque -ContentType $CtNom -DefaultContentType
    Write-Ok "type de contenu appliqué comme type par défaut"
} catch { Write-Skip "type de contenu déjà rattaché" }

# Le champ Title ne doit jamais bloquer une écriture de flux
Set-PnPField -List $Bibliotheque -Identity 'Title' -Values @{ Required = $false } | Out-Null

# ──────────────────────────────────────────── 6. Index

Write-Etape "Colonnes indexées (12 sur 20 autorisées)"

$aIndexer = @(
    'DocHash','DocExtension','DocAnnee','DocClientTexte','DocTypeDocument',
    'DocStatutTraitement','MailInternetMessageId','MailExpediteurAdresse',
    'MailDateReception','DocIndexEtat','FactMontantTTC','DocDatePurge'
)
foreach ($i in $aIndexer) { Set-ChampIndexe -List $Bibliotheque -InternalName $i }

# ──────────────────────────────────────────── 7. Vues

Write-Etape "Vues"

$vues = @(
    @{ T='À vérifier'; F=@('DocIcon','LinkFilename','DocClientTexte','DocTypeDocument','MailExpediteurNom','MailDateReception','FactMontantTTC');
       Q="<Where><Eq><FieldRef Name='DocStatutTraitement'/><Value Type='Choice'>À vérifier</Value></Eq></Where><OrderBy><FieldRef Name='MailDateReception' Ascending='FALSE'/></OrderBy>"; Def=$true },
    @{ T='Tout le fonds'; F=@('DocIcon','LinkFilename','DocAnnee','DocClientTexte','DocTypeDocument','MailDateReception');
       Q="<OrderBy><FieldRef Name='MailDateReception' Ascending='FALSE'/></OrderBy>"; Def=$false },
    @{ T='Non classés'; F=@('DocIcon','LinkFilename','MailExpediteurAdresse','MailObjet','MailWebLink','MailDateReception');
       Q="<Where><BeginsWith><FieldRef Name='DocClientTexte'/><Value Type='Text'>_NON CLASSE</Value></BeginsWith></Where><OrderBy><FieldRef Name='MailDateReception' Ascending='TRUE'/></OrderBy>"; Def=$false },
    @{ T='En erreur'; F=@('DocIcon','LinkFilename','MailExpediteurAdresse','MailWebLink','DocStatutTraitement','DocDateCapture');
       Q="<Where><Eq><FieldRef Name='DocStatutTraitement'/><Value Type='Choice'>En erreur</Value></Eq></Where><OrderBy><FieldRef Name='DocDateCapture' Ascending='FALSE'/></OrderBy>"; Def=$false },
    @{ T='Échéances 30 jours'; F=@('DocIcon','LinkFilename','FactFournisseur','FactNumero','FactMontantTTC','FactDateEcheance');
       Q="<Where><And><IsNotNull><FieldRef Name='FactDateEcheance'/></IsNotNull><Leq><FieldRef Name='FactDateEcheance'/><Value Type='DateTime'><Today OffsetDays='30'/></Value></Leq></And></Where><OrderBy><FieldRef Name='FactDateEcheance' Ascending='TRUE'/></OrderBy>"; Def=$false },
    @{ T='Indexation en attente'; F=@('DocIcon','LinkFilename','DocIndexEtat','DocDateCapture');
       Q="<Where><Neq><FieldRef Name='DocIndexEtat'/><Value Type='Choice'>Indexé</Value></Neq></Where><OrderBy><FieldRef Name='DocDateCapture' Ascending='TRUE'/></OrderBy>"; Def=$false }
)

foreach ($v in $vues) {
    $existe = Get-PnPView -List $Bibliotheque | Where-Object { $_.Title -eq $v.T }
    if ($existe) { Write-Skip "vue « $($v.T) »"; continue }
    Add-PnPView -List $Bibliotheque -Title $v.T -Fields $v.F -Query $v.Q `
                -SetAsDefault:$v.Def -RowLimit 100 | Out-Null
    Write-Ok "vue « $($v.T) »"
}

# ──────────────────────────────────────────── 8. Dossiers techniques

Write-Etape "Dossiers techniques"
foreach ($d in '_QUARANTAINE','_CORPS DE MAIL','_LOGS') {
    try {
        Add-PnPFolder -Name $d -Folder $Bibliotheque -ErrorAction Stop | Out-Null
        Write-Ok "dossier $d"
    } catch { Write-Skip "dossier $d" }
}

# ──────────────────────────────────────────── 9. Règles de classification initiales

Write-Etape "Jeu de règles de classification initial"

$reglesInit = @(
    @{ T='Facture (objet)';        C='Objet';         M="facture`ninvoice`nFA-`nFACT`nnote de débit"; D='Facture fournisseur'; P=10 },
    @{ T='Relevé bancaire';        C='Objet';         M="relevé`nreleve de compte`nextrait de compte`nrelevé bancaire"; D='Relevé bancaire'; P=20 },
    @{ T='Note de frais';          C='Objet';         M="note de frais`nfrais de déplacement`nremboursement de frais"; D='Note de frais'; P=30 },
    @{ T='Bulletin de paie';       C='Objet';         M="bulletin de paie`nfiche de paie`nbulletin de salaire"; D='Bulletin de paie'; P=40 },
    @{ T='Déclaration fiscale';    C='Objet';         M="TVA`nCA3`nliasse`ndéclaration`nIS`nCVAE"; D='Déclaration fiscale'; P=50 },
    @{ T='Administration';         C='Expéditeur';    M="@urssaf.fr`n@impots.gouv.fr`n@dgfip.finances.gouv.fr`n@net-entreprises.fr"; D='Courrier administratif'; P=60 },
    @{ T='Facture (contenu)';      C='Texte extrait'; M="Montant total TTC`nTVA sur les débits`nNet à payer"; D='Facture fournisseur'; P=70 },
    @{ T='Contrat';                C='Objet';         M="contrat`navenant`nconvention"; D='Contrat'; P=80 }
)

if (@(Get-PnPListItem -List 'ReglesClassification' -PageSize 1).Count -eq 0) {
    foreach ($r in $reglesInit) {
        Add-PnPListItem -List 'ReglesClassification' -Values @{
            Title           = $r.T
            RegChampCible   = $r.C
            RegMotsCles     = $r.M
            RegTypeDocument = $r.D
            RegPriorite     = $r.P
            RegActif        = $true
        } | Out-Null
    }
    Write-Ok "$($reglesInit.Count) règles créées"
} else { Write-Skip "règles déjà présentes" }

# ──────────────────────────────────────────── 10. Paramètres applicatifs

Write-Etape "Paramètres applicatifs"
$params = @(
    @{ K='NbAnomalies';        V='0';  D='Compteur recalculé par 04-supervision' },
    @{ K='SeuilConfianceIA';   V='0.80'; D='En-dessous, les montants extraits sont signalés' },
    @{ K='MoteurRecherche';    V='azure'; D='azure | sharepoint — pilote 03-recherche-documents' },
    @{ K='TailleMaxApercuMo';  V='8'; D='Au-delà, l''aperçu bascule sur ouverture externe' }
)
foreach ($p in $params) {
    $ex = @(Get-PnPListItem -List 'ParametresApplication' -Query "<View><Query><Where><Eq><FieldRef Name='Title'/><Value Type='Text'>$($p.K)</Value></Eq></Where></Query></View>")
    if ($ex.Count -gt 0) { Write-Skip "paramètre $($p.K)"; continue }
    Add-PnPListItem -List 'ParametresApplication' -Values @{
        Title = $p.K; ParValeur = $p.V; ParDescription = $p.D
    } | Out-Null
    Write-Ok "paramètre $($p.K)"
}

# ──────────────────────────────────────────── Fin

Write-Host @"

════════════════════════════════════════════════════════════════════
  Provisioning terminé
    Site ........... $SiteUrl
    Bibliothèque ... $Bibliotheque
    Colonnes ....... $($champsCt.Count) + colonnes des listes de référence
    Index .......... $($aIndexer.Count) / 20
    Vues ........... $($vues.Count)

  Étapes suivantes
    1. Alimenter la liste « Clients » AVANT tout import historique
       (sans elle, tout part dans _NON CLASSE)
    2. Exécuter Set-Securite.ps1 pour cloisonner les accès
    3. Mapper les propriétés gérées de recherche (docs/02 §2.11)
       puis lancer une réindexation de la bibliothèque
    4. Déployer la solution Power Platform
════════════════════════════════════════════════════════════════════
"@ -ForegroundColor Cyan

<#
.SYNOPSIS
    Importe l'historique d'une boîte Outlook (mails + pièces jointes PDF et autres)
    vers la bibliothèque SharePoint DocFlow Compta.

.DESCRIPTION
    Reprend la même chaîne de traitement que le flux temps réel :
        contrôles → déduplication → OCR → classement → indexation
    mais via Microsoft Graph, qui pagine réellement et absorbe le throttling.
    C'est l'outil de la reprise initiale ; Power Automate reste l'outil du
    quotidien et des rattrapages ponctuels (cf. docs/09 §9.2).

    Idempotent : relancer le script sur une plage déjà traitée ne crée aucun
    doublon (contrôle sur MailInternetMessageId puis sur le SHA-256 du fichier).

.PARAMETER ModeSimulation
    Analyse et compte sans rien écrire. À utiliser systématiquement en premier.

.PARAMETER Reprendre
    Reprend la campagne -CampagneId à partir de son curseur.

.EXAMPLE
    ./Import-OutlookHistorique.ps1 -SiteUrl "https://x.sharepoint.com/sites/CabinetCompta" `
        -Mailbox "moi@moncabinet.fr" -Depuis 2023-01-01 -Jusqua 2023-12-31 -ModeSimulation

.NOTES
    Prérequis :
        Install-Module Microsoft.Graph.Authentication -Scope CurrentUser
        Install-Module PnP.PowerShell -Scope CurrentUser
    Permissions Graph déléguées : Mail.Read (ou Mail.Read.Shared pour une boîte partagée)
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][string]   $SiteUrl,
    [Parameter(Mandatory)][string]   $Mailbox,
    [datetime] $Depuis   = (Get-Date).AddYears(-1),
    [datetime] $Jusqua   = (Get-Date),
    [string]   $Dossier  = 'Inbox',
    [switch]   $Recursif,
    [string]   $Bibliotheque = 'DocumentsComptables',

    [string[]] $Extensions = @('pdf','docx','doc','xlsx','xls','csv','txt',
                               'png','jpg','jpeg','tiff','eml','msg','zip','xml'),
    [int]      $TailleMaxMo = 45,
    [string]   $ExpediteurContient,
    [switch]   $SansPieceJointe,
    [switch]   $DecompresserZip,
    [switch]   $ArchiverEml,

    [switch]   $AvecOCR,
    [string]   $UrlDocIntelligence,
    [string]   $CleDocIntelligence,

    [switch]   $AvecIndexation,
    [string]   $UrlAzureSearch,
    [string]   $CleAzureSearch,
    [string]   $NomIndex = 'documents-compta',

    [int]      $Lot = 50,
    [switch]   $ModeSimulation,
    [switch]   $Reprendre,
    [string]   $CampagneId
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

# ══════════════════════════════════════════════════════════════ Compteurs

$stats = [ordered]@{
    MailsLus = 0; MailsIgnores = 0; PjVues = 0; PjImportees = 0
    PjDoublons = 0; PjInline = 0; PjExtension = 0; PjQuarantaine = 0
    CorpsArchives = 0; Indexes = 0; Erreurs = 0; Pages = 0; Octets = 0
}
$journal = New-Object System.Collections.Generic.List[object]

function Write-Etape { param([string]$m) Write-Host "`n=== $m" -ForegroundColor Cyan }
function Write-Ok    { param([string]$m) Write-Host "  [OK]  $m" -ForegroundColor Green }
function Write-Info2 { param([string]$m) Write-Host "  [..]  $m" -ForegroundColor DarkGray }
function Write-Warn2 { param([string]$m) Write-Host "  [!]   $m" -ForegroundColor Yellow }
function Write-Err2  { param([string]$m) Write-Host "  [KO]  $m" -ForegroundColor Red }

function Add-Journal {
    param([string]$Niveau, [string]$Etape, [string]$Message,
          [string]$MessageId = '', [string]$WebLink = '', [string]$Fichier = '')
    $journal.Add([pscustomobject]@{
        Horodatage = (Get-Date).ToString('s')
        Niveau = $Niveau; Etape = $Etape; Message = $Message
        MessageId = $MessageId; WebLink = $WebLink; Fichier = $Fichier
    })
    if ($Niveau -eq 'Erreur') { $stats.Erreurs++ }
}

# ══════════════════════════════════════════════════════════════ Outils

<# Appel Graph avec gestion du throttling 429 : Graph plafonne à ~10 000 requêtes
   par 10 minutes et par boîte. On respecte Retry-After plutôt que d'échouer. #>
function Invoke-GraphAvecReprise {
    param([string]$Uri, [string]$Method = 'GET', [int]$MaxTentatives = 5)

    for ($t = 1; $t -le $MaxTentatives; $t++) {
        try {
            return Invoke-MgGraphRequest -Method $Method -Uri $Uri -OutputType PSObject -ErrorAction Stop
        }
        catch {
            $code = $null
            try { $code = $_.Exception.Response.StatusCode.value__ } catch { }

            if ($code -eq 429 -or $code -eq 503 -or $code -eq 504) {
                $attente = 5 * [math]::Pow(2, $t - 1)
                try {
                    $ra = $_.Exception.Response.Headers.GetValues('Retry-After') | Select-Object -First 1
                    if ($ra) { $attente = [int]$ra }
                } catch { }
                Write-Warn2 "throttling ($code) — pause $attente s (tentative $t/$MaxTentatives)"
                Start-Sleep -Seconds $attente
                continue
            }
            throw
        }
    }
    throw "Graph : $MaxTentatives tentatives épuisées sur $Uri"
}

function Get-Sha256 {
    param([byte[]]$Octets)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { return [System.BitConverter]::ToString($sha.ComputeHash($Octets)).Replace('-','').ToLowerInvariant() }
    finally { $sha.Dispose() }
}

<# Contrôle de cohérence entre l'extension annoncée et la signature binaire réelle.
   Un PDF tronqué par un antivirus ou renommé garde son extension : seule la
   signature le trahit. #>
function Test-SignatureFichier {
    param([byte[]]$Octets, [string]$Extension)

    if ($Octets.Length -lt 8) { return $false }
    $tete = ($Octets[0..7] | ForEach-Object { $_.ToString('X2') }) -join ''

    switch ($Extension.ToLowerInvariant()) {
        'pdf'  { return $tete.StartsWith('25504446') }                    # %PDF
        'png'  { return $tete.StartsWith('89504E470D0A1A0A') }
        'jpg'  { return $tete.StartsWith('FFD8FF') }
        'jpeg' { return $tete.StartsWith('FFD8FF') }
        'tiff' { return $tete.StartsWith('49492A00') -or $tete.StartsWith('4D4D002A') }
        'zip'  { return $tete.StartsWith('504B') }
        'docx' { return $tete.StartsWith('504B') }
        'xlsx' { return $tete.StartsWith('504B') }
        'doc'  { return $tete.StartsWith('D0CF11E0') }
        'xls'  { return $tete.StartsWith('D0CF11E0') }
        default { return $true }        # txt, csv, eml, xml : pas de signature fiable
    }
}

function ConvertTo-NomSur {
    param([string]$Nom, [int]$Max = 128)
    $s = $Nom
    foreach ($c in '"','*',':','<','>','?','/','\','|','#','%','&','{','}','~') {
        $s = $s.Replace($c, '-')
    }
    $s = ($s -replace '\s+', ' ').Trim(' ', '.')
    if ($s.Length -gt $Max) {
        $ext = [System.IO.Path]::GetExtension($s)
        $s = $s.Substring(0, $Max - $ext.Length) + $ext
    }
    if ([string]::IsNullOrWhiteSpace($s)) { $s = "sans-nom" }
    return $s
}

function ConvertFrom-HtmlEnTexte {
    param([string]$Html)
    if (-not $Html) { return '' }
    $t = $Html -replace '(?is)<(script|style)[^>]*>.*?</\1>', ''
    $t = $t -replace '(?i)<br\s*/?>', "`n"
    $t = $t -replace '(?i)</p>', "`n`n"
    $t = $t -replace '<[^>]+>', ''
    $t = [System.Net.WebUtility]::HtmlDecode($t)
    $t = $t -replace '[ \t]+', ' '
    $t = $t -replace '(\r?\n){3,}', "`n`n"
    return $t.Trim()
}

# ══════════════════════════════════════════════════════════════ Extraction OCR

function Get-TexteDocument {
    param([byte[]]$Octets, [string]$Extension)

    $vide = [pscustomobject]@{ Texte = ''; NbPages = 0; OcrApplique = $false; Ok = $false }
    if (-not $AvecOCR -or -not $UrlDocIntelligence) { return $vide }
    if ($Extension -notin @('pdf','png','jpg','jpeg','tiff','bmp')) { return $vide }

    try {
        $uri = "$($UrlDocIntelligence.TrimEnd('/'))/documentintelligence/documentModels/prebuilt-read:analyze?api-version=2024-11-30"
        $reponse = Invoke-WebRequest -Method Post -Uri $uri -Body $Octets `
                    -Headers @{ 'Ocp-Apim-Subscription-Key' = $CleDocIntelligence } `
                    -ContentType 'application/octet-stream' -ErrorAction Stop

        $operation = $reponse.Headers['Operation-Location']
        if ($operation -is [array]) { $operation = $operation[0] }
        if (-not $operation) { return $vide }

        # Boucle bornée : un document de 300 pages peut prendre plusieurs minutes,
        # mais on ne boucle jamais sans plafond.
        for ($i = 0; $i -lt 40; $i++) {
            Start-Sleep -Seconds 3
            $etat = Invoke-RestMethod -Method Get -Uri $operation `
                        -Headers @{ 'Ocp-Apim-Subscription-Key' = $CleDocIntelligence }
            if ($etat.status -eq 'succeeded') {
                $texte = $etat.analyzeResult.content
                if ($texte.Length -gt 250000) { $texte = $texte.Substring(0, 250000) }
                $nbPages = @($etat.analyzeResult.pages).Count
                # Peu de mots pour beaucoup de pages ⇒ le texte vient de l'OCR,
                # pas d'une couche texte native : l'information sert à qualifier
                # la fiabilité du contenu indexé.
                $nbMots = @($etat.analyzeResult.pages | ForEach-Object { $_.words }).Count
                return [pscustomobject]@{
                    Texte       = $texte
                    NbPages     = $nbPages
                    OcrApplique = ($nbPages -gt 0 -and $nbMots / [math]::Max($nbPages,1) -lt 400)
                    Ok          = $true
                }
            }
            if ($etat.status -eq 'failed') { return $vide }
        }
        return $vide
    }
    catch {
        Add-Journal -Niveau 'Avertissement' -Etape 'Extraction' -Message $_.Exception.Message
        return $vide
    }
}

function Get-ChampsFacture {
    param([byte[]]$Octets)

    $vide = [pscustomobject]@{ Numero=''; Fournisseur=''; HT=0.0; TVA=0.0; TTC=0.0
                               Devise=''; DateFacture=$null; DateEcheance=$null; Confiance=0.0 }
    if (-not $AvecOCR -or -not $UrlDocIntelligence) { return $vide }

    try {
        $uri = "$($UrlDocIntelligence.TrimEnd('/'))/documentintelligence/documentModels/prebuilt-invoice:analyze?api-version=2024-11-30"
        $reponse = Invoke-WebRequest -Method Post -Uri $uri -Body $Octets `
                    -Headers @{ 'Ocp-Apim-Subscription-Key' = $CleDocIntelligence } `
                    -ContentType 'application/octet-stream' -ErrorAction Stop
        $operation = $reponse.Headers['Operation-Location']
        if ($operation -is [array]) { $operation = $operation[0] }

        for ($i = 0; $i -lt 40; $i++) {
            Start-Sleep -Seconds 3
            $etat = Invoke-RestMethod -Method Get -Uri $operation `
                        -Headers @{ 'Ocp-Apim-Subscription-Key' = $CleDocIntelligence }
            if ($etat.status -eq 'failed')    { return $vide }
            if ($etat.status -ne 'succeeded') { continue }

            $doc = $etat.analyzeResult.documents | Select-Object -First 1
            if (-not $doc) { return $vide }
            $f = $doc.fields

            # Confiances collectées sur les seuls champs effectivement lus.
            $confiances = @()
            foreach ($nom in 'InvoiceId','VendorName','SubTotal','TotalTax','InvoiceTotal','InvoiceDate','DueDate') {
                $champ = $f.PSObject.Properties[$nom]
                if ($champ -and $champ.Value -and $null -ne $champ.Value.confidence) {
                    $confiances += [double]$champ.Value.confidence
                }
            }

            $devise = ''
            $ttc = 0.0; $ht = 0.0; $tva = 0.0
            if ($f.InvoiceTotal -and $f.InvoiceTotal.valueCurrency) {
                $ttc    = [double]$f.InvoiceTotal.valueCurrency.amount
                $devise = [string]$f.InvoiceTotal.valueCurrency.currencyCode
            }
            if ($f.SubTotal -and $f.SubTotal.valueCurrency) { $ht  = [double]$f.SubTotal.valueCurrency.amount }
            if ($f.TotalTax -and $f.TotalTax.valueCurrency) { $tva = [double]$f.TotalTax.valueCurrency.amount }

            return [pscustomobject]@{
                Numero       = if ($f.InvoiceId)  { [string]$f.InvoiceId.valueString }  else { '' }
                Fournisseur  = if ($f.VendorName) { [string]$f.VendorName.valueString } else { '' }
                HT           = $ht
                TVA          = $tva
                TTC          = $ttc
                Devise       = $devise
                DateFacture  = if ($f.InvoiceDate) { $f.InvoiceDate.valueDate } else { $null }
                DateEcheance = if ($f.DueDate)     { $f.DueDate.valueDate }     else { $null }
                # On retient la confiance MINIMALE : c'est le champ le plus douteux
                # qui détermine si le document doit être vérifié à l'œil.
                Confiance    = if ($confiances.Count) { ($confiances | Measure-Object -Minimum).Minimum } else { 0.0 }
            }
        }
        return $vide
    }
    catch { return $vide }
}

# ══════════════════════════════════════════════════════════════ Indexation

function Push-VersIndex {
    param([hashtable]$Document)

    if (-not $AvecIndexation -or -not $UrlAzureSearch) { return $false }
    try {
        $corps = @{ value = @( $Document + @{ '@search.action' = 'mergeOrUpload' } ) } |
                 ConvertTo-Json -Depth 6 -Compress
        Invoke-RestMethod -Method Post `
            -Uri "$($UrlAzureSearch.TrimEnd('/'))/indexes/$NomIndex/docs/index?api-version=2024-07-01" `
            -Headers @{ 'api-key' = $CleAzureSearch } `
            -ContentType 'application/json; charset=utf-8' -Body $corps | Out-Null
        $stats.Indexes++
        return $true
    }
    catch {
        Add-Journal -Niveau 'Avertissement' -Etape 'Indexation' -Message $_.Exception.Message `
                    -Fichier $Document.nomFichier
        return $false
    }
}

# ══════════════════════════════════════════════════════════════ Référentiels

Write-Etape "Connexions"
Connect-MgGraph -Scopes 'Mail.Read', 'User.Read' -NoWelcome
Write-Ok "Microsoft Graph"
Connect-PnPOnline -Url $SiteUrl -Interactive
Write-Ok "SharePoint $SiteUrl"

Write-Etape "Chargement des référentiels"
$clients = @(Get-PnPListItem -List 'Clients' -PageSize 500 | ForEach-Object {
    [pscustomobject]@{
        Nom      = $_['Title']
        Domaines = @(($_['CliDomaines'] -split "`r?`n") | Where-Object { $_ } | ForEach-Object { $_.Trim().ToLowerInvariant() })
        Emails   = @(($_['CliEmails']   -split "`r?`n") | Where-Object { $_ } | ForEach-Object { $_.Trim().ToLowerInvariant() })
        Actif    = [bool]$_['CliActif']
    }
} | Where-Object { $_.Actif })
Write-Ok "$($clients.Count) client(s) actif(s)"

if ($clients.Count -eq 0) {
    Write-Warn2 "Référentiel Clients vide : TOUS les documents iront dans _NON CLASSE."
    Write-Warn2 "Alimentez la liste Clients avant l'import réel (docs/09 §9.6)."
}

$regles = @(Get-PnPListItem -List 'ReglesClassification' -PageSize 500 | ForEach-Object {
    [pscustomobject]@{
        Champ    = $_['RegChampCible']
        Motifs   = @(($_['RegMotsCles'] -split "`r?`n") | Where-Object { $_ } | ForEach-Object { $_.Trim().ToLowerInvariant() })
        Type     = $_['RegTypeDocument']
        Priorite = [int]$_['RegPriorite']
        Actif    = [bool]$_['RegActif']
    }
} | Where-Object { $_.Actif } | Sort-Object Priorite)
Write-Ok "$($regles.Count) règle(s) de classification"

function Resolve-Client {
    param([string]$Email, [string]$Objet)
    $e = $Email.ToLowerInvariant()
    $d = if ($e -match '@(.+)$') { $Matches[1] } else { '' }

    # Ordre volontaire : adresse exacte, puis domaine, puis libellé dans l'objet.
    # Un domaine générique (orange.fr) sert douze clients : l'adresse exacte doit
    # toujours l'emporter.
    $c = $clients | Where-Object { $_.Emails -contains $e } | Select-Object -First 1
    if ($c) { return $c.Nom }
    if ($d) {
        $c = $clients | Where-Object { $_.Domaines -contains $d } | Select-Object -First 1
        if ($c) { return $c.Nom }
    }
    $o = $Objet.ToLowerInvariant()
    $c = $clients | Where-Object { $_.Nom -and $o.Contains($_.Nom.ToLowerInvariant()) } | Select-Object -First 1
    if ($c) { return $c.Nom }
    return '_NON CLASSE'
}

function Resolve-TypeDocument {
    param([string]$Objet, [string]$Email, [string]$NomFichier, [string]$Texte)
    foreach ($r in $regles) {
        $cible = switch ($r.Champ) {
            'Objet'          { $Objet }
            'Expéditeur'     { $Email }
            'Nom de fichier' { $NomFichier }
            'Texte extrait'  { $Texte }
            default          { '' }
        }
        if (-not $cible) { continue }
        $c = $cible.ToLowerInvariant()
        foreach ($m in $r.Motifs) { if ($c.Contains($m)) { return $r.Type } }
    }
    return 'Non déterminé'
}

# ══════════════════════════════════════════════════════════════ Campagne

$campagneItemId = $null

if ($Reprendre) {
    if (-not $CampagneId) { throw "-Reprendre exige -CampagneId." }
    $item = @(Get-PnPListItem -List 'ImportsHistoriques' `
        -Query "<View><Query><Where><Eq><FieldRef Name='Title'/><Value Type='Text'>$CampagneId</Value></Eq></Where></Query></View>") |
        Select-Object -First 1
    if (-not $item) { throw "Campagne $CampagneId introuvable." }
    if ($item['ImpCurseur']) {
        $Depuis = [datetime]$item['ImpCurseur']
        Write-Ok "reprise à partir du curseur : $($Depuis.ToString('s'))"
    }
    $campagneItemId = $item.Id
}
else {
    $CampagneId = "IMP-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
    if (-not $ModeSimulation) {
        $item = Add-PnPListItem -List 'ImportsHistoriques' -Values @{
            Title = $CampagneId; ImpDateDebut = $Depuis; ImpDateFin = $Jusqua
            ImpDossier = $Dossier; ImpStatut = 'En cours'
        }
        $campagneItemId = $item.Id
    }
}

Write-Host @"

┌──────────────────────────────────────────────────────────────┐
│  DocFlow Compta — Import de l'historique Outlook             │
├──────────────────────────────────────────────────────────────┤
│  Campagne ...... $CampagneId
│  Boîte ......... $Mailbox
│  Dossier ....... $Dossier$(if($Recursif){' (récursif)'})
│  Période ....... $($Depuis.ToString('yyyy-MM-dd')) → $($Jusqua.ToString('yyyy-MM-dd'))
│  Extensions .... $($Extensions -join ', ')
│  OCR ........... $(if($AvecOCR){'activé'}else{'désactivé'})
│  Indexation .... $(if($AvecIndexation){'activée'}else{'désactivée'})
│  MODE .......... $(if($ModeSimulation){'SIMULATION — aucune écriture'}else{'RÉEL'})
└──────────────────────────────────────────────────────────────┘
"@ -ForegroundColor $(if ($ModeSimulation) { 'Yellow' } else { 'Cyan' })

# ══════════════════════════════════════════════════════════════ Dossier source

Write-Etape "Résolution du dossier Outlook"
$dossierId = $Dossier
if ($Dossier -notmatch '^[A-Za-z0-9_\-=]{50,}$' -and $Dossier -ne 'Inbox') {
    $tous = (Invoke-GraphAvecReprise -Uri "/v1.0/users/$Mailbox/mailFolders?`$top=100").value
    $trouve = $tous | Where-Object { $_.displayName -eq $Dossier } | Select-Object -First 1
    if (-not $trouve) { throw "Dossier « $Dossier » introuvable dans $Mailbox." }
    $dossierId = $trouve.id
}
Write-Ok "dossier résolu"

# ══════════════════════════════════════════════════════════════ Boucle principale

Write-Etape "Lecture des messages"

$champs = 'id,internetMessageId,subject,from,toRecipients,ccRecipients,receivedDateTime,hasAttachments,body,webLink,parentFolderId'
$filtre = "receivedDateTime ge $($Depuis.ToString('yyyy-MM-ddT00:00:00Z')) and receivedDateTime le $($Jusqua.ToString('yyyy-MM-ddT23:59:59Z'))"
if (-not $SansPieceJointe) { $filtre += " and hasAttachments eq true" }

$uri = "/v1.0/users/$Mailbox/mailFolders/$dossierId/messages" +
       "?`$filter=$([uri]::EscapeDataString($filtre))" +
       "&`$select=$champs&`$orderby=receivedDateTime asc&`$top=100"

$chrono = [System.Diagnostics.Stopwatch]::StartNew()
$depuisDernierPoint = 0

while ($uri) {

    $page = Invoke-GraphAvecReprise -Uri $uri

    foreach ($mail in $page.value) {

        $stats.MailsLus++
        $expediteur = ''
        $expNom     = ''
        if ($mail.from -and $mail.from.emailAddress) {
            $expediteur = [string]$mail.from.emailAddress.address
            $expNom     = [string]$mail.from.emailAddress.name
        }
        $objet = [string]$mail.subject
        $recu  = [datetime]$mail.receivedDateTime

        if ($ExpediteurContient -and $expediteur -notlike "*$ExpediteurContient*") {
            $stats.MailsIgnores++; continue
        }

        # Anti-rejeu : le message a-t-il déjà produit des documents ?
        if (-not $ModeSimulation) {
            $dejaVu = @(Get-PnPListItem -List $Bibliotheque -PageSize 1 -Query @"
<View><Query><Where><Eq><FieldRef Name='MailInternetMessageId'/>
<Value Type='Text'>$([System.Security.SecurityElement]::Escape($mail.internetMessageId))</Value>
</Eq></Where></Query><RowLimit>1</RowLimit></View>
"@)
            if ($dejaVu.Count -gt 0) { $stats.MailsIgnores++; continue }
        }

        $clientNom = Resolve-Client -Email $expediteur -Objet $objet
        $annee     = $recu.Year
        $destinataires = @(
            @($mail.toRecipients | ForEach-Object { $_.emailAddress.address })
            @($mail.ccRecipients | ForEach-Object { $_.emailAddress.address })
        ) -join '; '

        # ── Corps du mail ────────────────────────────────────────────────
        $corpsTexte = ConvertFrom-HtmlEnTexte -Html ([string]$mail.body.content)
        if ($corpsTexte.Length -gt 200) {
            $stats.CorpsArchives++
            if (-not $ModeSimulation) {
                try {
                    $nomCorps = ConvertTo-NomSur "$($recu.ToString('yyyy-MM-dd'))_$clientNom`_Mail_$objet.txt"
                    $octets   = [System.Text.Encoding]::UTF8.GetBytes($corpsTexte)
                    $flux     = New-Object System.IO.MemoryStream(,$octets)
                    $dossierCible = "$Bibliotheque/_CORPS DE MAIL/$annee"
                    Resolve-PnPFolder -SiteRelativePath $dossierCible | Out-Null
                    Add-PnPFile -FileName $nomCorps -Folder $dossierCible -Stream $flux -Values @{
                        Title                 = $objet
                        DocHash               = Get-Sha256 -Octets $octets
                        DocExtension          = 'txt'
                        DocTailleOctets       = $octets.Length
                        DocSourceImport       = 'Import historique'
                        DocDateCapture        = (Get-Date)
                        DocAnnee              = $annee
                        DocClientTexte        = $clientNom
                        DocTypeDocument       = 'Corps de mail'
                        DocStatutTraitement   = 'À vérifier'
                        DocIndexEtat          = 'En attente'
                        MailInternetMessageId = [string]$mail.internetMessageId
                        MailExpediteurAdresse = $expediteur
                        MailExpediteurNom     = $expNom
                        MailDestinataires     = $destinataires
                        MailObjet             = $objet
                        MailDateReception     = $recu
                        MailCorpsTexte        = $corpsTexte.Substring(0, [math]::Min(30000, $corpsTexte.Length))
                        MailWebLink           = [string]$mail.webLink
                        DocDatePurge          = $recu.AddYears(3)
                    } | Out-Null
                }
                catch {
                    Add-Journal -Niveau 'Erreur' -Etape 'Corps de mail' -Message $_.Exception.Message `
                                -MessageId $mail.internetMessageId -WebLink $mail.webLink
                }
            }
        }

        # ── Pièces jointes ───────────────────────────────────────────────
        if (-not $mail.hasAttachments) { continue }

        $pjs = @((Invoke-GraphAvecReprise -Uri "/v1.0/users/$Mailbox/messages/$($mail.id)/attachments").value)

        foreach ($pj in $pjs) {

            $stats.PjVues++

            if ($pj.'@odata.type' -ne '#microsoft.graph.fileAttachment') { $stats.PjInline++; continue }
            if ($pj.isInline -or $pj.name -match '^image0\d{2}\.') { $stats.PjInline++; continue }

            $ext = ([System.IO.Path]::GetExtension($pj.name)).TrimStart('.').ToLowerInvariant()
            if ($ext -notin $Extensions) {
                $stats.PjExtension++
                Add-Journal -Niveau 'Info' -Etape 'Contrôle' -Message "Extension écartée : .$ext" `
                            -MessageId $mail.internetMessageId -Fichier $pj.name
                continue
            }

            $octets = [System.Convert]::FromBase64String($pj.contentBytes)
            $stats.Octets += $octets.Length

            # Contrôles de validité
            $motifRejet = $null
            if     ($octets.Length -lt 1024)                          { $motifRejet = 'Fichier vide ou tronqué' }
            elseif ($octets.Length -gt $TailleMaxMo * 1MB)            { $motifRejet = "Fichier > $TailleMaxMo Mo" }
            elseif (-not (Test-SignatureFichier $octets $ext))        { $motifRejet = 'Signature binaire incohérente (fichier corrompu ou extension mensongère)' }

            if ($motifRejet) {
                $stats.PjQuarantaine++
                Add-Journal -Niveau 'Erreur' -Etape 'Contrôle' -Message $motifRejet `
                            -MessageId $mail.internetMessageId -WebLink $mail.webLink -Fichier $pj.name
                if (-not $ModeSimulation) {
                    try {
                        Resolve-PnPFolder -SiteRelativePath "$Bibliotheque/_QUARANTAINE" | Out-Null
                        $flux = New-Object System.IO.MemoryStream(,$octets)
                        Add-PnPFile -FileName (ConvertTo-NomSur "$($recu.ToString('yyyy-MM-dd'))_$($pj.name)") `
                                    -Folder "$Bibliotheque/_QUARANTAINE" -Stream $flux -Values @{
                            DocStatutTraitement   = 'Quarantaine'
                            MailInternetMessageId = [string]$mail.internetMessageId
                            MailWebLink           = [string]$mail.webLink
                            MailExpediteurAdresse = $expediteur
                            MailObjet             = $objet
                            DocSourceImport       = 'Import historique'
                        } | Out-Null
                    } catch { }
                }
                continue
            }

            # Déduplication
            $hash = Get-Sha256 -Octets $octets
            if (-not $ModeSimulation) {
                $doublon = @(Get-PnPListItem -List $Bibliotheque -PageSize 1 -Query @"
<View><Query><Where><Eq><FieldRef Name='DocHash'/><Value Type='Text'>$hash</Value></Eq></Where></Query><RowLimit>1</RowLimit></View>
"@)
                if ($doublon.Count -gt 0) {
                    $stats.PjDoublons++
                    Add-Journal -Niveau 'Info' -Etape 'Déduplication' -Message 'Doublon exact' `
                                -MessageId $mail.internetMessageId -Fichier $pj.name
                    continue
                }
            }

            if ($ModeSimulation) { $stats.PjImportees++; continue }

            # Extraction de texte
            $extraction = Get-TexteDocument -Octets $octets -Extension $ext
            $stats.Pages += $extraction.NbPages

            $type = Resolve-TypeDocument -Objet $objet -Email $expediteur `
                                         -NomFichier $pj.name -Texte $extraction.Texte

            $facture = if ($type -like 'Facture*') { Get-ChampsFacture -Octets $octets }
                       else { $null }

            # Écriture SharePoint
            try {
                $dossierCible = "$Bibliotheque/$annee/$(ConvertTo-NomSur $clientNom 60)/$(ConvertTo-NomSur $type 60)"
                Resolve-PnPFolder -SiteRelativePath $dossierCible | Out-Null

                $nomFinal = ConvertTo-NomSur "$($recu.ToString('yyyy-MM-dd'))_$($clientNom -replace ' ','-')_$($type -replace ' ','-')_$($pj.name)"
                $flux     = New-Object System.IO.MemoryStream(,$octets)

                $valeurs = @{
                    Title                 = $objet
                    DocHash               = $hash
                    DocExtension          = $ext
                    DocTailleOctets       = $octets.Length
                    DocSourceImport       = 'Import historique'
                    DocDateCapture        = (Get-Date)
                    DocAnnee              = $annee
                    DocClientTexte        = $clientNom
                    DocTypeDocument       = $type
                    DocPeriode            = $recu.ToString('yyyy-MM')
                    DocStatutTraitement   = 'À vérifier'
                    DocConfidentialite    = if ($type -in @('Bulletin de paie','Note de frais')) { 'Sensible' } else { 'Standard' }
                    DocContientDCP        = ($type -in @('Bulletin de paie','Note de frais'))
                    MailInternetMessageId = [string]$mail.internetMessageId
                    MailExpediteurAdresse = $expediteur
                    MailExpediteurNom     = $expNom
                    MailDestinataires     = $destinataires
                    MailObjet             = $objet
                    MailDateReception     = $recu
                    MailWebLink           = [string]$mail.webLink
                    MailNbPiecesJointes   = $pjs.Count
                    MailDossier           = $Dossier
                    MailCorpsTexte        = $corpsTexte.Substring(0, [math]::Min(30000, $corpsTexte.Length))
                    DocTexteExtrait       = $extraction.Texte
                    DocOcrApplique        = $extraction.OcrApplique
                    DocNbPages            = $extraction.NbPages
                    DocIndexEtat          = 'En attente'
                    DocDatePurge          = $recu.AddYears(10)
                }
                if ($facture) {
                    $valeurs['FactNumero']       = $facture.Numero
                    $valeurs['FactFournisseur']  = $facture.Fournisseur
                    $valeurs['FactMontantHT']    = $facture.HT
                    $valeurs['FactMontantTVA']   = $facture.TVA
                    $valeurs['FactMontantTTC']   = $facture.TTC
                    $valeurs['FactDevise']       = $facture.Devise
                    $valeurs['FactConfiance']    = $facture.Confiance
                    if ($facture.DateFacture)  { $valeurs['FactDateFacture']  = [datetime]$facture.DateFacture }
                    if ($facture.DateEcheance) { $valeurs['FactDateEcheance'] = [datetime]$facture.DateEcheance }
                }

                $fichier = Add-PnPFile -FileName $nomFinal -Folder $dossierCible -Stream $flux -Values $valeurs
                $stats.PjImportees++

                # Indexation — après le stockage : une indexation ratée se rattrape,
                # une capture ratée ne se rattrape pas.
                $indexOk = Push-VersIndex -Document @{
                    id                = $hash
                    nomFichier        = $nomFinal
                    contenu           = $extraction.Texte
                    mailObjet         = $objet
                    mailCorps         = $corpsTexte
                    expediteurAdresse = $expediteur
                    expediteurNom     = $expNom
                    client            = $clientNom
                    typeDocument      = $type
                    extension         = $ext
                    annee             = $annee
                    dateReception     = $recu.ToString('o')
                    montantTTC        = if ($facture) { [double]$facture.TTC } else { 0.0 }
                    numeroFacture     = if ($facture) { [string]$facture.Numero } else { '' }
                    tailleOctets      = $octets.Length
                    confidentialite   = $valeurs['DocConfidentialite']
                    sharePointUrl     = "$($SiteUrl.TrimEnd('/'))/$dossierCible/$nomFinal"
                    itemId            = [string]$fichier.ListItemAllFields.Id
                    mailWebLink       = [string]$mail.webLink
                }
                if ($indexOk) {
                    Set-PnPListItem -List $Bibliotheque -Identity $fichier.ListItemAllFields.Id `
                        -Values @{ DocIndexEtat = 'Indexé'; DocIndexDate = (Get-Date) } | Out-Null
                }

                Write-Info2 "$nomFinal  →  $annee/$clientNom/$type"
            }
            catch {
                Add-Journal -Niveau 'Erreur' -Etape 'Stockage' -Message $_.Exception.Message `
                            -MessageId $mail.internetMessageId -WebLink $mail.webLink -Fichier $pj.name
                Write-Err2 "$($pj.name) : $($_.Exception.Message)"
            }
        }

        # Point de reprise
        $depuisDernierPoint++
        if ($depuisDernierPoint -ge $Lot) {
            $depuisDernierPoint = 0
            if (-not $ModeSimulation -and $campagneItemId) {
                Set-PnPListItem -List 'ImportsHistoriques' -Identity $campagneItemId -Values @{
                    ImpCurseur    = $recu.ToString('o')
                    ImpNbMailsLus = $stats.MailsLus
                    ImpNbFichiers = $stats.PjImportees
                    ImpNbDoublons = $stats.PjDoublons
                    ImpNbErreurs  = $stats.Erreurs
                } | Out-Null
            }
            Write-Host ("  … {0} mails, {1} fichiers, {2} erreurs — {3:hh\:mm\:ss}" -f `
                        $stats.MailsLus, $stats.PjImportees, $stats.Erreurs, $chrono.Elapsed) -ForegroundColor DarkCyan
            Start-Sleep -Milliseconds 200      # respiration entre lots (throttling Graph)
        }
    }

    $uri = if ($page.PSObject.Properties.Name -contains '@odata.nextLink') { $page.'@odata.nextLink' } else { $null }
}

$chrono.Stop()

# ══════════════════════════════════════════════════════════════ Clôture

if (-not $ModeSimulation -and $campagneItemId) {
    Set-PnPListItem -List 'ImportsHistoriques' -Identity $campagneItemId -Values @{
        ImpStatut     = 'Terminé'
        ImpNbMailsLus = $stats.MailsLus
        ImpNbFichiers = $stats.PjImportees
        ImpNbDoublons = $stats.PjDoublons
        ImpNbErreurs  = $stats.Erreurs
    } | Out-Null
}

# Journal CSV déposé dans SharePoint pour être consultable depuis l'application
$csvLocal = Join-Path ([System.IO.Path]::GetTempPath()) "$CampagneId.csv"
$journal | Export-Csv -Path $csvLocal -NoTypeInformation -Encoding UTF8
if (-not $ModeSimulation) {
    try {
        Resolve-PnPFolder -SiteRelativePath "$Bibliotheque/_LOGS" | Out-Null
        Add-PnPFile -Path $csvLocal -Folder "$Bibliotheque/_LOGS" | Out-Null
    } catch { Write-Warn2 "journal non déposé dans SharePoint : $($_.Exception.Message)" }
}

Write-Host @"

════════════════════════════════════════════════════════════════
  $(if ($ModeSimulation) { 'SIMULATION' } else { 'IMPORT' }) — $CampagneId
────────────────────────────────────────────────────────────────
  Durée ........................ $($chrono.Elapsed.ToString('hh\:mm\:ss'))

  Mails lus .................... $($stats.MailsLus)
  Mails déjà traités / filtrés .. $($stats.MailsIgnores)
  Corps de mail archivés ....... $($stats.CorpsArchives)

  Pièces jointes vues .......... $($stats.PjVues)
    → importées ................ $($stats.PjImportees)
    → doublons ................. $($stats.PjDoublons)
    → inline écartées .......... $($stats.PjInline)
    → extension écartée ........ $($stats.PjExtension)
    → quarantaine .............. $($stats.PjQuarantaine)

  Documents indexés ............ $($stats.Indexes)
  Pages océrisées .............. $($stats.Pages)
  Volume transféré ............. $([math]::Round($stats.Octets / 1GB, 2)) Go
  Erreurs ...................... $($stats.Erreurs)

  Journal : $csvLocal
$(if (-not $ModeSimulation) { "            + $Bibliotheque/_LOGS/$CampagneId.csv" })
════════════════════════════════════════════════════════════════
"@ -ForegroundColor $(if ($stats.Erreurs -gt 0) { 'Yellow' } else { 'Green' })

if ($stats.Erreurs -gt 0) {
    Write-Host "`n  Erreurs à traiter (lien vers le mail d'origine dans le CSV) :" -ForegroundColor Yellow
    $journal | Where-Object Niveau -eq 'Erreur' | Select-Object -First 15 |
        Format-Table Etape, Fichier, Message -AutoSize
}

if ($ModeSimulation) {
    Write-Host "  Aucune écriture n'a été effectuée. Relancez sans -ModeSimulation pour importer.`n" -ForegroundColor Yellow
}

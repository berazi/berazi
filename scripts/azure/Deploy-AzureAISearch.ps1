<#
.SYNOPSIS
    Crée (ou met à jour) l'index Azure AI Search de DocFlow Compta.

.DESCRIPTION
    Déploie azure-search/index.json sur le service indiqué, avec son profil de
    score, son suggester et sa configuration sémantique.

    Azure AI Search n'accepte pas la modification du type ni des attributs d'un
    champ existant. Toute évolution du schéma passe donc par -Recreer, qui
    supprime l'index et le recrée vide — les documents doivent ensuite être
    repoussés (scripts/azure/Reindex-Complet.ps1). C'est une contrainte du
    produit, pas un choix : mieux vaut la connaître avant la première mise en
    production que la découvrir en la subissant.

.EXAMPLE
    ./Deploy-AzureAISearch.ps1 -ServiceName docflow-compta -ResourceGroup rg-docflow

.EXAMPLE
    ./Deploy-AzureAISearch.ps1 -ServiceName docflow-compta -ResourceGroup rg-docflow -Recreer
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][string] $ServiceName,
    [string] $ResourceGroup,
    [string] $Region      = 'francecentral',
    [string] $AdminKey,
    [string] $NomIndex    = 'documents-compta',
    [string] $CheminIndex = (Join-Path $PSScriptRoot '../../azure-search/index.json'),
    [switch] $CreerService,
    [switch] $Recreer,
    [switch] $DeployerVariantePull
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$ApiVersion = '2024-07-01'
$BaseUrl    = "https://$ServiceName.search.windows.net"

function Write-Etape { param([string]$m) Write-Host "`n=== $m" -ForegroundColor Cyan }
function Write-Ok    { param([string]$m) Write-Host "  [OK]  $m" -ForegroundColor Green }
function Write-Warn2 { param([string]$m) Write-Host "  [!]   $m" -ForegroundColor Yellow }

# ─────────────────────────────────────────── Création du service (optionnelle)

if ($CreerService) {
    Write-Etape "Création du service Azure AI Search"
    if (-not $ResourceGroup) { throw "-ResourceGroup est requis avec -CreerService." }
    if (-not (Get-Command az -ErrorAction SilentlyContinue)) { throw "Azure CLI (az) introuvable." }

    if ($PSCmdlet.ShouldProcess($ServiceName, "Créer le service")) {
        az search service create `
            --name $ServiceName `
            --resource-group $ResourceGroup `
            --location $Region `
            --sku basic `
            --partition-count 1 `
            --replica-count 1 | Out-Null
        Write-Ok "service créé en $Region (niveau Basic)"
    }
}

# ─────────────────────────────────────────── Clé d'administration

if (-not $AdminKey) {
    if (-not $ResourceGroup) { throw "Fournir -AdminKey ou -ResourceGroup pour la récupérer." }
    Write-Etape "Récupération de la clé d'administration"
    $AdminKey = (az search admin-key show --service-name $ServiceName `
                    --resource-group $ResourceGroup --query primaryKey -o tsv)
    if (-not $AdminKey) { throw "Clé d'administration non récupérée." }
    Write-Ok "clé récupérée"
    Write-Warn2 "En production, préférez l'identité managée + RBAC aux clés d'API (docs/06 §6.2)."
}

$entetes = @{ 'api-key' = $AdminKey; 'Content-Type' = 'application/json; charset=utf-8' }

# ─────────────────────────────────────────── Index

Write-Etape "Index « $NomIndex »"

if (-not (Test-Path $CheminIndex)) { throw "Fichier introuvable : $CheminIndex" }
$definition = Get-Content $CheminIndex -Raw -Encoding UTF8
$json = $definition | ConvertFrom-Json
if ($json.name -ne $NomIndex) {
    Write-Warn2 "index.json déclare « $($json.name) » ; -NomIndex vaut « $NomIndex ». C'est index.json qui fait foi."
    $NomIndex = $json.name
}

$existe = $false
try {
    Invoke-RestMethod -Method Get -Uri "$BaseUrl/indexes/$NomIndex`?api-version=$ApiVersion" `
                      -Headers $entetes | Out-Null
    $existe = $true
} catch { }

if ($existe -and $Recreer) {
    if ($PSCmdlet.ShouldProcess($NomIndex, "SUPPRIMER puis recréer l'index")) {
        Write-Warn2 "Suppression de l'index — tous les documents indexés seront perdus."
        Write-Warn2 "Ils sont reconstructibles depuis SharePoint : ./Reindex-Complet.ps1"
        Invoke-RestMethod -Method Delete -Uri "$BaseUrl/indexes/$NomIndex`?api-version=$ApiVersion" `
                          -Headers $entetes | Out-Null
        Write-Ok "index supprimé"
        $existe = $false
        Start-Sleep -Seconds 3
    }
}

if ($PSCmdlet.ShouldProcess($NomIndex, $(if ($existe) { "Mettre à jour" } else { "Créer" }))) {
    try {
        Invoke-RestMethod -Method Put `
            -Uri "$BaseUrl/indexes/$NomIndex`?api-version=$ApiVersion" `
            -Headers $entetes `
            -Body ([System.Text.Encoding]::UTF8.GetBytes($definition)) | Out-Null
        Write-Ok $(if ($existe) { "index mis à jour" } else { "index créé" })
    }
    catch {
        $detail = ''
        try { $detail = ($_.ErrorDetails.Message | ConvertFrom-Json).error.message } catch { $detail = $_.Exception.Message }
        if ($detail -match 'cannot be changed|Existing field') {
            Write-Warn2 "Le schéma diverge de l'index existant sur un champ non modifiable."
            Write-Warn2 "Azure AI Search ne sait pas altérer un champ en place : relancez avec -Recreer,"
            Write-Warn2 "puis repoussez les documents avec ./Reindex-Complet.ps1."
        }
        throw $detail
    }
}

# ─────────────────────────────────────────── Contrôles

Write-Etape "Contrôles"

$idx = Invoke-RestMethod -Method Get -Uri "$BaseUrl/indexes/$NomIndex`?api-version=$ApiVersion" -Headers $entetes
Write-Ok "$($idx.fields.Count) champs"
Write-Ok "profils de score : $(($idx.scoringProfiles | ForEach-Object { $_.name }) -join ', ')"
Write-Ok "suggesters : $(($idx.suggesters | ForEach-Object { $_.name }) -join ', ')"
if ($idx.PSObject.Properties.Name -contains 'semantic' -and $idx.semantic) {
    Write-Ok "configuration sémantique : $(($idx.semantic.configurations | ForEach-Object { $_.name }) -join ', ')"
} else {
    Write-Warn2 "aucune configuration sémantique — le mode `queryType=semantic` sera refusé"
}

$stats = Invoke-RestMethod -Method Get -Uri "$BaseUrl/indexes/$NomIndex/stats?api-version=$ApiVersion" -Headers $entetes
Write-Ok "documents : $($stats.documentCount) — stockage : $([math]::Round($stats.storageSize / 1MB, 1)) Mo"

# Test bout-en-bout : on écrit un document témoin, on le cherche, on le supprime.
Write-Etape "Test fonctionnel"
$temoin = @{
    value = @(@{
        '@search.action' = 'mergeOrUpload'
        id            = 'test-deploiement-docflow'
        nomFichier    = 'temoin-deploiement.pdf'
        contenu       = 'Facture de test emise pour valider le deploiement de l index DocFlow Compta.'
        client        = '_TEST'
        typeDocument  = 'Non déterminé'
        extension     = 'pdf'
        annee         = (Get-Date).Year
        dateReception = (Get-Date).ToString('o')
    })
} | ConvertTo-Json -Depth 5

Invoke-RestMethod -Method Post -Uri "$BaseUrl/indexes/$NomIndex/docs/index?api-version=$ApiVersion" `
                  -Headers $entetes -Body ([System.Text.Encoding]::UTF8.GetBytes($temoin)) | Out-Null
Start-Sleep -Seconds 2

$chrono = [System.Diagnostics.Stopwatch]::StartNew()
$res = Invoke-RestMethod -Method Post -Uri "$BaseUrl/indexes/$NomIndex/docs/search?api-version=$ApiVersion" `
        -Headers $entetes -Body (@{
            search = 'deploiement'; searchMode = 'all'; top = 5; count = $true
        } | ConvertTo-Json)
$chrono.Stop()

if ($res.value.Count -gt 0) {
    Write-Ok "recherche opérationnelle — $($chrono.ElapsedMilliseconds) ms"
} else {
    Write-Warn2 "le document témoin n'a pas été retrouvé — vérifier le schéma"
}

Invoke-RestMethod -Method Post -Uri "$BaseUrl/indexes/$NomIndex/docs/index?api-version=$ApiVersion" `
    -Headers $entetes -Body (@{
        value = @(@{ '@search.action' = 'delete'; id = 'test-deploiement-docflow' })
    } | ConvertTo-Json -Depth 4) | Out-Null
Write-Ok "document témoin supprimé"

# ─────────────────────────────────────────── Variante pull

if ($DeployerVariantePull) {
    Write-Etape "Variante pull (annexe)"
    Write-Warn2 "Renseignez les valeurs <APP_ID>, <SECRET>, <TENANT_ID> et <AI_SERVICES_KEY> avant de déployer."
    foreach ($o in @(
        @{ F = 'datasource.json'; U = 'datasources' },
        @{ F = 'skillset.json';   U = 'skillsets'   },
        @{ F = 'indexer.json';    U = 'indexers'    }
    )) {
        $p = Join-Path $PSScriptRoot "../../azure-search/$($o.F)"
        $d = Get-Content $p -Raw -Encoding UTF8
        $n = ($d | ConvertFrom-Json).name
        Invoke-RestMethod -Method Put -Uri "$BaseUrl/$($o.U)/$n`?api-version=$ApiVersion" `
            -Headers $entetes -Body ([System.Text.Encoding]::UTF8.GetBytes($d)) | Out-Null
        Write-Ok "$($o.U)/$n"
    }
}

Write-Host @"

════════════════════════════════════════════════════════════════
  Index prêt : $BaseUrl/indexes/$NomIndex

  À faire ensuite
    1. Déposer la clé dans Key Vault (secret « search-key »)
       — ou basculer sur identité managée + RBAC (recommandé)
    2. Renseigner evDocFlow_UrlAzureSearch dans la solution
    3. Passer evDocFlow_ActiverAzureSearch à « true »
    4. Configurer le pare-feu IP du service
════════════════════════════════════════════════════════════════
"@ -ForegroundColor Cyan

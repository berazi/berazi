<#
.SYNOPSIS
    Cloisonne les accès du site DocFlow Compta et produit un rapport d'audit
    des permissions effectives.

.DESCRIPTION
    Applique le modèle décrit dans docs/06 :
      - propriétaire  : contrôle total
      - assistant     : niveau personnalisé « Contribuer sans suppression »
      - compte service: contribution
      - personne d'autre, aucun héritage résiduel, aucun partage externe

    Le mode -AuditSeulement n'écrit rien : il ne fait que produire le rapport.
    C'est ce rapport, comparé d'un trimestre à l'autre, qui constitue la preuve
    du cloisonnement — pas la capture d'écran d'un paramètre.

.EXAMPLE
    ./Set-Securite.ps1 -SiteUrl "https://moncabinet.sharepoint.com/sites/CabinetCompta" `
        -Proprietaire "moi@moncabinet.fr" -Assistant "assistant@moncabinet.fr"

.EXAMPLE
    ./Set-Securite.ps1 -SiteUrl "..." -AuditSeulement
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][string] $SiteUrl,
    [string] $Proprietaire,
    [string] $Assistant,
    [string] $CompteService,
    [string] $RapportPath = "./audit-permissions-$(Get-Date -Format 'yyyyMMdd-HHmm').csv",
    [switch] $AuditSeulement
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Write-Etape { param([string]$m) Write-Host "`n=== $m" -ForegroundColor Cyan }
function Write-Ok    { param([string]$m) Write-Host "  [OK]   $m" -ForegroundColor Green }
function Write-Warn2 { param([string]$m) Write-Host "  [!]    $m" -ForegroundColor Yellow }

$GrpProprietaires = "DocFlow Propriétaires"
$GrpContributeurs = "DocFlow Contributeurs"
$GrpService       = "DocFlow Service"
$NiveauRestreint  = "Contribuer sans suppression"

Connect-PnPOnline -Url $SiteUrl -Interactive
Write-Ok "connecté à $SiteUrl"

if (-not $AuditSeulement) {

    if (-not $Proprietaire) { throw "-Proprietaire est requis hors mode audit." }

    # ─────────────────────────────────── 1. Niveau d'autorisation personnalisé
    Write-Etape "Niveau d'autorisation « $NiveauRestreint »"

    $niveau = Get-PnPRoleDefinition | Where-Object { $_.Name -eq $NiveauRestreint }
    if ($niveau) {
        Write-Ok "déjà présent"
    } elseif ($PSCmdlet.ShouldProcess($NiveauRestreint, "Créer le niveau")) {
        # Copie de « Contribuer », privée des droits de suppression et de partage.
        # Une suppression accidentelle de pièce comptable est un incident de
        # conformité : le seul moyen fiable de l'éviter est de retirer le droit.
        Add-PnPRoleDefinition -RoleName $NiveauRestreint `
            -Clone (Get-PnPRoleDefinition -Identity "Contribute") `
            -Exclude DeleteListItems, DeleteVersions, ManagePermissions, `
                     CreateSSCSite, ManagePersonalViews, CreateAlerts `
            -Description "Lecture, ajout et modification. Suppression et partage interdits." | Out-Null
        Write-Ok "créé"
    }

    # ─────────────────────────────────── 2. Groupes SharePoint
    Write-Etape "Groupes"

    foreach ($g in @(
        @{ Nom = $GrpProprietaires; Role = "Full Control" },
        @{ Nom = $GrpContributeurs; Role = $NiveauRestreint },
        @{ Nom = $GrpService;       Role = "Contribute" }
    )) {
        $grp = Get-PnPGroup | Where-Object { $_.Title -eq $g.Nom }
        if (-not $grp) {
            $grp = New-PnPGroup -Title $g.Nom -Owner $Proprietaire `
                                -AllowMembersEditMembership:$false `
                                -AllowRequestToJoinLeave:$false `
                                -OnlyAllowMembersViewMembership:$true
            Write-Ok "groupe créé : $($g.Nom)"
        }
        Set-PnPGroupPermissions -Identity $g.Nom -AddRole $g.Role
        Write-Ok "$($g.Nom) → $($g.Role)"
    }

    # ─────────────────────────────────── 3. Membres
    Write-Etape "Membres"

    Add-PnPGroupMember -LoginName $Proprietaire -Group $GrpProprietaires -ErrorAction SilentlyContinue
    Write-Ok "propriétaire : $Proprietaire"

    if ($Assistant) {
        Add-PnPGroupMember -LoginName $Assistant -Group $GrpContributeurs -ErrorAction SilentlyContinue
        Write-Ok "assistant : $Assistant"
    }
    if ($CompteService) {
        Add-PnPGroupMember -LoginName $CompteService -Group $GrpService -ErrorAction SilentlyContinue
        Write-Ok "compte de service : $CompteService"
    }

    # ─────────────────────────────────── 4. Purge des accès hérités
    Write-Etape "Retrait des accès résiduels"

    $aRetirer = @(
        'Tout le monde', 'Everyone',
        'Tout le monde sauf les utilisateurs externes', 'Everyone except external users',
        'Utilisateurs authentifiés', 'NT AUTHORITY\authenticated users'
    )

    foreach ($principal in Get-PnPWeb -Includes RoleAssignments | Select-Object -ExpandProperty RoleAssignments) {
        $nom = $principal.Member.Title
        if ($aRetirer -contains $nom) {
            if ($PSCmdlet.ShouldProcess($nom, "Retirer l'accès")) {
                Set-PnPWebPermission -User $nom -RemoveRole (
                    $principal.RoleDefinitionBindings | ForEach-Object { $_.Name }
                ) -ErrorAction SilentlyContinue
                Write-Ok "accès retiré : $nom"
            }
        }
    }

    # Groupes hérités du modèle de site
    foreach ($g in Get-PnPGroup) {
        if ($g.Title -match 'Visiteurs|Visitors|Members|Membres' -and $g.Title -notmatch 'DocFlow') {
            $membres = @(Get-PnPGroupMember -Identity $g.Title -ErrorAction SilentlyContinue)
            if ($membres.Count -eq 0) {
                Write-Ok "groupe hérité vide conservé (inoffensif) : $($g.Title)"
            } else {
                Write-Warn2 "groupe hérité NON VIDE : $($g.Title) — $($membres.Count) membre(s). À traiter manuellement."
            }
        }
    }

    # ─────────────────────────────────── 5. Partage
    Write-Etape "Verrouillage du partage"

    try {
        Set-PnPSite -DisableSharingForNonOwners -ErrorAction Stop
        Write-Ok "partage réservé aux propriétaires"
    } catch { Write-Warn2 "DisableSharingForNonOwners : $($_.Exception.Message)" }

    try {
        Set-PnPWeb -MembersCanShare:$false -ErrorAction Stop
        Write-Ok "les membres ne peuvent plus partager"
    } catch { Write-Warn2 "MembersCanShare : $($_.Exception.Message)" }

    Write-Warn2 @"
À exécuter séparément avec le module Microsoft.Online.SharePoint.PowerShell
(droits d'administrateur SharePoint requis) :

    Connect-SPOService -Url https://moncabinet-admin.sharepoint.com
    Set-SPOSite -Identity "$SiteUrl" -SharingCapability Disabled
    Set-SPOSite -Identity "$SiteUrl" -DefaultSharingLinkType Direct
    Set-SPOSite -Identity "$SiteUrl" -DefaultLinkPermission View
    Set-SPOSite -Identity "$SiteUrl" -ConditionalAccessPolicy AllowLimitedAccess
"@

    # ─────────────────────────────────── 6. Corbeille et rétention
    Write-Etape "Filets de sécurité"
    Write-Ok "corbeille 93 jours + 2e étape : valeurs par défaut du tenant, à ne pas réduire"
    Write-Warn2 "Étiquettes de rétention Purview à appliquer manuellement (docs/06 §6.4)"
}

# ─────────────────────────────────── 7. Rapport d'audit
Write-Etape "Rapport d'audit des permissions effectives"

$lignes = New-Object System.Collections.Generic.List[object]

$web = Get-PnPWeb -Includes RoleAssignments
foreach ($ra in $web.RoleAssignments) {
    Get-PnPProperty -ClientObject $ra -Property Member, RoleDefinitionBindings | Out-Null
    $roles = ($ra.RoleDefinitionBindings | ForEach-Object { $_.Name }) -join ', '
    if ($roles -eq 'Limited Access') { continue }

    $membres = @()
    if ($ra.Member.PrincipalType -eq 'SharePointGroup') {
        $membres = (@(Get-PnPGroupMember -Identity $ra.Member.Title -ErrorAction SilentlyContinue) |
                    ForEach-Object { $_.LoginName }) -join '; '
    } else {
        $membres = $ra.Member.LoginName
    }

    $lignes.Add([pscustomobject]@{
        Portee    = 'Site'
        Principal = $ra.Member.Title
        Type      = $ra.Member.PrincipalType
        Roles     = $roles
        Membres   = $membres
    })
}

# Objets avec permissions uniques : ce sont eux qui créent les surprises
foreach ($liste in Get-PnPList | Where-Object { -not $_.Hidden }) {
    $l = Get-PnPList -Identity $liste.Title -Includes HasUniqueRoleAssignments, RoleAssignments
    if (-not $l.HasUniqueRoleAssignments) { continue }

    foreach ($ra in $l.RoleAssignments) {
        Get-PnPProperty -ClientObject $ra -Property Member, RoleDefinitionBindings | Out-Null
        $roles = ($ra.RoleDefinitionBindings | ForEach-Object { $_.Name }) -join ', '
        if ($roles -eq 'Limited Access') { continue }
        $lignes.Add([pscustomobject]@{
            Portee    = "Liste : $($liste.Title)"
            Principal = $ra.Member.Title
            Type      = $ra.Member.PrincipalType
            Roles     = $roles
            Membres   = ''
        })
    }
}

$lignes | Export-Csv -Path $RapportPath -NoTypeInformation -Encoding UTF8
$lignes | Format-Table -AutoSize

Write-Host "`nRapport écrit : $RapportPath" -ForegroundColor Cyan

# ─────────────────────────────────── 8. Contrôles d'alerte
Write-Etape "Contrôles"

$suspects = $lignes | Where-Object {
    $_.Principal -match 'Everyone|Tout le monde|Authenticated|Anonyme|Anonymous'
}
if ($suspects) {
    Write-Host "`n  ⚠ PRINCIPAUX LARGES DÉTECTÉS — à traiter immédiatement :" -ForegroundColor Red
    $suspects | Format-Table -AutoSize
} else {
    Write-Ok "aucun principal large détecté"
}

$nbHumains = ($lignes | Where-Object { $_.Membres -match '@' } |
              ForEach-Object { $_.Membres -split ';' } |
              Where-Object { $_ -match '@' } |
              ForEach-Object { $_.Trim() } |
              Sort-Object -Unique).Count

Write-Host "`n  Comptes distincts ayant un accès : $nbHumains" -ForegroundColor $(
    if ($nbHumains -le 3) { 'Green' } else { 'Yellow' }
)
if ($nbHumains -gt 3) {
    Write-Warn2 "Plus de 3 comptes (vous + assistant + service). Vérifiez chaque ligne du rapport."
}

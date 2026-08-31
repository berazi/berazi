# DocFlow Compta

Solution Microsoft 365 / Power Platform de **capture, classement, indexation et recherche plein texte**
des documents comptables reçus par email.

Conçue pour un cabinet d'expertise comptable individuel : une boîte Outlook, des centaines de PJ par
semaine (factures fournisseurs, relevés bancaires, notes de frais, courriers administratifs), et le
besoin de retrouver **le contenu** d'un PDF en moins de deux secondes.

---

## Ce que fait la solution

| # | Capacité | Composant |
|---|----------|-----------|
| 1 | Détecte chaque nouvel email Outlook, en extrait les pièces jointes (PDF **et autres formats**) et le corps du message | Power Automate — flux `01-ingestion-mail` |
| 2 | Reprend **l'historique complet** de la boîte mail (import de masse rétroactif) | Script Graph `Import-OutlookHistorique.ps1` + flux `02-import-historique` |
| 3 | Classe automatiquement dans SharePoint selon l'arborescence `Année > Client > Type` avec métadonnées riches | Power Automate + bibliothèque `DocumentsComptables` |
| 4 | Extrait le texte des PDF, y compris **scannés (OCR)** | Azure AI Document Intelligence (`prebuilt-read` / `prebuilt-invoice`) |
| 5 | Indexe le contenu **immédiatement** (mode push, pas de crawl) | Azure AI Search |
| 6 | Recherche plein texte instantanée + facettes + surlignage | Flux `03-recherche-documents` appelé par Power Apps |
| 7 | Tableau de bord unique : barre de recherche, résultats, aperçu PDF intégré sans téléchargement | Power Apps canvas `DocFlow Compta` |
| 8 | Journalise chaque échec et envoie un récapitulatif quotidien avec lien direct vers l'email fautif | Liste `JournalTraitement` + flux `04-supervision` |
| 9 | Cloisonne l'accès (vous + votre assistant), applique rétention et conformité RGPD | Scripts PnP + Microsoft Purview |

---

## Arborescence du dépôt

```
docs/                    Dossier de conception — à lire dans l'ordre
  01-architecture.md               Vue d'ensemble, flux de données, choix techniques
  02-modele-donnees-sharepoint.md  Colonnes, types, indexation, vues, listes de référence
  03-flux-power-automate.md        Logique pas à pas des 5 flux, gestion d'erreurs
  04-recherche-fulltext.md         SharePoint natif vs Azure AI Search : analyse comparative
  05-power-apps.md                 Écrans, contrôles, formules Power Fx commentées
  06-securite-rgpd.md              Permissions, secret professionnel, RGPD, rétention
  07-deploiement.md                Checklist Dev → Recette → Prod
  08-maintenance.md                Supervision, KPI, runbook d'incident
  09-import-outlook.md             Import de l'historique et dépôt manuel

scripts/
  provisioning/Provision-SharePoint.ps1   Crée site, listes, colonnes, index, vues
  provisioning/Set-Securite.ps1           Cloisonne les permissions, désactive le partage externe
  import/Import-OutlookHistorique.ps1     Import de masse de la boîte Outlook via Microsoft Graph
  azure/Deploy-AzureAISearch.ps1          Déploie index, suggester, profil de score
  monitoring/Get-EtatSolution.ps1         Contrôle de santé quotidien

powerautomate/           Définitions de flux (à importer dans une solution Power Platform)
azure-search/            index.json, datasource.json, skillset.json, indexer.json
powerapps/formules/      Formules Power Fx par écran (.fx)
config/                  Variables d'environnement et paramétrage par environnement
```

---

## Démarrage rapide

```powershell
# 1. Prérequis
Install-Module PnP.PowerShell -Scope CurrentUser
Install-Module Microsoft.Graph -Scope CurrentUser

# 2. Créer la structure SharePoint (site, bibliothèque, 28 colonnes, index, vues, référentiels)
./scripts/provisioning/Provision-SharePoint.ps1 `
    -TenantUrl "https://moncabinet.sharepoint.com" `
    -SiteAlias "CabinetCompta" `
    -Proprietaire "moi@moncabinet.fr" `
    -Assistant "assistant@moncabinet.fr"

# 3. Verrouiller la sécurité
./scripts/provisioning/Set-Securite.ps1 -SiteUrl "https://moncabinet.sharepoint.com/sites/CabinetCompta"

# 4. Déployer le moteur de recherche (optionnel au palier 0, requis dès ~3 000 documents)
./scripts/azure/Deploy-AzureAISearch.ps1 -ServiceName "docflow-compta" -ResourceGroup "rg-docflow"

# 5. Importer l'historique Outlook (test à blanc d'abord)
./scripts/import/Import-OutlookHistorique.ps1 -Depuis "2023-01-01" -ModeSimulation
./scripts/import/Import-OutlookHistorique.ps1 -Depuis "2023-01-01"

# 6. Importer la solution Power Platform, rebinder les connexions, activer les flux
```

Le détail de chaque étape et l'ordre exact de déploiement sont dans
[`docs/07-deploiement.md`](docs/07-deploiement.md).

---

## Recommandation en une phrase

**SharePoint seul suffit jusqu'à ~2 000 documents nativement textuels ; dès qu'il y a des PDF scannés
ou plus de 3 000 documents, Azure AI Search en mode push est indispensable** — le crawl SharePoint
n'offre aucune garantie de délai (5 min à plusieurs heures) et n'applique **aucun OCR** sur les
factures numérisées, ce qui les rend structurellement introuvables. L'analyse chiffrée est dans
[`docs/04-recherche-fulltext.md`](docs/04-recherche-fulltext.md).

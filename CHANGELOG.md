# Journal des versions — DocFlow Compta

Format : [Keep a Changelog](https://keepachangelog.com/fr/1.1.0/).
Une ligne par livraison. Sans ce journal, la question « depuis quand ce champ n'est plus rempli ? »
n'a pas de réponse.

## 2.0.0 — 2026-08-31

Version web autonome, **coût zéro**. La solution Power Platform est conservée : elle répond à un
autre budget, pas à un autre besoin.

### Ajouté
- `webapp/index.html` — application complète en un fichier, exécutée entièrement dans le navigateur
  - connexion Microsoft 365 par MSAL.js (flux PKCE, sans secret)
  - lecture d'Outlook via Microsoft Graph : pagination réelle, respect de `Retry-After`
  - extraction du texte des PDF par pdf.js, OCR des scans par Tesseract.js
  - index inversé écrit à la main : normalisation française, pondération par champ, idf,
    correspondance par préfixe sur le dernier terme
  - stockage IndexedDB, écritures par lot
  - aperçu PDF page par page, sans téléchargement
  - archivage optionnel dans OneDrive (`DocFlow/Année/Client/Type`)
  - référentiels clients et règles de classification éditables dans l'interface
  - export et import de sauvegarde JSON
  - mode démonstration : neuf documents fictifs, sans connexion
- `webapp/README.md` — installation, inscription Entra ID, limites assumées

### Modifié
- `README.md` — présente les deux solutions et leur comparaison chiffrée

### Décisions de cette version
- **Le coût nul se paie en trois renoncements**, énoncés sans détour : aucune automatisation
  navigateur fermé, index local à un poste, sauvegarde à la charge de l'utilisateur.
- **Un PDF est réputé scanné sous 60 caractères par page.** L'OCR ne se déclenche que dans ce cas,
  et seulement sur demande : sans ce garde-fou, l'import de documents déjà lisibles durerait des
  heures pour rien.
- **La recherche exige tous les termes.** Le mode « au moins un » ramènerait toute la base dès
  qu'on tape « facture ».
- **Aucune copie des documents ne sort de chez Microsoft** — il n'y a plus d'index hébergé
  ailleurs, ce qui simplifie le registre des traitements par rapport à la version Azure.

## 1.0.0 — 2026-08-31

Version initiale : dossier de conception complet et outillage de déploiement.

### Ajouté

**Documentation**
- `docs/01` Architecture générale, paliers de déploiement, principe d'idempotence
- `docs/02` Modèle de données SharePoint : 38 colonnes, 12 index, 6 vues, 5 listes de référence
- `docs/03` Logique pas à pas des 5 flux Power Automate et de la gestion d'erreurs
- `docs/04` Analyse comparative SharePoint Search / Azure AI Search et configuration recommandée
- `docs/05` Architecture Power Apps et formules Power Fx commentées
- `docs/06` Permissions, secret professionnel, RGPD, rétention
- `docs/07` Checklist de déploiement Dev → Recette → Prod et plan de recette (20 tests)
- `docs/08` Plan de maintenance, indicateurs, runbook d'incident
- `docs/09` Import de l'historique Outlook — quatre chemins d'entrée

**Scripts**
- `Provision-SharePoint.ps1` — site, colonnes, type de contenu, index, vues, référentiels
- `Set-Securite.ps1` — cloisonnement des accès et rapport d'audit des permissions effectives
- `Import-OutlookHistorique.ps1` — import de masse par Microsoft Graph, avec curseur de reprise,
  contrôles de corruption, déduplication SHA-256, OCR et indexation
- `Deploy-AzureAISearch.ps1` — déploiement de l'index avec test fonctionnel bout-en-bout
- `Reindex-Complet.ps1` — reconstruction de l'index depuis SharePoint, sans coût d'OCR
- `Get-EtatSolution.ps1` — contrôle de santé et détection des dérives

**Flux Power Automate**
- `01-ingestion-mail` + flux enfant `01b-traiter-fichier`
- `02-import-historique`, `03-recherche-documents`, `04-supervision`

**Azure AI Search**
- Index `documents-compta` : analyseur `fr.microsoft`, profils de score, suggester,
  configuration sémantique
- Variante pull en annexe (datasource, skillset OCR, indexer)

**Power Apps**
- Formules Power Fx pour `App`, `scrRecherche`, `scrImport`, `scrAnomalies`

### Décisions structurantes de cette version

- **Indexation en mode push**, pas de crawl ni d'indexeur planifié : le document est cherchable dès
  que le flux se termine.
- **Le contenu indexé n'est pas récupérable** (`retrievable: false`) : le moteur cherche dedans,
  l'API ne renvoie que les extraits surlignés.
- **Power Apps n'interroge jamais le moteur directement** : le flux de recherche encapsule le
  backend, ce qui rend la bascule SharePoint ↔ Azure invisible pour l'application.
- **Les règles métier vivent dans des listes SharePoint**, pas dans le code des flux : ajouter un
  client ou une règle de classification ne demande aucun déploiement.
- **Aucune suppression automatique de pièce comptable** : la purge produit un rapport, la décision
  reste humaine.
- **Traitement séquentiel des pièces jointes** (parallélisme 1) : le parallélisme casse la
  déduplication.

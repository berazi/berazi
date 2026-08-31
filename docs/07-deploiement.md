# 07 — Checklist de déploiement Dev → Recette → Prod

Livrable demandé : *« Checklist de déploiement (Dev vers Prod). »*

---

## 7.1 Les trois environnements

| Environnement | Type | Usage | Données |
|---|---|---|---|
| **DEV** | Développeur (gratuit avec la licence) | Construction, essais | Jeu de 30 mails fictifs. **Aucune donnée client réelle** |
| **RECETTE** | Sandbox | Validation, tests de charge, répétition du déploiement | Copie anonymisée : noms remplacés, montants conservés |
| **PROD** | Production | Exploitation | Réel |

Un seul environnement est une fausse économie : la première modification de règle de classification
testée directement en production sur trois ans d'archives se paie en journées de reprise.

Chaque environnement a **son propre site SharePoint** (`CabinetCompta-DEV`, `-REC`, sans suffixe en
prod) et son propre service Azure AI Search — ou, à défaut de budget, un index distinct sur le même
service (`documents-compta-dev`, `documents-compta`).

---

## 7.2 Phase 0 — Prérequis (une seule fois)

- [ ] Licences confirmées : M365 Business Standard × 3 (vous, assistant, compte de service)
- [ ] **Power Automate Premium** × 1 minimum — requis pour le connecteur HTTP.
      *À vérifier en premier : c'est la contrainte qui peut remettre en cause l'architecture*
- [ ] Power Apps Premium si l'application dépasse les connecteurs standards
- [ ] Abonnement Azure actif avec droit `Contributeur` sur un groupe de ressources
- [ ] Environnement DEV créé, avec base de données Dataverse (obligatoire pour les solutions)
- [ ] Compte de service `svc-docflow@…` créé, MFA activé, secret en coffre-fort
- [ ] Politique DLP Power Platform vérifiée : SharePoint, Outlook, HTTP et Azure Key Vault doivent
      être dans le **même groupe** de connecteurs, sinon les flux refusent de démarrer
- [ ] Journal d'audit Purview activé sur le tenant

---

## 7.3 Phase 1 — Socle SharePoint (par environnement)

```powershell
./scripts/provisioning/Provision-SharePoint.ps1 `
    -TenantUrl "https://moncabinet.sharepoint.com" `
    -SiteAlias "CabinetCompta-DEV" `
    -Proprietaire "moi@moncabinet.fr" `
    -Assistant "assistant@moncabinet.fr" `
    -CompteService "svc-docflow@moncabinet.fr"
```

- [ ] Site créé sans groupe M365
- [ ] Bibliothèque `DocumentsComptables` + type de contenu `Document comptable`
- [ ] 38 colonnes de site créées, **12 index vérifiés** (`Paramètres de la liste > Colonnes indexées`)
- [ ] Listes `Clients`, `ReglesClassification`, `JournalTraitement`, `ImportsHistoriques`,
      `ParametresApplication`
- [ ] 6 vues créées, vue par défaut = « À vérifier »
- [ ] Dossiers `_QUARANTAINE`, `_CORPS DE MAIL`, `_LOGS`
- [ ] Versioning 50 versions, extraction obligatoire **désactivée**
- [ ] Référentiel `Clients` alimenté avec vos clients réels et leurs domaines mail
- [ ] Propriétés gérées de recherche mappées (§2.11) — **puis réindexation lancée**
- [ ] `Set-Securite.ps1` exécuté, rapport d'audit des permissions relu ligne à ligne

---

## 7.4 Phase 2 — Services Azure (paliers 1 et 2)

- [ ] Groupe de ressources `rg-docflow-<env>` en **France Central**
- [ ] Ressource Azure AI Document Intelligence (niveau S0)
- [ ] Service Azure AI Search **Basic**, 1 réplica, 1 partition
- [ ] Key Vault `kv-docflow-<env>` ; secrets `di-key` et `search-key` déposés
- [ ] Identités managées créées et rôles attribués :
      `Search Index Data Contributor` (flux d'écriture), `Search Index Data Reader` (flux de
      recherche), `Cognitive Services User`, `Key Vault Secrets User`
- [ ] Index déployé :
      `./scripts/azure/Deploy-AzureAISearch.ps1 -ServiceName docflow-compta-dev -ResourceGroup rg-docflow-dev`
- [ ] Suggester, profil de score et configuration sémantique présents (vérifier dans le portail)
- [ ] Pare-feu IP configuré, accès public restreint
- [ ] Diagnostics envoyés vers Log Analytics
- [ ] Test : indexer un document témoin, le rechercher, mesurer la latence

---

## 7.5 Phase 3 — Solution Power Platform

### En DEV

- [ ] Solution `DocFlowCompta` créée, éditeur personnalisé (préfixe `dfc`)
- [ ] 11 variables d'environnement créées avec les valeurs DEV
- [ ] 4 références de connexion créées **avec le compte de service** :
      SharePoint, Office 365 Outlook, HTTP avec Microsoft Entra ID, Azure Key Vault
- [ ] Les 5 flux importés / créés **dans la solution**
- [ ] Application canvas importée dans la solution
- [ ] Tests unitaires par flux (§7.7)

### Export

```powershell
pac auth create --environment "https://moncabinet-dev.crm4.dynamics.com"
pac solution export --path ./out/DocFlowCompta_managed.zip --name DocFlowCompta --managed true
pac solution export --path ./out/DocFlowCompta.zip        --name DocFlowCompta --managed false
pac solution unpack --zipfile ./out/DocFlowCompta.zip --folder ./solution/src --packagetype Unmanaged
```

- [ ] Version incrémentée (`1.0.0.x`) avant chaque export
- [ ] Solution **gérée** pour Recette et Prod, **non gérée** jamais au-delà de Dev
- [ ] Sources dépaquetées commitées dans Git — c'est ce qui rend les modifications diffables

### Import en RECETTE puis PROD

```powershell
pac auth create --environment "https://moncabinet.crm4.dynamics.com"
pac solution import --path ./out/DocFlowCompta_managed.zip `
                    --activate-plugins --force-overwrite `
                    --settings-file ./config/settings-prod.json
```

- [ ] `settings-prod.json` renseigné : URL du site de prod, endpoints Azure de prod, email d'alerte
- [ ] Connexions rebindées vers les connexions de **prod** (elles ne se transfèrent pas)
- [ ] Flux activés **dans cet ordre** : `01b-traiter-fichier`, `03-recherche`, `02-import`,
      `04-supervision`, puis `01-ingestion-mail` en dernier
- [ ] Application partagée avec vous et l'assistant (`Peut utiliser`), pas `Peut modifier`

> **Pourquoi `01-ingestion-mail` en dernier :** il déclenche les autres. Activé avant que le flux
> enfant existe, il échoue sur chaque mail reçu pendant l'installation — et ces mails ne seront pas
> rejoués automatiquement.

---

## 7.6 Phase 4 — Mise en service

- [ ] **Fenêtre de bascule** : un samedi matin, boîte mail calme
- [ ] Créer le sous-dossier Outlook `_A_ARCHIVER` et la règle qui l'alimente
- [ ] Test à blanc : s'envoyer un mail avec 3 PJ (1 PDF texte, 1 PDF scanné, 1 XLSX)
      → vérifier les 3 fichiers classés, les métadonnées, l'OCR, l'index, l'aperçu
- [ ] Test négatif : envoyer un fichier corrompu et un `.exe`
      → vérifier la quarantaine, la ligne de journal, l'absence de plantage du flux
- [ ] Test de doublon : renvoyer le même PDF → vérifier qu'aucun second fichier n'est créé
- [ ] **Import historique en simulation** sur un mois → contrôler les compteurs
- [ ] Import historique réel, par tranches de 3 mois, du plus récent au plus ancien
      *(le plus récent d'abord : si l'on doit interrompre, on a déjà ce qui sert au quotidien)*
- [ ] Contrôle de cohérence : nb de documents SharePoint = nb de documents indexés
- [ ] Formation de l'assistant : 45 min, à partir de [`docs/05`](05-power-apps.md)
- [ ] Épingler l'application dans Teams et sur le mobile

---

## 7.7 Tests de recette

| # | Test | Attendu |
|---|---|---|
| T01 | Mail avec 1 PDF texte | Fichier classé `Année/Client/Type`, 38 métadonnées, indexé < 60 s |
| T02 | Mail avec 1 PDF scanné | Texte OCR présent dans `DocTexteExtrait`, `DocOcrApplique = Oui` |
| T03 | Mail avec 12 PJ | 12 documents, 0 erreur |
| T04 | Mail sans PJ, corps long | 1 fichier `.txt` dans `_CORPS DE MAIL` |
| T05 | Mail sans PJ, corps de 2 lignes | Aucun fichier créé |
| T06 | PDF corrompu (en-tête tronqué) | Quarantaine + journal Erreur + mail d'alerte, **flux en succès** |
| T07 | Même PDF renvoyé | Doublon détecté, aucun fichier créé, journal Info |
| T08 | Expéditeur inconnu | Classé sous `_NON CLASSE`, visible dans `scrAnomalies` |
| T09 | Fichier de 60 Mo | Rejet propre « trop volumineux » |
| T10 | PDF protégé par mot de passe | Rejet propre, mail d'alerte avec lien vers le message |
| T11 | Recherche « facture edf mars » | Résultats < 1,5 s, extraits surlignés |
| T12 | Recherche d'un mot présent **uniquement** dans un PDF scanné | Document trouvé — *le test qui valide toute la chaîne OCR* |
| T13 | Facette Client + Année | Compteurs exacts, résultats cohérents |
| T14 | Aperçu d'un PDF de 3 Mo | Affiché < 2 s, aucun téléchargement |
| T15 | Reclassement d'un document | Métadonnées à jour **et** résultat de recherche à jour |
| T16 | Accès avec un compte tiers | Accès refusé au site, à l'app et à l'index |
| T17 | Suppression complète d'un document | Absent de SharePoint **et** de l'index |
| T18 | Coupure Azure Search simulée (clé invalide) | Documents toujours classés, `DocIndexEtat = Erreur`, repris le lendemain |
| T19 | Import historique en simulation | Compteurs cohérents, **zéro écriture** |
| T20 | 200 mails en 10 min | Aucune perte, throttling absorbé par les retries |

T12 et T18 sont les deux tests à ne jamais sauter : le premier valide la raison d'être du palier 2,
le second valide que la solution dégrade proprement plutôt que de casser.

---

## 7.8 Gestion des modifications après mise en service

| Type de modification | Chemin |
|---|---|
| Nouveau client | Saisie dans la liste `Clients`. **Aucun déploiement** |
| Nouvelle règle de classification | Saisie dans `ReglesClassification`. **Aucun déploiement** |
| Nouvel expéditeur ignoré | Saisie dans `ExpediteursIgnores`. **Aucun déploiement** |
| Seuils, emails d'alerte, extensions | Variable d'environnement, modifiable en prod |
| Nouvelle colonne | Dev → export → recette → prod |
| Modification de flux ou d'écran | Dev → export → recette → prod |
| Modification du schéma d'index | **Reconstruction complète de l'index** (§8.5) — Azure AI Search n'accepte pas la modification d'un champ existant |

Les trois premières lignes portent 90 % des évolutions réelles d'un tel système. C'est précisément
pour cela que les règles vivent dans des listes SharePoint et non dans le code des flux.

---

## 7.9 Retour arrière

| Incident | Action |
|---|---|
| Flux défectueux en prod | Désactiver `01-ingestion-mail`. **Les mails restent dans Outlook** — rien n'est perdu, on rejoue après correction |
| Solution défectueuse | `pac solution import` de la version n-1 (les solutions gérées sont réversibles) |
| Classement massivement erroné | Vue « Tout le fonds » filtrée sur `DocDateCapture > <date>`, correction en lot depuis `scrAnomalies` |
| Index corrompu | Reconstruction complète depuis SharePoint (§8.5), ~20 min pour 10 000 docs |
| Suppression accidentelle | Corbeille SharePoint (93 j) puis corbeille de 2e étape |

Le point rassurant à garder en tête : **Outlook reste la source**. Tant que les mails n'ont pas été
supprimés de la boîte, toute erreur de traitement est rattrapable en relançant l'import sur la
période concernée. C'est la propriété d'idempotence de [§1.5](01-architecture.md#15-idempotence--la-propriété-qui-rend-tout-rejouable) qui rend cette garantie réelle.

---

Suite : [08 — Maintenance](08-maintenance.md)

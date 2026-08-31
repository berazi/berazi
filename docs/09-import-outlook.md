# 09 — Import des mails Outlook et de leurs pièces jointes

Exigence explicite : *« Il faut absolument une possibilité d'importer les mails depuis Outlook avec
les fichiers PDF ou autres. »*

Quatre chemins d'entrée mènent au même traitement. C'est ce qui garantit qu'un document importé
rétroactivement est en tout point identique à un document capté en temps réel.

| # | Chemin | Outil | Pour quoi |
|---|---|---|---|
| 1 | **Temps réel** | Flux `01-ingestion-mail` | Le quotidien |
| 2 | **Rattrapage ponctuel** | Flux `02-import-historique`, bouton dans l'app | « Reprends la semaine dernière » |
| 3 | **Reprise initiale de masse** | Script `Import-OutlookHistorique.ps1` | Les 3 à 10 ans d'archives |
| 4 | **Dépôt manuel** | Écran `scrImport` | Un fichier reçu par un autre canal |

Tous appellent `01b-traiter-fichier` — ou, pour le chemin 3, exécutent la même logique en PowerShell.
Une règle de classification corrigée s'applique aux quatre.

---

## 9.1 Formats pris en charge

Le système n'est **pas** limité aux PDF.

| Catégorie | Extensions | Texte extrait | Aperçu dans l'app |
|---|---|---|---|
| PDF natif | `pdf` | ✅ direct | ✅ |
| PDF scanné | `pdf` | ✅ OCR | ✅ |
| Images | `png` `jpg` `jpeg` `tiff` `bmp` | ✅ OCR | ✅ |
| Bureautique | `docx` `doc` `xlsx` `xls` `pptx` | ✅ (indexation SharePoint) | Ouverture M365 |
| Données | `csv` `txt` `xml` `json` | ✅ direct | ✅ texte |
| Messages | `eml` `msg` | ⚠️ stockés, non analysés | ❌ |
| Archives | `zip` | ⚠️ stockées telles quelles ; décompression optionnelle | ❌ |
| Bloqués | `exe` `bat` `cmd` `js` `vbs` `scr` `dll` `ps1` | — | — |

La liste est pilotée par la variable d'environnement `evDocFlow_ExtensionsAutorisees` : l'élargir ne
demande aucun redéploiement.

**Décompression des ZIP** (option `-DecompresserZip`) : chaque entrée est traitée comme un fichier
indépendant, avec une profondeur maximale de 1 niveau et un plafond de 50 entrées. Les ZIP imbriqués
et les ZIP chiffrés partent en quarantaine — décompresser récursivement une archive reçue par mail
est un risque qu'on ne prend pas.

---

## 9.2 Chemin 3 — reprise de masse par script (recommandé pour l'historique)

### Pourquoi pas Power Automate pour l'historique

| | Power Automate | Script Graph |
|---|---|---|
| Mails par appel | 250, sans pagination | 100 avec `@odata.nextLink`, en boucle **illimitée** |
| 20 000 mails | Découpage manuel en dizaines de fenêtres | Une commande |
| Throttling | Subit, échoue | Gère `Retry-After` et reprend |
| Consommation de quota | 1 run par mail (peut épuiser le quota journalier) | Aucun run consommé |
| Reprise après coupure | Manuelle | Curseur persistant, reprise exacte |
| Vitesse | ~3 mails/s | ~15 mails/s |

Sur une reprise de trois ans, l'écart n'est pas de confort mais de faisabilité.

### Utilisation

```powershell
# 1. Toujours commencer par une simulation
./scripts/import/Import-OutlookHistorique.ps1 `
    -SiteUrl  "https://moncabinet.sharepoint.com/sites/CabinetCompta" `
    -Mailbox  "moi@moncabinet.fr" `
    -Depuis   "2023-01-01" `
    -Jusqua   "2023-12-31" `
    -ModeSimulation

# → Rapport : 4 812 mails, 6 340 pièces jointes, 5 902 éligibles,
#             438 écartées (inline/extension), volume estimé 11,3 Go

# 2. Import réel, par tranches, du plus récent au plus ancien
./scripts/import/Import-OutlookHistorique.ps1 `
    -SiteUrl "https://moncabinet.sharepoint.com/sites/CabinetCompta" `
    -Mailbox "moi@moncabinet.fr" `
    -Depuis "2026-01-01" -Jusqua "2026-08-31"

# 3. Reprise après interruption : le curseur reprend exactement où il s'est arrêté
./scripts/import/Import-OutlookHistorique.ps1 -Reprendre -CampagneId "IMP-2026-08-31-001"
```

### Paramètres

| Paramètre | Défaut | Rôle |
|---|---|---|
| `-Mailbox` | *(requis)* | Boîte source |
| `-Depuis` / `-Jusqua` | *(requis)* | Plage sur `receivedDateTime` |
| `-Dossier` | `Inbox` | Nom ou ID ; `-Recursif` inclut les sous-dossiers |
| `-ModeSimulation` | `$false` | Analyse sans écrire |
| `-SansPieceJointe` | `$false` | Importe aussi les mails sans PJ (corps seul) |
| `-Extensions` | liste par défaut | Restreindre, ex. `pdf,jpg` |
| `-ExpediteurContient` | — | Filtre sur l'expéditeur |
| `-TailleMaxMo` | `45` | Plafond par fichier |
| `-DecompresserZip` | `$false` | Traite le contenu des archives |
| `-AvecOCR` | `$false` | Appelle Document Intelligence — exige `-UrlDocIntelligence` et `-CleDocIntelligence` |
| `-AvecIndexation` | `$false` | Pousse dans Azure AI Search — exige `-UrlAzureSearch` et `-CleAzureSearch` |
| `-Lot` | `50` | Taille de lot entre deux points de reprise |
| `-Reprendre` + `-CampagneId` | — | Reprise sur curseur |

### Ce que fait le script, mail par mail

```
1.  Requête Graph : /users/{mailbox}/mailFolders/{dossier}/messages
        $filter = receivedDateTime ge {depuis} and receivedDateTime le {jusqua}
        $select = id,internetMessageId,subject,from,toRecipients,ccRecipients,
                  receivedDateTime,hasAttachments,bodyPreview,body,webLink
        $top    = 100        → pagination via @odata.nextLink
2.  Anti-rejeu : MailInternetMessageId déjà en base → passe au suivant
3.  Résolution client   (mêmes règles que le flux : email exact → domaine → objet)
4.  Classification      (mêmes règles, lues depuis ReglesClassification)
5.  Corps du mail       → .txt si longueur significative
6.  /messages/{id}/attachments
        pour chaque PJ non-inline et d'extension autorisée :
          a) contrôles taille + signature binaire
          b) SHA-256 → doublon ? on saute
          c) OCR (Document Intelligence) si applicable
          d) upload SharePoint dans Année/Client/Type + 38 métadonnées
          e) push Azure AI Search
7.  Curseur mis à jour dans ImportsHistoriques toutes les {Lot} unités
8.  Journalisation de chaque anomalie dans JournalTraitement
```

### Gestion du throttling Graph

Microsoft Graph limite à environ 10 000 requêtes par 10 minutes et par boîte. Le script :

- respecte l'en-tête `Retry-After` sur les réponses **429** ;
- applique un back-off exponentiel plafonné à 5 tentatives ;
- insère une pause de 200 ms entre les lots ;
- **ne perd jamais sa place** : une interruption laisse un curseur exploitable.

### Sortie

```
Campagne ........ IMP-2026-08-31-001
Boîte ........... moi@moncabinet.fr
Période ......... 2023-01-01 → 2023-12-31
Durée ........... 00:41:17

Mails lus ................... 4 812
Mails déjà traités (ignorés)    312
Pièces jointes vues ......... 6 340
  → importées ............... 5 610
  → doublons ................   214
  → écartées (inline) .......   386
  → écartées (extension) ....   102
  → en quarantaine ..........    28
Corps de mail archivés ...... 1 204
Documents indexés ........... 6 814
Erreurs ..................... 28   → voir JournalTraitement

Volume transféré ............ 11,4 Go
Coût OCR estimé ............. 14 620 pages ≈ 15 €

Rapport détaillé : .../DocumentsComptables/_LOGS/IMP-2026-08-31-001.csv
```

---

## 9.3 Chemin 2 — rattrapage depuis l'application

Écran `scrImport` : période, dossier, filtre expéditeur, commutateur **Simulation activé par
défaut**. Convient jusqu'à quelques centaines de mails. Au-delà, le script.

Le résultat s'affiche en notification et la campagne est tracée dans `ImportsHistoriques`, exactement
comme une campagne script.

---

## 9.4 Chemin 4 — dépôt manuel

Pour les documents qui n'arrivent pas par mail : remis en main propre, téléchargés depuis un portail
fournisseur, scannés.

Écran `scrImport`, section « Dépôt direct » : glisser-déposer, choix du client et du type, envoi. Le
fichier suit la même chaîne — hachage, OCR, classement, indexation — avec `DocSourceImport = "Dépôt
manuel"` et `MailWebLink` vide.

---

## 9.5 Archiver le message complet (.eml)

Par défaut, le corps est archivé en `.txt` et un lien profond pointe vers le message dans Outlook.
C'est suffisant tant que le mail existe dans la boîte.

Si vous devez conserver le message **avec ses en-têtes** — valeur probatoire, chaîne de transmission,
horodatage d'origine — activez l'option `-ArchiverEml`. Le script appelle
`GET /messages/{id}/$value`, qui renvoie le MIME complet, et le dépose en `.eml` à côté des pièces
jointes.

À considérer sérieusement si vous prévoyez une politique de purge de la boîte Outlook : le jour où le
mail disparaît d'Exchange, `MailWebLink` devient un lien mort, et le `.eml` est alors la seule trace
de l'original.

---

## 9.6 Ordre recommandé pour la reprise initiale

1. **Exercice en cours d'abord**, du plus récent vers le plus ancien. Si vous devez interrompre, vous
   avez déjà ce qui sert au quotidien.
2. Par tranches de **3 mois**, avec un contrôle entre chaque : compteurs, échantillon de 10
   documents, test de recherche.
3. **Simulation systématique** avant chaque tranche.
4. Alimenter le référentiel `Clients` **avant** de commencer. Un import lancé sur un référentiel vide
   range tout dans `_NON CLASSE` : ce n'est pas perdu, mais c'est plusieurs heures de rattrapage
   manuel évitables.
5. Lancer les gros volumes le soir ou le week-end (throttling Graph moins agressif, et le coût OCR
   est facturé à l'usage, pas à l'heure — c'est la bande passante et votre poste qui bénéficient du
   créneau).
6. Après chaque tranche : `Get-EtatSolution.ps1` et vérification de l'égalité
   documents SharePoint / documents indexés.

---

## 9.7 Cas particuliers

| Cas | Comportement |
|---|---|
| Mail transféré avec PJ imbriquées | Les PJ de type `itemAttachment` sont détectées ; option `-ExtraireImbriquees` pour descendre d'un niveau |
| Même PDF dans 4 mails d'un fil | Un seul document créé, les 4 expéditeurs consignés dans `MailDestinataires` |
| Mail de 80 Mo | Les PJ sous le plafond passent, les autres sont journalisées avec le lien du mail |
| PJ inline (signature, logo) | Écartées par `isInline = true` et par le motif de nom `image00*` |
| Boîte partagée | `-Mailbox "compta@moncabinet.fr"` ; nécessite `Mail.Read` sur cette boîte |
| Dossier archive Outlook (« Archive en ligne ») | Accessible via Graph ; passer l'ID du dossier à `-Dossier` |
| PST local | **Non pris en charge.** À importer d'abord dans Exchange (Outlook > Ouvrir un fichier de données), puis lancer le script sur le dossier cible |

---

## 9.8 Vérifier qu'un import s'est bien passé

```powershell
./scripts/monitoring/Get-EtatSolution.ps1 `
    -SiteUrl "https://moncabinet.sharepoint.com/sites/CabinetCompta" `
    -CampagneId "IMP-2026-08-31-001"
```

Contrôles produits :

- nombre de documents créés = nombre annoncé par la campagne ;
- **aucun document avec `DocIndexEtat ≠ Indexé`** ;
- aucun document sans `MailInternetMessageId` ;
- répartition par client et par type, pour repérer un classement aberrant ;
- 10 documents tirés au hasard avec leurs métadonnées, à contrôler à l'œil ;
- **un test de recherche sur un mot présent uniquement dans un PDF scanné** — la vérification qui
  valide réellement toute la chaîne.

---

Retour au [sommaire](../README.md) · Précédent : [08 — Maintenance](08-maintenance.md)

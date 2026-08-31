# 02 — Modèle de données SharePoint

Livrable demandé : *« Structure détaillée de la liste/bibliothèque SharePoint (colonnes, types de
données, indexation). »*

Tout ce qui suit est créé automatiquement par
[`scripts/provisioning/Provision-SharePoint.ps1`](../scripts/provisioning/Provision-SharePoint.ps1).
Ce document explique **pourquoi** chaque colonne existe.

---

## 2.1 Site et conteneurs

| Élément | Valeur | Justification |
|---|---|---|
| Site | `/sites/CabinetCompta` — **Site d'équipe sans groupe M365** | Pas de groupe = pas de boîte mail ni de Teams parasites, et les permissions restent gérées par des groupes SharePoint classiques, plus simples à cloisonner strictement |
| Bibliothèque principale | `DocumentsComptables` | Les fichiers |
| Liste | `Clients` | Référentiel de rattachement (domaines mail → client) |
| Liste | `ReglesClassification` | Règles mot-clé → type de document, modifiables sans toucher au flux |
| Liste | `JournalTraitement` | Journal technique : une ligne par étape significative |
| Liste | `ImportsHistoriques` | Suivi des campagnes d'import rétroactif |

> **Ne pas utiliser OneDrive comme stockage principal.** OneDrive est rattaché à un compte
> utilisateur : le jour où ce compte est désactivé, les données entrent dans un compte à rétention
> limitée. Un site SharePoint appartient à l'organisation, survit aux mouvements de personnel, et
> accepte les étiquettes de rétention Purview. OneDrive reste utilisable comme espace de dépôt
> temporaire (« boîte d'entrée » synchronisée sur le poste), pas comme archive.

## 2.2 Arborescence physique

```
DocumentsComptables/
├── 2025/
│   └── DUPONT SARL/
│       ├── Factures fournisseurs/
│       ├── Relevés bancaires/
│       └── Autres/
├── 2026/
│   ├── DUPONT SARL/
│   ├── MARTIN & Associés/
│   └── _NON CLASSE/          ← expéditeur non rattaché à un client
├── _CORPS DE MAIL/           ← corps des emails en .txt, si l'option est activée
└── _QUARANTAINE/             ← fichiers rejetés par les contrôles, conservés 30 jours
```

Règle de nommage du fichier :
`AAAA-MM-JJ_<Client>_<Type>_<NomOriginalNettoyé>.<ext>`
→ `2026-03-14_DUPONT-SARL_Facture-fournisseur_EDF-mars.pdf`

Le nettoyage supprime les caractères interdits par SharePoint `" * : < > ? / \ |`, remplace les
espaces multiples et tronque à 128 caractères (le chemin complet doit rester sous 400 caractères).

> **Le dossier est un confort visuel, pas la structure de recherche.** Le classement réel est porté
> par les colonnes. Un document mal rangé reste parfaitement trouvable ; c'est volontaire, parce que
> l'utilisateur cherchera toujours par contenu et par expéditeur avant de chercher par dossier.
> `_NON CLASSE` n'est donc pas une anomalie bloquante, juste une file d'attente de rattachement.

---

## 2.3 Bibliothèque `DocumentsComptables` — colonnes

`Idx` = colonne indexée SharePoint (accélère les filtres et permet de dépasser le seuil de 5 000
éléments dans une vue). SharePoint autorise **20 index par liste** ; 12 sont utilisés, il reste de la
marge. Les colonnes multi-lignes (`Note`) ne peuvent pas être indexées — c'est une limite du produit,
pas un oubli.

### Identification du document

| Nom interne | Affichage | Type | Idx | Rôle |
|---|---|---|:--:|---|
| `FileLeafRef` | Nom | Texte (système) | ✔ | Nom du fichier |
| `Title` | Titre | Texte | | Titre lisible, alimenté par le sujet du mail |
| `DocHash` | Empreinte SHA-256 | Texte (64) | ✔ | **Clé de déduplication.** Toute écriture est précédée d'un `LookUp` sur cette colonne |
| `DocExtension` | Extension | Texte (10) | ✔ | `pdf`, `xlsx`, `docx`, `jpg`… permet de filtrer « seulement les PDF » |
| `DocTailleOctets` | Taille (octets) | Nombre (0 déc.) | | Détection des fichiers vides / anormaux |
| `DocSourceImport` | Source | Choix | | `Flux temps réel` / `Import historique` / `Dépôt manuel` / `Reprise erreur` |
| `DocDateCapture` | Date de capture | Date et heure | | Horodatage du traitement (≠ date du mail) |

### Rattachement métier

| Nom interne | Affichage | Type | Idx | Rôle |
|---|---|---|:--:|---|
| `DocAnnee` | Année | Nombre (0 déc.) | ✔ | Exercice comptable. Filtre le plus utilisé, donc indexé |
| `DocClient` | Client | Recherche → `Clients` | ✔ | Rattachement fiable, évite les 14 orthographes du même client |
| `DocClientTexte` | Client (texte) | Texte | ✔ | Doublon dénormalisé du libellé. **Volontaire** : les colonnes de type Recherche sont pénibles à filtrer en Power Fx et non indexables par le moteur de recherche SharePoint comme propriété raffinable |
| `DocTypeDocument` | Type de document | Choix | ✔ | `Facture fournisseur`, `Facture client`, `Relevé bancaire`, `Note de frais`, `Déclaration fiscale`, `Bulletin de paie`, `Contrat`, `Courrier administratif`, `Justificatif divers`, `Corps de mail`, `Non déterminé` |
| `DocPeriode` | Période concernée | Texte (7) | | `2026-03` — le mois auquel se rattache la pièce, souvent ≠ mois de réception |
| `DocStatutTraitement` | Statut | Choix | ✔ | `À vérifier` / `Validé` / `En erreur` / `Doublon` / `Quarantaine` / `Archivé` |
| `DocConfidentialite` | Confidentialité | Choix | | `Standard` / `Sensible` / `Secret professionnel` — pilote l'affichage et la purge |

### Provenance email — le cœur de la traçabilité

| Nom interne | Affichage | Type | Idx | Rôle |
|---|---|---|:--:|---|
| `MailInternetMessageId` | ID Internet du message | Texte (255) | ✔ | Identifiant RFC 5322. **Anti-rejeu du flux** |
| `MailExpediteurAdresse` | Expéditeur (email) | Texte | ✔ | `compta@edf.fr` |
| `MailExpediteurNom` | Expéditeur (nom) | Texte | | `EDF Entreprises` |
| `MailDestinataires` | Destinataires | Note (texte brut) | | To + Cc, séparés par `;` |
| `MailObjet` | Objet du mail | Texte (255) | | Restitué tel quel dans le volet Détail |
| `MailDateReception` | Date de réception | Date et heure | ✔ | Date de référence pour tri et filtre |
| `MailCorpsTexte` | Corps du mail | Note (texte brut) | | HTML converti en texte. Recherchable |
| `MailWebLink` | Lien vers l'email | Lien hypertexte | | **Ouvre le message d'origine dans Outlook Web.** Indispensable pour le traitement manuel des erreurs |
| `MailNbPiecesJointes` | Nb de pièces jointes | Nombre | | Contrôle de complétude : 4 PJ annoncées, 4 lignes créées ? |
| `MailDossier` | Dossier Outlook | Texte | | Utile quand plusieurs dossiers sont surveillés |

### Contenu extrait et indexation

| Nom interne | Affichage | Type | Idx | Rôle |
|---|---|---|:--:|---|
| `DocTexteExtrait` | Texte extrait | Note (texte brut) | | Sortie de Document Intelligence. Tronquée à 250 000 caractères. Alimente la recherche SharePoint au palier 1 |
| `DocOcrApplique` | OCR appliqué | Oui/Non | | Distingue le texte natif du texte océrisé (fiabilité différente) |
| `DocNbPages` | Nombre de pages | Nombre | | Suivi du coût OCR et détection des documents anormaux |
| `DocIndexEtat` | État d'indexation | Choix | ✔ | `Indexé` / `En attente` / `Erreur` / `Non applicable`. Le flux `04-supervision` rejoue tout ce qui n'est pas `Indexé` |
| `DocIndexDate` | Date d'indexation | Date et heure | | Mesure du délai réel bout-en-bout |

### Champs de facture (optionnel — modèle `prebuilt-invoice`)

Renseignés uniquement si `DocTypeDocument` vaut `Facture fournisseur` ou `Facture client`.

| Nom interne | Affichage | Type | Idx | Rôle |
|---|---|---|:--:|---|
| `FactNumero` | N° de facture | Texte (60) | ✔ | Recherche directe « facture F2026-0142 » |
| `FactFournisseur` | Fournisseur | Texte | | Raison sociale lue sur le document, pas sur l'email |
| `FactMontantHT` | Montant HT | Devise | | |
| `FactMontantTVA` | TVA | Devise | | |
| `FactMontantTTC` | Montant TTC | Devise | ✔ | Recherche par fourchette de montant |
| `FactDevise` | Devise | Texte (3) | | `EUR`, `CHF`… |
| `FactDateFacture` | Date de facture | Date | ✔ | ≠ date de réception |
| `FactDateEcheance` | Date d'échéance | Date | ✔ | Alimente la vue « Échéances à 30 jours » |
| `FactConfiance` | Indice de confiance | Nombre (2 déc.) | | 0 à 1. **Sous 0,80, l'application affiche le champ en orange avec la mention « à vérifier »** |

### Conformité

| Nom interne | Affichage | Type | Idx | Rôle |
|---|---|---|:--:|---|
| `DocDatePurge` | Date de purge | Date | ✔ | `MailDateReception + 10 ans` par défaut. Alimente la revue de rétention |
| `DocContientDCP` | Données personnelles | Oui/Non | | Marqué automatiquement pour les bulletins de paie, notes de frais, pièces d'identité |

**Total : 38 colonnes personnalisées, 12 indexées.**

---

## 2.4 Type de contenu

Toutes ces colonnes sont regroupées dans un type de contenu `Document comptable`
(parent : `Document`, `0x0101`). Deux raisons concrètes :

- il se déploie sur d'autres bibliothèques sans recréer 38 colonnes à la main ;
- il permettra plus tard un type dérivé `Document comptable — paie` avec des règles de rétention plus
  strictes, sans toucher à l'existant.

Les colonnes sont créées comme **colonnes de site** (`Add-PnPField -Group "DocFlow Compta"`), pas
comme colonnes de liste — c'est ce qui rend le type de contenu réutilisable et les propriétés gérées
de recherche stables entre bibliothèques.

---

## 2.5 Vues

| Vue | Filtre | Colonnes | Tri |
|---|---|---|---|
| **À vérifier** *(défaut)* | `DocStatutTraitement = À vérifier` | Nom, Client, Type, Expéditeur, Date réception, Montant TTC | Date réception ↓ |
| **Tout le fonds** | — | Nom, Année, Client, Type, Date réception | Date réception ↓ |
| **Non classés** | `DocClientTexte` vide **ou** `DocTypeDocument = Non déterminé` | Nom, Expéditeur, Objet, Lien mail | Date réception ↑ |
| **En erreur** | `DocStatutTraitement = En erreur` | Nom, Expéditeur, Lien mail, Statut | Date capture ↓ |
| **Échéances 30 jours** | `FactDateEcheance ≤ [Aujourd'hui]+30` et `≠ vide` | Fournisseur, N° facture, TTC, Échéance | Échéance ↑ |
| **Indexation en attente** | `DocIndexEtat ≠ Indexé` | Nom, État, Date capture | Date capture ↑ |

Toutes les vues filtrantes s'appuient sur une colonne indexée : c'est ce qui garantit qu'elles
continueront de fonctionner au-delà des 5 000 éléments. Une vue filtrée sur une colonne non indexée
tombe en erreur `Seuil de la vue de liste dépassé` — silencieusement, du jour au lendemain, dès que
le compteur passe 5 000. Cette contrainte a dicté le choix des 12 index.

---

## 2.6 Liste `Clients`

| Nom interne | Type | Rôle |
|---|---|---|
| `Title` | Texte | Raison sociale — c'est la valeur affichée par la colonne de recherche |
| `CliCode` | Texte | Code dossier interne |
| `CliDomaines` | Note | Domaines mail, un par ligne : `dupont-sarl.fr`. **Règle de rattachement n° 1** |
| `CliEmails` | Note | Adresses exactes, un par ligne. **Règle n° 2**, prioritaire sur le domaine |
| `CliSiren` | Texte (9) | |
| `CliDossierUrl` | Lien | Chemin cible dans la bibliothèque |
| `CliActif` | Oui/Non | Un client inactif n'est plus proposé mais son historique reste |
| `CliRetentionAnnees` | Nombre | Défaut 10, ajustable par client |

Le rattachement se fait dans cet ordre : adresse exacte → domaine → mot-clé dans l'objet →
`_NON CLASSE`. Le domaine seul ne suffit jamais : un cabinet reçoit des factures de `orange.fr` pour
douze clients différents, et c'est le corps du mail ou le compte client sur la facture qui tranche.
D'où l'existence de `CliEmails`, plus spécifique, évalué en premier.

---

## 2.7 Liste `ReglesClassification`

Externaliser les règles ici plutôt que de les coder dans le flux est le meilleur investissement du
projet : ajouter un fournisseur devient une ligne saisie en 20 secondes, sans ouvrir Power Automate,
sans republier, sans risque de régression.

| Nom interne | Type | Rôle |
|---|---|---|
| `Title` | Texte | Nom de la règle |
| `RegChampCible` | Choix | `Objet` / `Expéditeur` / `Nom de fichier` / `Texte extrait` |
| `RegMotsCles` | Note | Un motif par ligne, insensible à la casse et aux accents |
| `RegTypeDocument` | Choix | Type à appliquer |
| `RegClient` | Recherche → `Clients` | Rattachement forcé (optionnel) |
| `RegPriorite` | Nombre | Ordre d'évaluation croissant, la première qui matche gagne |
| `RegActif` | Oui/Non | |

Jeu de règles initial créé par le script de provisioning :

| Priorité | Champ | Motifs | Type |
|---|---|---|---|
| 10 | Objet | `facture`, `invoice`, `FA-`, `FACT` | Facture fournisseur |
| 20 | Objet | `relevé`, `releve de compte`, `extrait de compte` | Relevé bancaire |
| 30 | Objet | `note de frais`, `frais de déplacement` | Note de frais |
| 40 | Objet | `bulletin de paie`, `fiche de paie`, `bulletin de salaire` | Bulletin de paie |
| 50 | Objet | `TVA`, `CA3`, `liasse`, `déclaration` | Déclaration fiscale |
| 60 | Expéditeur | `@urssaf.fr`, `@impots.gouv.fr`, `@dgfip` | Courrier administratif |
| 70 | Texte extrait | `TVA sur les débits`, `Montant total TTC` | Facture fournisseur |
| 999 | — | *(défaut)* | Non déterminé |

---

## 2.8 Liste `JournalTraitement`

Une ligne par étape significative. C'est la boîte noire : sans elle, un échec dans une boucle
`Apply to each` de 40 pièces jointes est indébuggable.

| Nom interne | Type | Idx | Rôle |
|---|---|---|:--:|---|
| `Title` | Texte | ✔ | `CorrelationId` du run — **relie toutes les lignes d'un même traitement** |
| `JrnFlux` | Texte | | Nom du flux |
| `JrnEtape` | Texte | | `Contrôle`, `Extraction`, `Stockage`, `Indexation`… |
| `JrnNiveau` | Choix | ✔ | `Info` / `Avertissement` / `Erreur` |
| `JrnMessage` | Note | | Message lisible par un humain |
| `JrnDetailTechnique` | Note | | Corps de l'erreur du connecteur, code HTTP |
| `JrnMailMessageId` | Texte | ✔ | Pour recouper avec la bibliothèque |
| `JrnMailWebLink` | Lien | | **Lien direct vers le mail à traiter à la main** |
| `JrnFichier` | Texte | | Nom de la PJ concernée |
| `JrnStatutReprise` | Choix | ✔ | `À reprendre` / `Repris` / `Ignoré` / `Sans objet` |
| `JrnTentatives` | Nombre | | Incrémenté à chaque reprise ; au-delà de 3, on arrête et on alerte |
| `JrnDateEvenement` | Date et heure | ✔ | |

Rétention : purge automatique des lignes `Info` de plus de 90 jours par le flux `04-supervision`. Les
lignes `Erreur` sont conservées 3 ans — c'est aussi une trace d'auditabilité.

---

## 2.9 Liste `ImportsHistoriques`

Suivi des campagnes d'import rétroactif, pour savoir précisément ce qui a été repris et reprendre là
où l'on s'est arrêté.

| Nom interne | Type | Rôle |
|---|---|---|
| `Title` | Texte | Libellé de la campagne |
| `ImpDateDebut` / `ImpDateFin` | Date | Plage traitée |
| `ImpDossier` | Texte | Dossier Outlook source |
| `ImpNbMailsLus` / `ImpNbFichiers` / `ImpNbDoublons` / `ImpNbErreurs` | Nombre | Compteurs |
| `ImpStatut` | Choix | `En cours` / `Terminé` / `Interrompu` / `Échec` |
| `ImpCurseur` | Texte | Dernier `receivedDateTime` traité — **permet la reprise exacte après interruption** |
| `ImpJournalUrl` | Lien | Fichier log détaillé déposé dans `_LOGS` |

---

## 2.10 Paramètres de bibliothèque

| Paramètre | Valeur | Raison |
|---|---|---|
| Versioning majeur | Activé, 50 versions | Restauration après écrasement accidentel |
| Corbeille | 93 jours (défaut) + 2e étape | Filet de sécurité en cas de suppression massive |
| Extraction obligatoire | **Désactivée** | Un fichier extrait bloque l'écriture des métadonnées par le flux |
| Approbation de contenu | Désactivée | Le statut est porté par `DocStatutTraitement` |
| Types de contenu | Activés | Nécessaire pour `Document comptable` |
| Attention aux téléchargements | Étiquette de confidentialité au niveau du site | Voir [06 — Sécurité](06-securite-rgpd.md) |
| Colonne `Title` | Non obligatoire | Un titre vide ne doit jamais faire échouer une écriture |
| Indexation par la recherche | Autorisée | Requise pour le palier 0 |

---

## 2.11 Propriétés gérées de recherche (palier 0 et 1)

Pour que la recherche SharePoint puisse **filtrer et trier** sur ces colonnes, il ne suffit pas
qu'elles existent : il faut mapper les propriétés analysées vers des propriétés raffinables dans le
schéma de recherche du site (`Paramètres du site > Schéma de recherche`).

| Propriété raffinable | Propriété analysée source | Usage |
|---|---|---|
| `RefinableString00` | `ows_DocTypeDocument` | Facette « Type de document » |
| `RefinableString01` | `ows_DocClientTexte` | Facette « Client » |
| `RefinableString02` | `ows_MailExpediteurAdresse` | Filtre expéditeur |
| `RefinableString03` | `ows_DocExtension` | Filtre format |
| `RefinableString04` | `ows_FactNumero` | Recherche exacte n° de facture |
| `RefinableDate00` | `ows_MailDateReception` | Tri et plage de dates |
| `RefinableDate01` | `ows_FactDateEcheance` | Filtre échéances |
| `RefinableDecimal00` | `ows_FactMontantTTC` | Fourchette de montant |

⚠️ **Une réindexation complète de la bibliothèque est nécessaire après tout mappage** (`Paramètres de
la bibliothèque > Paramètres avancés > Réindexer`), et elle prend de quelques minutes à plusieurs
heures. À faire avant de charger l'historique, jamais après.

---

Suite : [03 — Flux Power Automate](03-flux-power-automate.md)

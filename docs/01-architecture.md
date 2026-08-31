# 01 — Architecture générale

## 1.1 Principe directeur

Un seul objectif gouverne toute la conception : **rendre le contenu d'un PDF interrogeable en moins
de deux secondes, quelques secondes après son arrivée dans Outlook.**

Trois conséquences architecturales en découlent, et elles expliquent tous les choix qui suivent :

1. **L'extraction de texte est faite à l'ingestion, pas à la recherche.** On ne peut pas ouvrir 8 000
   PDF au moment où l'utilisateur tape sa requête. Le texte est extrait une fois, à l'arrivée, et
   stocké.
2. **L'indexation est *poussée*, pas *aspirée*.** Un moteur qui « passe de temps en temps » (crawl
   SharePoint, indexeur planifié) introduit une latence non contractuelle. Le flux d'ingestion pousse
   lui-même le document dans l'index et ne se termine que lorsque l'index a confirmé la prise en
   compte.
3. **Le stockage et l'index sont deux choses différentes.** SharePoint reste la source de vérité
   (fichier, permissions, rétention, conformité). L'index ne contient que ce qu'il faut pour
   retrouver et pré-afficher. Si l'index est perdu, il se reconstruit à partir de SharePoint.

## 1.2 Vue d'ensemble

```
┌──────────────┐
│   Outlook    │  Boîte du cabinet
│  (Exchange)  │
└──────┬───────┘
       │ ① déclencheur « À la réception d'un e-mail (V3) »
       │    + import historique via Microsoft Graph
       ▼
┌───────────────────────────────────────────────────────────────┐
│  Power Automate — 01-ingestion-mail (flux parent)             │
│                                                               │
│  ② Filtres : dossier, expéditeur, PJ présentes                │
│  ③ Anti-rejeu : InternetMessageId déjà traité ?               │
│  ④ Pour chaque pièce jointe → flux enfant 01b-traiter-fichier │
│  ⑤ Corps du mail → fichier .txt + colonne MailCorpsTexte      │
│  ⑥ En cas d'échec : journalisation + poursuite (pas d'arrêt)  │
└──────┬───────────────────────────────┬────────────────────────┘
       │                               │
       │ ⑦ contrôle & extraction       │ ⑨ journal
       ▼                               ▼
┌────────────────────────┐    ┌──────────────────────┐
│ Azure AI Document      │    │ Liste                │
│ Intelligence           │    │ JournalTraitement    │
│  • prebuilt-read (OCR) │    │  (1 ligne / étape)   │
│  • prebuilt-invoice    │    └──────────┬───────────┘
│    (n°, HT, TVA, TTC)  │               │
└──────────┬─────────────┘               │ ⑩ 07h30
           │                             ▼
           │ ⑧ écriture         ┌──────────────────────┐
           ▼                    │ 04-supervision       │
┌──────────────────────────┐    │ e-mail récapitulatif │
│ SharePoint Online        │    │ + liens vers les     │
│ /sites/CabinetCompta     │    │   mails en échec     │
│                          │    └──────────────────────┘
│ DocumentsComptables/     │
│   2026/DUPONT SARL/      │
│     Factures/            │
│   Référentiels: Clients, │
│   RèglesClassification   │
└──────────┬───────────────┘
           │ ⑪ push immédiat (REST /docs/index)
           ▼
┌──────────────────────────┐         ┌───────────────────────────┐
│ Azure AI Search          │◄────────│ Power Automate            │
│  index « documents-compta»│  ⑫     │ 03-recherche-documents    │
│  analyseur fr.microsoft  │─────────►│ (appelé par Power Apps)   │
│  facettes + surlignage   │ résultats└───────────┬───────────────┘
└──────────────────────────┘                     │
                                                 ▼
                                    ┌───────────────────────────┐
                                    │ Power Apps « DocFlow »    │
                                    │  Recherche | Résultats    │
                                    │  Détail + aperçu PDF      │
                                    │  Import manuel | Erreurs  │
                                    └───────────────────────────┘
```

## 1.3 Rôle de chaque composant

| Composant | Rôle | Pourquoi celui-là |
|---|---|---|
| **Office 365 Outlook (connecteur)** | Déclencheur temps réel + lecture des PJ | Seul connecteur natif qui expose `contentBytes` sans appel supplémentaire |
| **Microsoft Graph (script PS)** | Import de masse rétroactif | Power Automate est bridé (pagination, throttling) pour 20 000 mails ; Graph avec `$top=100` + `@odata.nextLink` avale la boîte entière |
| **Power Automate** | Orchestration, règles métier, gestion d'erreurs | Sans code, journalisable, redémarrable ; flux enfants pour la réutilisation |
| **SharePoint Online** | Stockage, métadonnées, permissions, rétention, versioning | Source de vérité, couvert par le contrat M365 (RGPD, résidence UE) |
| **Azure AI Document Intelligence** | Extraction de texte + OCR + champs de facture | Le seul moyen d'atteindre le contenu d'un PDF scanné ; les données ne sont pas conservées ni utilisées pour l'entraînement |
| **Azure AI Search** | Index plein texte, facettes, ranking, surlignage | Latence de requête en dizaines de ms sur 100 000 docs ; indexation push = disponible immédiatement |
| **Power Apps (canvas)** | Interface unique | Aperçu PDF intégré, mobile + desktop, gouvernance M365 |

## 1.4 Les cinq flux

| Flux | Déclencheur | Rôle |
|---|---|---|
| `01-ingestion-mail` | Nouvel email Outlook | Chef d'orchestre de la capture temps réel |
| `01b-traiter-fichier` | Appelé (flux enfant) | Traite **un** fichier : contrôles, extraction, stockage, indexation |
| `02-import-historique` | Bouton Power Apps / manuel | Rejoue une plage de dates de la boîte mail |
| `03-recherche-documents` | Power Apps | Interroge l'index et renvoie le JSON des résultats |
| `04-supervision` | Planifié 07h30 | Récapitulatif des échecs + contrôle de cohérence index/SharePoint |

Le découpage parent/enfant n'est pas cosmétique : il permet à `01-ingestion-mail`,
`02-import-historique` et au dépôt manuel depuis Power Apps de partager **exactement** la même
logique de traitement. Une règle de classement corrigée l'est pour les trois chemins d'entrée.

## 1.5 Idempotence — la propriété qui rend tout rejouable

Chaque document reçoit deux identifiants :

- `MailInternetMessageId` — identifiant RFC 5322 du message, stable et unique ; il survit au
  déplacement du mail entre dossiers.
- `DocHash` — SHA-256 du contenu binaire du fichier.

Avant toute écriture, le flux vérifie `DocHash`. Conséquence pratique : **on peut relancer l'import
historique autant de fois qu'on veut**, sur des plages qui se recouvrent, sans créer un seul doublon.
C'est ce qui rend la reprise sur incident triviale — on relance, point.

> **Note d'implémentation.** Power Automate n'a pas de fonction de hachage native. Deux options,
> détaillées en [§3.6](03-flux-power-automate.md#36-déduplication) : une Azure Function de 15 lignes
> (recommandé, exact) ou une clé composite `InternetMessageId + nom + taille` (sans coût, suffisante
> à 99 % mais aveugle au même fichier renvoyé sous un autre nom).

## 1.6 Paliers de déploiement

La solution s'installe par paliers, ce qui permet de démarrer sans Azure et d'y venir quand le volume
le justifie.

| Palier | Volume cible | Composants | Coût mensuel indicatif |
|---|---|---|---|
| **0 — SharePoint seul** | < 2 000 docs, PDF nativement textuels | SharePoint + Power Automate + Power Apps | Inclus dans M365 Business Standard |
| **1 — + OCR** | PDF scannés présents | ajout Document Intelligence, texte OCR stocké dans la colonne `DocTexteExtrait` (indexée par le crawl SharePoint) | ~1 à 3 € / 1 000 pages |
| **2 — + Azure AI Search** *(recommandé)* | > 3 000 docs, exigence « instantané » | ajout index push | ~75 € (niveau Basic) |

Les paliers sont additifs : on ne réécrit rien en passant de 0 à 2. C'est la raison pour laquelle
Power Apps n'interroge **jamais** le moteur directement — il appelle toujours
`03-recherche-documents`, qui encapsule le backend. Changer de moteur = modifier un flux, zéro
modification dans l'application.

## 1.7 Ce que la solution ne fait pas

À poser clairement avant de démarrer :

- Elle ne remplace pas un logiciel comptable et ne fait aucune écriture comptable. Les montants
  extraits par `prebuilt-invoice` sont des **aides à la recherche**, pas des données de production —
  ils sont toujours affichés avec leur indice de confiance.
- Elle ne traite pas les PJ chiffrées par mot de passe (elles sont journalisées comme
  `A traiter manuellement`).
- Elle n'archive pas les mails eux-mêmes au format `.eml` en standard (option activable, voir
  [§9.5](09-import-outlook.md)) : elle conserve le corps en texte et un lien profond vers le message
  dans Outlook.

---

Suite : [02 — Modèle de données SharePoint](02-modele-donnees-sharepoint.md)

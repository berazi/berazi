# Flux Power Automate

Définitions des cinq flux de DocFlow Compta. La logique pas à pas et les règles de gestion d'erreurs
sont documentées dans [`docs/03`](../docs/03-flux-power-automate.md) — ce dossier contient les
définitions techniques.

| Dossier | Flux | Déclencheur |
|---|---|---|
| `01-ingestion-mail/` | Capture temps réel | Nouvel e-mail Outlook |
| `01-ingestion-mail/enfant-traiter-fichier.json` | Traitement d'un fichier (flux enfant) | Appelé |
| `02-import-historique/` | Reprise d'une plage de dates | Power Apps |
| `03-recherche-documents/` | Recherche plein texte | Power Apps |
| `04-supervision/` | Récapitulatif et reprises | Planifié 07h30 |

---

## Ces flux doivent vivre dans une solution

Créez d'abord la solution `DocFlowCompta` (préfixe d'éditeur `dfc`), puis les flux **à l'intérieur**.
Un flux créé dans « Mes flux » ne peut ni appeler un flux enfant, ni utiliser une référence de
connexion, ni être exporté proprement vers la production — le point est développé en
[`docs/03 §3.1`](../docs/03-flux-power-automate.md#31-prérequis--travailler-dans-une-solution).

## Références de connexion à créer

| Nom logique | Connecteur | Compte |
|---|---|---|
| `dfc_sharepointonline` | SharePoint | `svc-docflow@…` |
| `dfc_office365` | Office 365 Outlook | `svc-docflow@…` |
| `dfc_office365users` | Office 365 Users | `svc-docflow@…` |
| `dfc_keyvault` | Azure Key Vault | identité managée |

Le connecteur **HTTP** (appels Document Intelligence et Azure AI Search) est premium et ne nécessite
pas de référence de connexion, mais exige une licence Power Automate Premium.

## Variables d'environnement

Les onze variables sont listées dans [`config/settings-modele.json`](../config/settings-modele.json).
Elles sont surchargées à l'import par environnement — c'est ce qui évite d'avoir une URL de site
codée en dur dans quarante actions.

Les **clés d'API ne sont pas des variables d'environnement** : elles vont dans Key Vault, lues par
l'action `Azure Key Vault — Obtenir un secret`. Une variable d'environnement est lisible par tout
créateur ayant accès à la solution.

## Importer une définition

Les fichiers `definition.json` de ce dossier sont des définitions de workflow (schéma Logic Apps),
pas des paquets de solution complets. Deux façons de les utiliser :

1. **Recommandée** — créer le flux dans l'éditeur Power Automate en suivant
   [`docs/03`](../docs/03-flux-power-automate.md), et se servir de ces fichiers comme référence pour
   les expressions exactes (elles sont le plus souvent la partie pénible).
2. **Rapide** — créer un flux vide dans la solution, puis coller le contenu de `actions` via l'éditeur
   de code (`…` → `Peek code` ne permet pas l'édition ; passer par un export/import de solution
   non gérée dont on remplace `definition.json` avant réimport).

Dans les deux cas, **les connexions doivent être rebindées après import** : les identifiants de
connexion sont propres à chaque environnement et ne se transfèrent jamais.

## Ordre d'activation

`01b-traiter-fichier` → `03-recherche` → `02-import` → `04-supervision` → `01-ingestion-mail`.

Le flux d'ingestion est activé **en dernier** parce qu'il appelle les autres. Activé trop tôt, il
échoue sur chaque mail reçu pendant l'installation, et ces mails-là ne sont pas rejoués tout seuls.

## Réglages à vérifier après import

| Réglage | Où | Valeur |
|---|---|---|
| Concurrence du déclencheur | `01-ingestion-mail` | 5 |
| Parallélisme `Apply to each` sur les PJ | `01-ingestion-mail` | **1** (voir docs/03 §3.2) |
| Politique de nouvelle tentative | actions SharePoint et HTTP | Exponentiel, 4 tentatives, PT10S |
| Délai d'expiration | actions Document Intelligence | PT5M |
| Notification de propriétaire | les 5 flux | Activée |

# Application Power Apps — DocFlow Compta

Formules Power Fx prêtes à coller. La conception des écrans, les contrôles à créer et les
justifications des choix sont dans [`docs/05`](../docs/05-power-apps.md).

| Fichier | Contenu |
|---|---|
| `formules/App.fx` | `App.OnStart`, `App.OnError`, formules nommées (`App.Formulas`) |
| `formules/scrRecherche.fx` | Écran principal : recherche, facettes, galerie, volet Détail, aperçu PDF |
| `formules/scrImport-scrAnomalies.fx` | Import Outlook, dépôt manuel, file de traitement des anomalies |

## Sources de données à ajouter

| Source | Type |
|---|---|
| `DocumentsComptables` | SharePoint (bibliothèque) |
| `Clients`, `ParametresApplication`, `ImportsHistoriques`, `JournalTraitement` | SharePoint (listes) |
| `DocFlow-RechercheDocuments` | Flux `03-recherche-documents` |
| `DocFlow-ImportHistorique` | Flux `02-import-historique` |
| `DocFlow-TraiterFichier` | Flux `01b-traiter-fichier` |
| `DocFlow-ObtenirContenu` | Flux d'aperçu (renvoie le fichier en base64) |
| `DocFlow-ReindexerDocument`, `DocFlow-ReindexerLot` | Flux de réindexation |
| `DocFlow-Autocompletion` | Flux d'autocomplétion (facultatif) |

## Contrôles particuliers

| Contrôle | Où | Réglage |
|---|---|---|
| **Visionneuse PDF** | `pdfApercu` | `Document` alimenté par une chaîne `data:application/pdf;base64,…`. Passer l'URL SharePoint directement échoue le plus souvent : l'iframe ne porte pas le cookie d'authentification, et l'utilisateur voit un cadre vide sans message |
| **Texte HTML** | `htmExtrait` | Obligatoire pour rendre le surlignage `<mark>` renvoyé par le moteur. Un contrôle `Label` afficherait les balises |
| **Minuteur** | `tmrDebounce` | `Duration 450`, `Repeat false`, `AutoStart false`. Seul mécanisme d'attente non bloquante de Power Apps |
| **Pièces jointes** | `attPieces` | Détaché de tout formulaire, pour le dépôt manuel |

## Fonctionnalité à activer

`Paramètres > Fonctionnalités à venir > Formules nommées` — requis par le bloc `App.Formulas`
de `App.fx`. Sans cette option, les formules nommées ne sont pas reconnues.

Activer aussi le **chargement différé des écrans** (même menu) : c'est ce qui maintient le démarrage
sous 3 secondes quand l'application grossit.

## Le principe qui gouverne les performances

L'application **n'interroge jamais le moteur de recherche directement** : elle appelle
`DocFlow-RechercheDocuments`, qui encapsule le backend.

Deux bénéfices, et ils comptent autant l'un que l'autre :

- **plus aucun problème de délégation** — le tri, le filtrage et la pagination sont faits côté
  serveur, la galerie ne reçoit jamais plus de 25 lignes ;
- **le moteur peut changer** — passer de SharePoint natif à Azure AI Search se fait en basculant une
  variable d'environnement, sans toucher une seule ligne de Power Fx.

## Partage

Vous : `Peut modifier`. L'assistant : `Peut utiliser` — pas `Peut modifier`. Un créateur peut
consulter les connexions et contourner la logique de l'écran.

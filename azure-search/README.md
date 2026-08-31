# Azure AI Search — configuration

## Mode retenu : push (sans indexeur)

`index.json` définit l'index interrogé par l'application. Il est alimenté **en push** par le flux
`01b-traiter-fichier` et par `Import-OutlookHistorique.ps1`, qui appellent
`POST /indexes/documents-compta/docs/index` juste après l'écriture du fichier dans SharePoint.

C'est ce qui garantit qu'un document est cherchable dès que le flux se termine, sans dépendre d'un
crawl ni d'une planification — le point développé dans
[`docs/04`](../docs/04-recherche-fulltext.md#43-le-point-sur-le-délai-de-crawl).

## Déploiement

```powershell
../scripts/azure/Deploy-AzureAISearch.ps1 `
    -ServiceName "docflow-compta" `
    -ResourceGroup "rg-docflow" `
    -Region "francecentral"
```

Ou directement en REST :

```bash
curl -X PUT "https://docflow-compta.search.windows.net/indexes/documents-compta?api-version=2024-07-01" \
     -H "Content-Type: application/json" \
     -H "api-key: $SEARCH_ADMIN_KEY" \
     --data-binary @index.json
```

## Points du schéma qui méritent une explication

| Décision | Raison |
|---|---|
| `id` = SHA-256 du fichier | L'idempotence de l'index découle de celle du flux : `mergeOrUpload` sur le même hash met à jour, ne duplique pas |
| `contenu` en `retrievable: false` | Le moteur cherche dedans mais l'API ne renvoie jamais le texte intégral — seulement les extraits surlignés. Réduction gratuite de la surface d'exposition (docs/06 §6.2) |
| `analyzer: fr.microsoft` | Lemmatisation française : « facture » trouve « factures », « facturation », « facturé » |
| `analyzer: keyword` sur `client`, `expediteurAdresse`, `numeroFacture` | Valeurs à correspondance exacte. Un analyseur linguistique découperait `F2026-0142` en morceaux |
| `defaultScoringProfile` | Appliqué même si la requête ne le précise pas — évite qu'un appel oublié dégrade silencieusement la pertinence |
| Fonction `freshness` P365D | À contenu équivalent, un document récent remonte. C'est le comportement attendu dans un cabinet |
| `montantTTC` facetable | Permet des tranches de montant côté interface |

## Variante « pull » (annexe)

`datasource.json`, `skillset.json` et `indexer.json` décrivent l'alternative par indexeur : Azure AI
Search va lui-même chercher les fichiers et applique un skillset OCR.

Elle est fournie pour comparaison et pour les scénarios de reprise en masse, mais **elle n'est pas le
mode nominal** : la planification minimale d'un indexeur est de 5 minutes, ce qui réintroduit
exactement la latence que le mode push élimine.

Un usage légitime de cette variante : la reconstruction initiale d'un très gros fonds déjà présent
dans SharePoint, où la latence n'a pas d'importance et où l'on préfère ne pas écrire de script.

## Requête émise par le flux de recherche

Voir [`docs/04 §4.5`](../docs/04-recherche-fulltext.md#45-requête-type-émise-par-le-flux-de-recherche).

## Sauvegarde

Aucune. L'index est **entièrement reconstructible** depuis SharePoint, et le texte extrait est
conservé dans la colonne `DocTexteExtrait` — une reconstruction ne rappelle donc pas l'OCR et ne coûte
rien. Procédure : [`docs/08 §8.5`](../docs/08-maintenance.md#85-reconstruction-complète-de-lindex).

# 04 — Recherche plein texte : SharePoint natif ou Azure AI Search ?

Question posée : *« Le moteur natif de SharePoint est-il suffisant ou dois-je intégrer Azure AI
Search pour garantir des performances instantanées sur des milliers de documents ? »*

---

## 4.1 Réponse directe

**Le moteur SharePoint est suffisant si — et seulement si — vos trois conditions suivantes sont
vraies :**

1. vos PDF contiennent du texte natif (générés par un logiciel, pas scannés) ;
2. vous acceptez un délai de plusieurs minutes à plusieurs heures entre l'arrivée du fichier et sa
   disponibilité dans la recherche ;
3. vous restez sous ~5 000 documents et vous n'avez pas besoin de facettes riches ni de tri par
   pertinence métier.

**Dans votre cas — comptable, factures fournisseurs — la condition n° 1 tombe presque
systématiquement.** Une part significative des pièces reçues par un cabinet sont des scans : PDF
produits par un copieur, photos de tickets, relevés numérisés. Le crawl SharePoint applique un
iFilter qui lit le flux texte du PDF ; **il n'applique aucun OCR**. Un PDF scanné est donc indexé avec
un contenu vide : il n'est pas « mal trouvé », il est **structurellement introuvable**, et rien dans
l'interface ne le signale. C'est le point qui tranche le débat, bien avant la question des
performances.

**Recommandation : Azure AI Search, niveau Basic, en indexation push, alimenté par le texte extrait
par Azure AI Document Intelligence.** Coût d'ordre de grandeur : 75–90 € HT/mois pour le service de
recherche, plus quelques euros d'OCR — à vérifier sur la grille tarifaire Azure de votre région, les
prix évoluent.

Et si le budget doit attendre : démarrez au **palier 1** (OCR + stockage du texte dans la colonne
`DocTexteExtrait`, indexée par SharePoint). Vous récupérez déjà la recherche sur les scans avec la
seule dépense d'OCR, et vous basculerez plus tard sans rien réécrire dans l'application.

---

## 4.2 Comparaison point par point

| Critère | SharePoint Search (natif) | Azure AI Search (Basic, push) |
|---|---|---|
| **Contenu des PDF textuels** | ✅ Oui, iFilter natif | ✅ Oui |
| **Contenu des PDF scannés (OCR)** | ❌ **Non** | ✅ Oui (via Document Intelligence ou skillset OCR) |
| **Délai de disponibilité** | ⚠️ Crawl continu : 5 min à plusieurs heures. **Aucun SLA**, aucun moyen de forcer un crawl à la demande sur SharePoint Online | ✅ **Push synchrone** : le document est interrogeable dès le retour 200 de l'API, soit ~1 s |
| **Latence de requête, 10 000 docs** | 300 ms – 2 s, variable selon la charge du tenant | 20–80 ms, stable |
| **Latence de requête, 100 000 docs** | Se dégrade, dépend du tenant | Inchangée |
| **Pertinence / ranking** | Boîte noire, non paramétrable finement | Profils de score paramétrables (booster la récence, le n° de facture, le client) |
| **Recherche sémantique** | ❌ | ✅ `semanticConfiguration` (inclus à partir d'un certain quota, puis facturé) |
| **Facettes** | Limitées, via les `Refinable*` mappées à la main | ✅ Natives sur tout champ `facetable` |
| **Surlignage des extraits** | `HitHighlightedSummary`, peu contrôlable | ✅ `highlight`, `highlightPreTag/PostTag` paramétrables |
| **Correction orthographique** | Limitée | ✅ `queryLanguage=fr-fr` + `speller=lexicon` |
| **Autocomplétion** | ❌ | ✅ `suggesters` + `/docs/autocomplete` |
| **Analyse linguistique française** | Correcte | ✅ `fr.microsoft` : lemmatisation (« facture » trouve « factures », « facturation ») |
| **Reconstruction de l'index** | Impossible à piloter (réindexation = demande, délai non maîtrisé) | ✅ Reconstruction complète scriptée en quelques minutes |
| **Coût direct** | 0 € (inclus M365) | ~75–90 € HT/mois (Basic) |
| **Coût indirect** | 0 € | Un service Azure à gérer : abonnement, RBAC, sauvegardes, veille de sécurité |
| **Résidence des données** | Tenant M365 (France si configuré) | À choisir explicitement : **France Central** ou **West Europe** |
| **Quotas Basic** | — | 15 index, 2 Go de stockage, 3 réplicas max |

---

## 4.3 Le point sur le délai de crawl

C'est le malentendu le plus fréquent sur SharePoint Online, et il vaut la peine d'être posé
précisément.

SharePoint Online utilise un **crawl continu**. Microsoft ne publie aucun engagement de délai. En
pratique observée : quelques minutes sur un tenant peu chargé, jusqu'à plusieurs heures lors des pics
ou après un import massif. Surtout, **il n'existe aucune API pour forcer l'indexation d'un document
donné**. L'option « Réindexer la bibliothèque » place une demande dans une file, sans priorité et
sans retour d'état.

Conséquence opérationnelle concrète : votre client vous appelle, vous demande la facture qu'il vient
de vous envoyer, vous la cherchez — elle n'est pas là. Elle est bien stockée, bien classée, mais pas
encore indexée. Ce scénario est **inévitable** avec le crawl et **impossible** avec le mode push, où
le flux ne se termine que lorsque l'index a confirmé.

C'est cette garantie, plus que la latence de requête, qui justifie Azure AI Search dans un usage
professionnel intensif.

---

## 4.4 Configuration recommandée pour une indexation immédiate

### Architecture retenue : push, sans indexeur

```
Fichier reçu
   │
   ├─► SharePoint (stockage, source de vérité)
   │
   └─► Document Intelligence (prebuilt-read → texte + OCR)
          │
          └─► POST /indexes/documents-compta/docs/index
                { "value": [ { "@search.action": "mergeOrUpload", ... } ] }
                    │
                    └─► 200 OK → DocIndexEtat = « Indexé »
```

**Pourquoi pas l'indexeur SharePoint d'Azure AI Search ?** Il existe (connecteur SharePoint Online),
mais : il est en préversion, sa planification minimale est de 5 minutes — on réintroduit exactement la
latence qu'on cherchait à éliminer —, et il ne remonte que les métadonnées qu'il sait mapper. Le mode
push met le flux d'ingestion en position de garant : il sait, à la seconde, si le document est
cherchable. On échange un peu de logique de flux contre une garantie forte.

### Paramètres de service

| Paramètre | Valeur | Justification |
|---|---|---|
| Niveau | **Basic** | 2 Go suffisent largement : seul le texte est indexé, pas les fichiers. 50 000 documents de 30 Ko de texte ≈ 1,5 Go |
| Région | **France Central** (ou West Europe) | Résidence UE, cohérence RGPD avec le tenant M365 |
| Réplicas | 1 | Un seul utilisateur + un assistant. Passer à 2 uniquement si un SLA de lecture est requis |
| Partitions | 1 | |
| Authentification | **Identité managée + RBAC** | Évite les clés d'API en circulation. Rôles `Search Index Data Contributor` (flux d'écriture) et `Search Index Data Reader` (flux de recherche) |
| Accès réseau | Public avec pare-feu IP, ou Private Endpoint | Le Private Endpoint impose une passerelle de données locale pour Power Automate : à ne retenir que si l'exigence est formelle |

### Schéma d'index

Défini dans [`azure-search/index.json`](../azure-search/index.json). Les décisions notables :

| Champ | Type | Attributs | Pourquoi |
|---|---|---|---|
| `id` | String | key | Le SHA-256 du fichier — l'idempotence côté index découle directement de celle du flux |
| `contenu` | String | searchable, analyzer `fr.microsoft` | Le texte extrait. **Non `retrievable`** : on ne renvoie jamais 200 Ko de texte au client, seulement le surlignage |
| `mailObjet`, `mailCorps` | String | searchable, `fr.microsoft` | |
| `nomFichier` | String | searchable, retrievable | |
| `client`, `typeDocument`, `extension` | String | filterable, **facetable**, sortable | Les trois facettes de l'interface |
| `expediteurAdresse` | String | filterable, facetable, searchable (analyzer `keyword`) | Recherche exacte d'une adresse |
| `dateReception` | DateTimeOffset | filterable, sortable, facetable | |
| `annee` | Int32 | filterable, facetable | |
| `montantTTC` | Double | filterable, sortable | Fourchettes de montant |
| `numeroFacture` | String | searchable (`keyword`), filterable | |
| `confidentialite` | String | filterable | Réservé à un futur filtrage de sécurité |
| `sharePointUrl`, `itemId`, `mailWebLink` | String | retrievable seulement | Navigation, jamais recherchés |

**Profil de score `pertinence-compta`** — pondération : `nomFichier` ×3, `mailObjet` ×2,
`numeroFacture` ×5, `contenu` ×1, plus une fonction `freshness` sur `dateReception` (boost ×2,
horizon 365 jours). Traduction métier : à contenu équivalent, un document récent et un document dont
le numéro correspond exactement remontent en tête. C'est le comportement qu'un comptable attend.

**Suggester `sg-docflow`** sur `nomFichier`, `mailObjet`, `numeroFacture`, `client` → alimente
l'autocomplétion de la barre de recherche.

**Configuration sémantique `sem-docflow`** — titre : `nomFichier`, contenu : `contenu`, `mailCorps`,
mots-clés : `client`, `typeDocument`. Elle permet de répondre à « la facture d'électricité du garage
en mars » sans que l'utilisateur emploie les termes exacts du document.

---

## 4.5 Requête type émise par le flux de recherche

```http
POST https://docflow-compta.search.windows.net/indexes/documents-compta/docs/search?api-version=2024-07-01
Content-Type: application/json

{
  "search": "facture edf mars",
  "queryType": "semantic",
  "semanticConfiguration": "sem-docflow",
  "searchMode": "all",
  "queryLanguage": "fr-fr",
  "speller": "lexicon",
  "scoringProfile": "pertinence-compta",
  "searchFields": "nomFichier,mailObjet,mailCorps,contenu,numeroFacture,expediteurNom",
  "select": "id,nomFichier,client,typeDocument,expediteurNom,expediteurAdresse,mailObjet,dateReception,montantTTC,numeroFacture,sharePointUrl,itemId,mailWebLink",
  "highlight": "contenu,mailObjet",
  "highlightPreTag": "<mark>",
  "highlightPostTag": "</mark>",
  "filter": "annee eq 2026 and client eq 'DUPONT SARL'",
  "facets": ["client,count:15", "typeDocument,count:12", "annee,count:10", "extension,count:8"],
  "top": 25,
  "skip": 0,
  "count": true
}
```

`searchMode: "all"` impose que **tous** les termes soient présents — le défaut (`any`) renvoie tout
document contenant « facture », c'est-à-dire toute la base. Sur un fonds documentaire homogène, c'est
le réglage qui change le plus la qualité perçue.

---

## 4.6 Équivalent SharePoint natif (paliers 0 et 1)

Si vous restez sans Azure, le flux `03-recherche-documents` interroge l'API de recherche SharePoint
via `Envoyer une requête HTTP à SharePoint` :

```
_api/search/query
  ?querytext='facture edf AND path:"https://moncabinet.sharepoint.com/sites/CabinetCompta/DocumentsComptables"'
  &selectproperties='Title,Path,Write,Author,RefinableString00,RefinableString01,RefinableString02,RefinableDate00,HitHighlightedSummary'
  &refiners='RefinableString00,RefinableString01'
  &rowlimit=25
  &startrow=0
  &sortlist='RefinableDate00:descending'
  &clienttype='ContentSearchRegular'
```

Le flux normalise la réponse dans **exactement le même schéma JSON** que la variante Azure. C'est ce
qui rend la bascule d'un moteur à l'autre transparente pour Power Apps : on change le corps du flux,
pas une ligne de Power Fx.

Rappel indispensable au palier 1 : le texte OCR doit être écrit dans `DocTexteExtrait`, et cette
colonne doit être mappée dans le schéma de recherche pour être interrogée
(voir [§2.11](02-modele-donnees-sharepoint.md#211-propriétés-gérées-de-recherche-paliers-0-et-1)).
Sans ce mappage, l'OCR est payé et inutilisé.

---

## 4.7 Grille de décision

| Votre situation | Palier |
|---|---|
| < 2 000 docs, aucun scan, budget zéro | **0** — SharePoint natif |
| Des scans, budget serré, latence tolérée | **1** — OCR + `DocTexteExtrait` |
| > 3 000 docs **ou** exigence « je le trouve tout de suite » **ou** facettes/pertinence métier | **2** — Azure AI Search push ✅ *recommandé pour votre usage* |
| > 200 000 docs, plusieurs utilisateurs simultanés | 2 + niveau Standard S1 et 2 réplicas |

---

## 4.8 Coût mensuel estimé du palier 2

| Poste | Hypothèse | Ordre de grandeur |
|---|---|---|
| Azure AI Search Basic | 1 réplica, 1 partition | ~75–90 € |
| Document Intelligence `prebuilt-read` | 1 500 pages/mois | ~2 € |
| Document Intelligence `prebuilt-invoice` | 400 factures/mois | ~4 € |
| Azure Function (hachage) | 3 000 exécutions/mois | 0 € (palier gratuit) |
| Key Vault | quelques milliers d'opérations | < 1 € |
| Power Automate | Inclus M365 ou Premium si connecteur HTTP | 0 à ~15 €/utilisateur |
| **Total** | | **~85–110 € HT/mois** |

⚠️ Un point de licence à vérifier avant de s'engager : **le connecteur HTTP et les connecteurs
personnalisés sont des connecteurs premium**. Ils exigent une licence Power Automate Premium (ou
Power Apps Premium) par utilisateur, y compris pour les flux déclenchés automatiquement. Ce coût
est souvent découvert après coup — vérifiez-le avant l'achat du service Azure, il pèse davantage
dans le total que l'index lui-même.

---

Suite : [05 — Interface Power Apps](05-power-apps.md)

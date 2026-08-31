# 06 — Sécurité, secret professionnel et conformité RGPD

Livrable demandé : *« Configuration stricte des permissions SharePoint : accès réservé uniquement à
moi et à mon assistant désigné. Mesures pour garantir la conformité RGPD et le secret professionnel
lors de l'indexation et du stockage des données sensibles. »*

> ⚠️ **Ce document est une note technique, pas un avis juridique.** Les références réglementaires
> servent à cadrer les paramètres à activer. La qualification exacte de vos traitements (responsable
> ou sous-traitant), la durée de conservation par catégorie de pièce et le contenu de votre registre
> doivent être validés avec votre conseil ou votre instance ordinale. Le paramétrage technique ci-dessous
> est conçu pour être compatible avec les exigences les plus strictes, à ajuster à la baisse si votre
> analyse le permet.

---

## 6.1 Le modèle de permissions

### Principe : deux personnes, deux niveaux, aucune exception

| Qui | Groupe SharePoint | Niveau | Peut |
|---|---|---|---|
| Vous | `DocFlow Propriétaires` | Contrôle total | Tout, y compris supprimer et modifier les permissions |
| Assistant | `DocFlow Contributeurs` | **Niveau personnalisé « Contribuer sans suppression »** | Lire, ajouter, modifier. **Pas supprimer.** Pas de partage |
| Compte de service | `DocFlow Service` | Contribuer | Écriture par les flux uniquement |
| Tout le monde | — | **Aucun** | — |

Le niveau « Contribuer sans suppression » se crée en dupliquant `Contribuer` et en retirant
`Supprimer des éléments`, `Supprimer des versions` et `Gérer les autorisations`. Ce n'est pas de la
méfiance : c'est la reconnaissance qu'une suppression accidentelle de pièce comptable est un
incident de conformité, et que le seul moyen fiable de l'éviter est de retirer le droit.

### Un compte de service dédié pour les connexions

Les connexions Power Automate portent l'identité de celui qui les a créées. Si vous les créez avec
votre compte, l'arrêt de votre compte casse tous les flux, et vos droits complets sont mobilisés en
permanence par l'automatisation.

Créez `svc-docflow@moncabinet.fr` : licence M365 Business Basic + Power Automate Premium, MFA activé,
mot de passe en coffre-fort, **membre de `DocFlow Service` uniquement**. Toutes les références de
connexion de la solution pointent sur lui.

### Restreindre l'accès du compte de service à la seule boîte utile

Un point souvent négligé : par défaut, un accès applicatif à Exchange porte sur **toutes** les boîtes
du tenant. Si l'intégration passe par une application Entra ID (cas du script d'import Graph), il
faut la restreindre explicitement :

```powershell
Connect-ExchangeOnline
New-DistributionGroup -Name "DocFlow-BoitesAutorisees" -Type Security `
    -Members "moi@moncabinet.fr" -ManagedBy "moi@moncabinet.fr"

New-ApplicationAccessPolicy `
    -AppId "<ID application Entra>" `
    -PolicyScopeGroupId "DocFlow-BoitesAutorisees@moncabinet.fr" `
    -AccessRight RestrictAccess `
    -Description "DocFlow — accès limité à la boîte du cabinet"

Test-ApplicationAccessPolicy -Identity "autre@moncabinet.fr" -AppId "<ID application>"
# doit renvoyer AccessCheckResult : Denied
```

Sans cette politique, une permission `Mail.Read` applicative donne accès à l'intégralité des boîtes de
l'organisation. Avec elle, la portée est réduite à une seule — et c'est vérifiable, donc démontrable
en cas de contrôle.

### Verrouillage du partage

```powershell
# Aucun lien anonyme, aucun invité externe sur ce site
Set-SPOSite -Identity $SiteUrl -SharingCapability Disabled
Set-SPOSite -Identity $SiteUrl -DefaultSharingLinkType Direct
Set-SPOSite -Identity $SiteUrl -DefaultLinkPermission View
Set-SPOSite -Identity $SiteUrl -DisableSharingForNonOwners

# Les membres ne peuvent pas inviter
Set-PnPSite -DisableSharingForNonOwners
Set-PnPWeb -MembersCanShare:$false

# Retirer les groupes hérités par défaut
Remove-PnPGroup -Identity "CabinetCompta Visiteurs" -Force
# et vérifier l'absence de « Tout le monde sauf les utilisateurs externes »
```

Ces commandes sont appliquées par
[`scripts/provisioning/Set-Securite.ps1`](../scripts/provisioning/Set-Securite.ps1), qui produit
également un rapport d'audit listant **tous** les principaux ayant un accès effectif, hérité compris.
Ce rapport est le livrable à conserver : c'est lui qui prouve le cloisonnement, pas la capture d'écran
d'un paramètre.

### Accès conditionnel

À configurer dans Entra ID pour les deux comptes humains et le compte de service :

- MFA obligatoire, sans exception ;
- blocage des protocoles d'authentification hérités (IMAP/POP/SMTP basique) ;
- restriction géographique : connexion depuis la France (+ pays de déplacement déclarés) ;
- session non persistante et expiration à 8 heures sur les appareils non gérés ;
- blocage du téléchargement depuis un navigateur sur appareil non conforme
  (`Conditional Access App Control` → « Bloquer le téléchargement »), ce qui autorise la consultation
  dans l'aperçu de l'application tout en empêchant la copie locale sur un poste non maîtrisé.

---

## 6.2 Secret professionnel

L'expert-comptable est tenu au secret professionnel (art. 21 de l'ordonnance n° 45-2138 du 19
septembre 1945, sanctionné par l'art. 226-13 du Code pénal). Traduction en paramètres :

| Exigence | Mise en œuvre |
|---|---|
| Confidentialité en transit | TLS 1.2+ partout ; imposé par M365 et Azure, aucune exception à créer |
| Confidentialité au repos | Chiffrement de service SharePoint. Option **Customer Key** si vous voulez maîtriser la clé — utile surtout comme argument de conformité |
| Cloisonnement par client | Le rattachement `DocClient` permet, si nécessaire, des permissions par dossier client. **À n'activer que si un tiers doit voir un sous-ensemble** : les permissions uniques à grande échelle dégradent SharePoint |
| Étiquetage | Étiquette de confidentialité Purview `Cabinet — Secret professionnel` appliquée par défaut au site : chiffrement, filigrane à l'impression, blocage de la copie hors organisation |
| Traçabilité des accès | Journal d'audit Purview activé, conservation 1 an minimum ; recherche `FileAccessed` / `FileDownloaded` sur le site |
| Engagement de l'assistant | Clause de confidentialité écrite, distincte du contrat de travail, mentionnant nommément l'accès à la GED |
| Départ d'un collaborateur | Procédure documentée : retrait du groupe, révocation des sessions (`Revoke-MgUserSignInSession`), rotation du secret du compte de service |

### Le point sensible : l'indexation

C'est la question la plus importante de ce document, et elle mérite une réponse nette.

**Ce qui sort de votre tenant M365 en fonctionnement nominal :**

| Donnée | Destination | Traitement |
|---|---|---|
| Contenu binaire du document | Azure AI Document Intelligence, région choisie | Analysé en mémoire, **non conservé** par le service, **non utilisé pour entraîner des modèles** |
| Texte extrait + métadonnées | Azure AI Search, région choisie | **Stocké de façon persistante** dans l'index |

Le second point est celui qui compte : **l'index Azure AI Search est une copie du contenu textuel de
vos documents**, hors SharePoint. Il doit donc être traité comme un stockage de données sensibles à
part entière, avec les mêmes exigences.

Mesures associées, toutes à appliquer :

1. **Région France Central ou West Europe**, explicitement choisie à la création. Un service créé
   « au hasard » peut atterrir hors UE.
2. **Chiffrement avec clé gérée par le client (CMK)** via Azure Key Vault, si votre analyse de risque
   l'exige. Le chiffrement de service Microsoft est actif par défaut dans tous les cas.
3. **RBAC plutôt que clés d'API.** Identité managée du flux + rôles `Search Index Data Contributor`
   / `Reader`. Une clé d'API qui fuite donne un accès total en lecture à tout l'index.
4. **Pare-feu IP** ou Private Endpoint sur le service de recherche.
5. **Ne jamais rendre `contenu` récupérable** (`retrievable: false` dans le schéma) : le moteur peut
   chercher dedans, mais l'API ne renvoie jamais le texte intégral — seulement les extraits
   surlignés. C'est une réduction directe de la surface d'exposition, gratuite.
6. **Journalisation des diagnostics** du service de recherche vers un Log Analytics, conservation
   90 jours.
7. **Exclusion possible.** Les documents marqués `DocConfidentialite = "Secret professionnel"`
   peuvent être stockés dans SharePoint sans être poussés dans l'index (condition dans le flux
   d'ingestion). On perd la recherche plein texte sur ces pièces, on garde la recherche sur
   métadonnées. **Arbitrage à faire consciemment**, dossier par dossier — c'est un compromis
   fonctionnalité/exposition, pas une évidence.

**Si cet arbitrage vous paraît inconfortable : restez au palier 1.** L'OCR par Document Intelligence
ne conserve rien, le texte reste dans SharePoint, et rien de persistant ne sort du tenant M365. Vous
perdez la recherche instantanée et les facettes ; vous n'avez aucune copie de données hors M365 à
justifier. C'est une position parfaitement défendable pour un cabinet, et elle simplifie
considérablement le registre des traitements.

---

## 6.3 RGPD — mesures par article

| Article | Exigence | Mise en œuvre |
|---|---|---|
| **Art. 5.1.b** — finalité | Finalité déterminée | Une seule : classement et recherche des pièces comptables reçues. Aucune analyse comportementale, aucun profilage, aucune réutilisation |
| **Art. 5.1.c** — minimisation | Ne collecter que le nécessaire | Liste noire d'expéditeurs (personnel, newsletters) ; les PJ inline et signatures sont écartées ; l'archivage du corps de mail est conditionné à une longueur significative |
| **Art. 5.1.d** — exactitude | Données exactes | Écran `scrAnomalies` pour corriger le rattachement ; toute correction est réindexée |
| **Art. 5.1.e** — limitation de conservation | Durée définie | Colonne `DocDatePurge`, revue mensuelle, étiquettes de rétention Purview (§6.4) |
| **Art. 5.1.f** — intégrité et confidentialité | Sécurité | §6.1 et §6.2 |
| **Art. 12-15** — droit d'accès | Répondre à une demande | La recherche par expéditeur produit en quelques secondes l'ensemble des documents liés à une personne. C'est un bénéfice direct du projet : ce qui prenait des heures devient une requête |
| **Art. 17** — effacement | Suppression | Procédure documentée : suppression SharePoint + suppression de l'index (`@search.action: delete`) + purge de la corbeille 2e étape. **Les trois étapes, sinon l'effacement est incomplet** |
| **Art. 25** — protection dès la conception | Par défaut | Permissions fermées par défaut, `retrievable: false` sur le contenu, simulation par défaut à l'import |
| **Art. 28** — sous-traitance | Contrat écrit | Le *Microsoft Products and Services Data Protection Addendum* couvre M365 et Azure. À archiver avec le registre |
| **Art. 30** — registre | Registre des traitements | Modèle fourni ci-dessous |
| **Art. 32** — sécurité | Mesures techniques | Chiffrement, MFA, journalisation, sauvegarde, test de restauration annuel |
| **Art. 33-34** — violation | Notification 72 h | Procédure dans [08 — Maintenance](08-maintenance.md#84-runbook-dincident) |

### Fiche de registre à compléter

```
Traitement ............ Gestion électronique des documents comptables (DocFlow Compta)
Responsable ........... [Cabinet], [SIREN], [adresse]
Qualification ......... Sous-traitant pour les données des clients du cabinet
                        Responsable de traitement pour ses propres données de gestion
                        → à valider avec votre conseil
Finalité .............. Réception, classement, conservation et recherche des pièces
                        comptables transmises par voie électronique
Base légale ........... Exécution du contrat de mission (art. 6.1.b) et obligation
                        légale de conservation (art. 6.1.c)
Catégories de personnes  Clients, dirigeants et salariés des clients, fournisseurs,
                        contacts administratifs
Catégories de données .. Identité, coordonnées professionnelles, données bancaires
                        figurant sur les pièces, données de rémunération (bulletins
                        de paie), contenu des correspondances professionnelles
Destinataires ......... Expert-comptable, assistant désigné. Aucun autre.
Sous-traitants ........ Microsoft Ireland Operations Ltd (M365, Azure) — DPA signé
Transferts hors UE .... Aucun. Tenant M365 et services Azure en région UE.
                        (Vérifier l'engagement EU Data Boundary applicable à votre tenant)
Durée de conservation .. Pièces comptables : 10 ans (art. L123-22 Code de commerce)
                        Bulletins de paie : 5 ans (art. L3243-4 Code du travail)
                        Corps de mail : 3 ans
                        Journal technique : 90 j (info) / 3 ans (erreurs)
Mesures de sécurité .... MFA, accès conditionnel, chiffrement au repos et en transit,
                        cloisonnement à 2 personnes, journal d'audit 1 an,
                        étiquette de confidentialité, index sans contenu récupérable
```

### Information des personnes

Ajouter une mention dans la lettre de mission et dans la signature électronique du cabinet :

> *Les documents que vous nous adressez par courrier électronique sont enregistrés dans notre système
> de gestion documentaire, hébergé au sein de l'Union européenne, aux seules fins d'exécution de notre
> mission et de respect de nos obligations légales de conservation. Ils sont accessibles uniquement
> aux personnes habilitées du cabinet. Vous disposez d'un droit d'accès, de rectification et
> d'effacement dans les conditions prévues par la réglementation : [contact].*

---

## 6.4 Rétention et purge

### Étiquettes Purview

| Étiquette | Portée | Durée | Action |
|---|---|---|---|
| `Compta — Pièce justificative` | Types facture, relevé, justificatif | 10 ans à partir de `MailDateReception` | Revue de suppression |
| `Compta — Paie` | Bulletins de paie | 5 ans | Revue de suppression |
| `Compta — Correspondance` | Corps de mail | 3 ans | Suppression automatique |
| `Compta — Technique` | Journal | 90 jours | Suppression automatique |

Les étiquettes sont appliquées automatiquement par une **politique d'étiquetage automatique** basée
sur la valeur de `DocTypeDocument` — pas manuellement, sinon elles ne sont jamais appliquées.

### Ce qui n'est jamais automatique

`DocDatePurge` alimente un **rapport mensuel**, pas une suppression. Le flux `04-supervision` liste
les documents arrivés à échéance et les envoie pour décision. Supprimer automatiquement une pièce
comptable est un risque disproportionné : une durée mal paramétrée détruit silencieusement dix ans
d'archives, et la corbeille ne retient que 93 jours.

La suppression, quand elle est décidée, suit **les trois étapes** :

```powershell
# 1. SharePoint
Remove-PnPListItem -List "DocumentsComptables" -Identity $itemId -Recycle:$false -Force
# 2. Index — sinon le contenu textuel reste cherchable après « suppression »
$body = @{ value = @(@{ "@search.action" = "delete"; id = $docHash }) } | ConvertTo-Json -Depth 4
Invoke-RestMethod -Method Post -Uri "$SearchUrl/indexes/documents-compta/docs/index?api-version=2024-07-01" `
                  -Headers @{ "api-key" = $key } -ContentType "application/json" -Body $body
# 3. Corbeille de 2e étape
Clear-PnPRecycleBinItem -Identity $recycleItemId -Force
```

Oublier l'étape 2 est l'erreur classique : le fichier a disparu, l'extrait de son contenu reste
consultable dans les résultats de recherche. En cas de demande d'effacement au titre de l'art. 17,
c'est un manquement caractérisé.

---

## 6.5 Sauvegarde et réversibilité

| Élément | Protection | Test |
|---|---|---|
| Fichiers | Versioning 50 + corbeille 93 j + rétention Purview | Restauration d'un fichier — trimestriel |
| Métadonnées | Export CSV mensuel de la bibliothèque vers un stockage froid | Relecture de l'export — semestriel |
| Index | **Aucune sauvegarde nécessaire** : entièrement reconstructible depuis SharePoint | Reconstruction complète — annuel, chronométrée |
| Solution Power Platform | Export de la solution non gérée dans le dépôt Git, à chaque livraison | Import en environnement de test — à chaque livraison |
| Référentiels | Inclus dans l'export de solution | |

**Réversibilité :** les documents sont des fichiers standards dans SharePoint avec des métadonnées
lisibles. Aucun format propriétaire, aucune base opaque. Une sortie de la solution consiste à
synchroniser la bibliothèque et à exporter les métadonnées en CSV. Ce point mérite d'être vérifié une
fois, concrètement, plutôt que d'être supposé.

---

Suite : [07 — Déploiement](07-deploiement.md)

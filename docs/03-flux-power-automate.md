# 03 — Flux Power Automate

Livrable demandé : *« Logique pas à pas du flux Power Automate (déclencheurs, actions, conditions de
gestion d'erreurs). »*

Les définitions JSON importables sont dans [`powerautomate/`](../powerautomate/).

---

## 3.1 Prérequis : travailler dans une solution

Les cinq flux **doivent** être créés dans une solution Power Platform (`Solutions > Nouvelle
solution > DocFlow Compta`), pas dans « Mes flux ». Sans cela :

- pas de flux enfants (l'action `Exécuter un flux enfant` exige une solution) ;
- pas de références de connexion → le passage Dev→Prod oblige à rouvrir chaque action à la main ;
- pas de variables d'environnement → les URL de site sont codées en dur.

C'est la décision structurante n° 1. Un projet démarré hors solution devra être refait pour passer en
production.

**Variables d'environnement à créer** (valeurs par défaut en Dev, surchargées à l'import en Prod) :

| Nom | Type | Exemple |
|---|---|---|
| `evDocFlow_SiteUrl` | Texte | `https://moncabinet.sharepoint.com/sites/CabinetCompta` |
| `evDocFlow_BibliothequeNom` | Texte | `DocumentsComptables` |
| `evDocFlow_DossierOutlook` | Texte | `Inbox` |
| `evDocFlow_ExtensionsAutorisees` | Texte | `pdf;docx;doc;xlsx;xls;csv;png;jpg;jpeg;tiff;eml;msg;zip` |
| `evDocFlow_TailleMaxMo` | Texte | `45` |
| `evDocFlow_EmailAlerte` | Texte | `moi@moncabinet.fr` |
| `evDocFlow_UrlDocIntelligence` | Texte | `https://docflow-di.cognitiveservices.azure.com` |
| `evDocFlow_UrlAzureSearch` | Texte | `https://docflow-compta.search.windows.net` |
| `evDocFlow_ActiverOCR` | Texte | `true` |
| `evDocFlow_ActiverAzureSearch` | Texte | `true` |
| `evDocFlow_ArchiverCorpsMail` | Texte | `true` |

Les clés d'API (Document Intelligence, Azure Search) ne vont **pas** dans des variables
d'environnement — elles vont dans Azure Key Vault, référencées par l'action
`Azure Key Vault > Obtenir un secret`, ou via une connexion authentifiée par identité managée. Une
variable d'environnement est lisible par tout créateur ayant accès à la solution.

---

## 3.2 Flux `01-ingestion-mail` — capture temps réel

### Déclencheur

**Office 365 Outlook — « À la réception d'un e-mail (V3) »**

| Paramètre | Valeur | Commentaire |
|---|---|---|
| Dossier | `Inbox` (ou un sous-dossier dédié) | |
| Importance | `Any` | |
| Uniquement avec pièces jointes | **Non** | On veut aussi archiver les corps de mail porteurs d'information |
| Inclure les pièces jointes | **Oui** | Évite un appel `Get Attachment` par PJ : `contentBytes` arrive directement |
| Filtre d'objet | *(vide)* | Le filtrage est fait par les règles métier, pas par le déclencheur |

> **Recommandation d'exploitation.** Créer une règle Outlook qui déplace les mails à traiter dans un
> sous-dossier `_A_ARCHIVER`, et pointer le déclencheur sur ce dossier. On garde le contrôle total sur
> ce qui entre dans le système, et on peut y reglisser un mail à la main pour forcer un
> retraitement — c'est le mécanisme de reprise le plus simple qui soit.

**Concurrence :** limiter à **5** (`Paramètres > Contrôle de concurrence`). Au-delà, les écritures
concurrentes dans SharePoint provoquent des `409 Conflict` sur la vérification de doublon.

### Étapes

```
① Initialiser variables
     varCorrelationId   = guid()
     varNbTraites       = 0
     varNbErreurs       = 0
     varClientNom       = ""
     varTypeDocument    = "Non déterminé"

② Portée « CONTROLES_ENTREE »
   2.1  Condition — expéditeur en liste noire ?
        Récupérer élément(s) de la liste ExpediteursIgnores
        → si trouvé : Terminer (statut Succeeded, « ignoré volontairement »)

   2.2  Condition — message déjà traité ? (anti-rejeu)
        Obtenir les éléments SharePoint
          Liste  : DocumentsComptables
          Filtre : MailInternetMessageId eq '<internetMessageId>'
          Top    : 1
        → si length(body/value) > 0 :
             Journaliser (Info, « Message déjà traité »)
             Terminer (Succeeded)

③ Portée « RESOLUTION_CLIENT »
   3.1  Obtenir les éléments — liste Clients, CliActif eq 1
   3.2  Filtrer le tableau — CliEmails contient l'adresse expéditeur      → correspondance exacte
   3.3  Si vide : Filtrer le tableau — CliDomaines contient le domaine    → correspondance domaine
   3.4  Si vide : Filtrer le tableau — Title contenu dans l'objet du mail → correspondance libellé
   3.5  Définir varClientNom = premier résultat, sinon "_NON CLASSE"

④ Portée « CLASSIFICATION »
   4.1  Obtenir les éléments — ReglesClassification, RegActif eq 1, tri RegPriorite asc
   4.2  Filtrer le tableau — le champ cible contient l'un des motifs
   4.3  varTypeDocument = RegTypeDocument de la première règle qui matche

⑤ Portée « CORPS_DU_MAIL »   (si evDocFlow_ArchiverCorpsMail = true)
   5.1  Composer — HTML vers texte
   5.2  Condition : longueur du texte > 200 caractères ?
        → Appeler 01b-traiter-fichier avec le .txt généré
           (un mail de trois lignes « voici la facture » ne mérite pas une ligne dans la GED)

⑥ Portée « PIECES_JOINTES »
   Appliquer à chacun : triggerOutputs()?['body/attachments']
     Degré de parallélisme : 1   ← séquentiel, obligatoire pour la fiabilité du dédoublonnage
     6.1  Condition — isInline == false ET nom ne commence pas par "image00"
          (élimine signatures, logos, images intégrées)
     6.2  Exécuter un flux enfant « 01b-traiter-fichier »
          Entrées : contentBytes, name, size, messageId, internetMessageId, webLink,
                    from, fromName, toRecipients, subject, receivedDateTime,
                    clientNom, typeDocument, correlationId, source="Flux temps réel"
     6.3  Incrémenter varNbTraites / varNbErreurs selon le statut renvoyé

⑦ Portée « GESTION_ERREURS »
   Exécuter après : « a échoué », « a expiré », « a été ignoré » sur ⑤ et ⑥
   7.1  Filtrer le tableau — result('PIECES_JOINTES') où status ≠ 'Succeeded'
   7.2  Créer un élément dans JournalTraitement (Niveau=Erreur, StatutReprise=À reprendre,
        JrnMailWebLink = lien du message)
   7.3  Envoyer un e-mail (V2) — alerte immédiate uniquement si varNbErreurs > 0
        et si l'erreur n'est pas de type « throttling »
        (le récapitulatif quotidien couvre le reste : on ne veut pas 40 mails d'alerte)

⑧ Marquer le mail comme lu / le déplacer vers « _TRAITE »
   Exécuter après : succès de ⑥ uniquement
```

### Pourquoi le parallélisme est à 1 dans ⑥

Avec `Degré de parallélisme = 20` (valeur par défaut de Power Automate quand on active la
concurrence), deux pièces jointes identiques du même mail sont contrôlées **simultanément** contre
SharePoint : les deux lisent « pas de doublon », les deux écrivent. On obtient un doublon que la
vérification était précisément censée empêcher. Le traitement séquentiel coûte quelques secondes par
mail et supprime toute la classe de bugs.

---

## 3.3 Flux enfant `01b-traiter-fichier` — le vrai travail

Déclencheur : **Flux manuel (bouton) — Exécuter un flux enfant**.

C'est ici que tout se passe, et c'est le seul flux à modifier quand on change une règle de traitement.

```
① Portée « VALIDATION »  ─────────────────────────────────────────────

  1.1  Extension autorisée ?
       varExt = toLower(last(split(nomFichier, '.')))
       contains(split(variables('evDocFlow_ExtensionsAutorisees'), ';'), varExt)
       → sinon : REJET « Extension non autorisée »

  1.2  Taille dans les bornes ?
       taille > 1024 octets            → sinon : REJET « Fichier vide ou tronqué »
       taille < TailleMaxMo * 1048576  → sinon : REJET « Fichier trop volumineux »

  1.3  Signature binaire cohérente avec l'extension ?   ← détection de corruption
       PDF   : startsWith(contentBytes, 'JVBERi0')          →  %PDF-
       DOCX  : startsWith(contentBytes, 'UEsDBBQ')          →  PK.. (ZIP)
       XLSX  : startsWith(contentBytes, 'UEsDBBQ')
       PNG   : startsWith(contentBytes, 'iVBORw0KGgo')
       JPEG  : startsWith(contentBytes, '/9j/')
       → sinon : REJET « Fichier corrompu ou extension mensongère »

  1.4  PDF chiffré par mot de passe ?
       Sur échec 400 de l'extraction avec le code « InvalidRequest / password »
       → REJET « PDF protégé par mot de passe — traitement manuel requis »

  Tout REJET : dépose le fichier dans _QUARANTAINE, écrit une ligne Erreur
               dans JournalTraitement avec le lien du mail, renvoie statut="Rejeté",
               et **ne fait pas échouer le flux parent**.

② Portée « DEDUPLICATION » ────────────────────────────────────────────
  2.1  varHash = SHA-256 du contenu   (voir §3.6)
  2.2  Obtenir les éléments : DocHash eq '<varHash>', Top 1
  2.3  Si trouvé :
         Mettre à jour l'élément existant → ajouter le nouvel expéditeur
           dans MailDestinataires, incrémenter un compteur d'occurrences
         Journaliser (Info, « Doublon exact »)
         Renvoyer statut="Doublon"
       (On ne recrée rien, mais on n'oublie pas non plus que le document est
        arrivé deux fois — l'information est utile en cas de litige.)

③ Portée « EXTRACTION_TEXTE » ─────────────────────────────────────────
  (si evDocFlow_ActiverOCR = true et extension dans pdf/png/jpg/jpeg/tiff)

  3.1  HTTP POST — Azure AI Document Intelligence
       {UrlDocIntelligence}/documentintelligence/documentModels/prebuilt-read:analyze
         ?api-version=2024-11-30
       Header  : Ocp-Apim-Subscription-Key = @{Secret KeyVault}
                 Content-Type = application/octet-stream
       Body    : base64ToBinary(contentBytes)
       Réponse : 202 Accepted + header Operation-Location

  3.2  Faire jusqu'à — interroger Operation-Location
       Condition de sortie : status == 'succeeded' | 'failed'
       Nombre max          : 30
       Délai d'expiration  : PT5M
       Délai entre appels  : 3 s
       ⚠ Ne jamais boucler sans borne : un document de 300 pages peut prendre
         plusieurs minutes, et un flux bloqué consomme un run pendant 30 jours.

  3.3  varTexteExtrait = analyzeResult.content, tronqué à 250 000 caractères
       varNbPages      = length(analyzeResult.pages)
       varOcrApplique  = true si aucune page ne contient de texte natif

  3.4  Si varTypeDocument commence par « Facture » :
       second appel sur prebuilt-invoice → InvoiceId, VendorName,
       SubTotal, TotalTax, InvoiceTotal, InvoiceDate, DueDate, Currency
       + confidence de chaque champ ; on retient min(confidence) dans FactConfiance

  3.5  Sur échec : Journaliser (Avertissement), varTexteExtrait = ""
       **et on continue.** Un OCR raté ne doit jamais empêcher le classement du
       fichier : mieux vaut un document rangé et non indexé qu'un document perdu.

④ Portée « STOCKAGE » ─────────────────────────────────────────────────
  4.1  varChemin = concat(BibliothequeNom,'/',formatDateTime(dateReception,'yyyy'),
                          '/', varClientNom, '/', varTypeDocument)
  4.2  Créer le chemin s'il n'existe pas
       (« Envoyer une requête HTTP à SharePoint » →
        _api/web/folders/addUsingPath(DecodedUrl='...') ; l'action native
        « Créer un dossier » échoue en 400 si le dossier existe déjà)
  4.3  varNomFinal = <AAAA-MM-JJ>_<Client>_<Type>_<NomNettoyé>.<ext>
       Nettoyage : replace() successifs sur " * : < > ? / \ | # % &
                   + tronquage à 128 caractères
  4.4  Créer le fichier (SharePoint)
  4.5  Mettre à jour les propriétés du fichier → les 38 colonnes
       ⚠ Deux actions distinctes : « Créer le fichier » ne sait pas écrire
         les métadonnées. Écrire les métadonnées dans la foulée, jamais dans
         une portée séparée susceptible d'être court-circuitée.
  4.6  Sur échec 429 (throttling) : Réessayer — exponentiel, 4 tentatives,
       intervalle initial PT10S. C'est le réglage par défaut à durcir sur
       toutes les actions SharePoint.

⑤ Portée « INDEXATION » ───────────────────────────────────────────────
  (si evDocFlow_ActiverAzureSearch = true)

  5.1  HTTP POST {UrlAzureSearch}/indexes/documents-compta/docs/index
         ?api-version=2024-07-01
       Header : api-key = @{Secret KeyVault}
       Body   : { "value": [ { "@search.action": "mergeOrUpload", "id": varHash, ... } ] }
  5.2  Si 200/201 : DocIndexEtat = « Indexé », DocIndexDate = utcNow()
       Si erreur   : DocIndexEtat = « Erreur »
                     → repris automatiquement par 04-supervision.
       Le fichier est déjà dans SharePoint : une indexation ratée est
       rattrapable, une capture ratée ne l'est pas. D'où cet ordre.

⑥ Répondre au flux parent
   { statut, itemId, nomFichier, cheminComplet, messageErreur }
```

### Le principe qui gouverne toute la gestion d'erreurs

**Une pièce jointe qui échoue ne doit jamais faire échouer les autres, ni le mail entier.**

Concrètement : chaque portée a une portée de compensation attachée en `Configurer l'exécution après
> a échoué`, le flux enfant renvoie toujours un statut plutôt que de lever une exception, et le flux
parent additionne les statuts. Un mail avec 12 PJ dont une corrompue produit 11 documents classés et
1 ligne d'erreur — pas 0 document et un run rouge.

C'est l'inverse du comportement par défaut de Power Automate, et c'est le point qui fait la
différence entre une automatisation qu'on surveille et une automatisation à laquelle on fait
confiance.

---

## 3.4 Flux `02-import-historique`

Voir [09 — Import Outlook](09-import-outlook.md) pour le mode d'emploi complet.

```
Déclencheur : Power Apps (V2)
  Entrées : dateDebut, dateFin, dossier, expediteurFiltre,
            uniquementAvecPJ (bool), modeSimulation (bool)

① Créer un élément dans ImportsHistoriques (Statut = En cours)
② Obtenir les e-mails (V3)
     Dossier            : @{dossier}
     Inclure les PJ     : Oui
     Uniquement avec PJ : @{uniquementAvecPJ}
     Requête de recherche : received:@{dateDebut}..@{dateFin}
     Top                : 250        ← plafond de l'action
③ Appliquer à chacun (parallélisme 1)
     Si modeSimulation : journaliser seulement, ne rien écrire
     Sinon : pour chaque PJ → 01b-traiter-fichier (source = "Import historique")
     Mettre à jour ImpCurseur = receivedDateTime du mail courant
④ Mettre à jour ImportsHistoriques (compteurs, Statut = Terminé)
⑤ Répondre à Power Apps : nbMails, nbFichiers, nbDoublons, nbErreurs
```

**Limite structurelle à connaître :** l'action `Obtenir les e-mails (V3)` plafonne à **250 messages
par appel** et ne pagine pas. Pour une reprise sur plusieurs années, on découpe en fenêtres mensuelles
(le flux appelle une boucle `Faire jusqu'à` sur les mois), ou — bien mieux — on utilise le script
PowerShell Graph, qui pagine réellement et traite 20 000 mails sans throttling. Le flux Power Automate
est fait pour les rattrapages ponctuels (« reprends-moi la semaine dernière »), le script pour la
reprise initiale.

---

## 3.5 Flux `04-supervision` — planifié 07h30 en semaine

```
① Récurrence : jours ouvrés, 07h30, fuseau Romance Standard Time

② BLOC ERREURS
   Obtenir les éléments JournalTraitement
     Filtre : JrnNiveau eq 'Erreur' and JrnStatutReprise eq 'À reprendre'
   Si aucun → passer au bloc ③ sans envoyer d'e-mail
             (pas de « tout va bien » quotidien : un mail qu'on apprend à
              ignorer est un mail qui masquera la vraie alerte)
   Sinon → Créer un tableau HTML : Date | Fichier | Expéditeur | Erreur | [Ouvrir le mail]
           Envoyer un e-mail (V2) à evDocFlow_EmailAlerte
             Objet : « DocFlow — N document(s) à traiter manuellement »

③ BLOC REPRISE AUTOMATIQUE
   Obtenir les éléments DocumentsComptables où DocIndexEtat ne 'Indexé'
   Pour chacun (max 200) : réémettre le push vers Azure AI Search
   Si succès → DocIndexEtat = Indexé
   Si 3 échecs cumulés → escalade dans le mail du lendemain

④ BLOC COHERENCE
   Compter les documents SharePoint des 7 derniers jours
   Compter les documents de l'index sur la même plage ($count=true&$filter=...)
   Écart > 2 % → alerte « Désynchronisation index »

⑤ BLOC HYGIENE
   Supprimer les lignes JournalTraitement Niveau=Info de plus de 90 jours
   Supprimer les fichiers de _QUARANTAINE de plus de 30 jours
   Lister les documents dont DocDatePurge est dépassée → rapport mensuel
      (on ne supprime jamais automatiquement une pièce comptable :
       la purge RGPD est une décision, pas un effet de bord)
```

---

## 3.6 Déduplication : calculer un SHA-256

Power Automate n'expose aucune fonction de hachage. Trois options, par ordre de préférence.

### Option A — Azure Function (recommandée)

Exacte, ~0 € pour ce volume (plan Consommation, 1 M d'exécutions gratuites/mois).

```csharp
// HttpTrigger, anonymous derrière une clé de fonction
using System.Security.Cryptography;

public static async Task<IActionResult> Run(HttpRequest req, ILogger log)
{
    using var ms = new MemoryStream();
    await req.Body.CopyToAsync(ms);
    using var sha = SHA256.Create();
    var hash = Convert.ToHexString(sha.ComputeHash(ms.ToArray())).ToLowerInvariant();
    return new OkObjectResult(new { hash });
}
```

Appel depuis le flux : `HTTP POST` avec `base64ToBinary(contentBytes)` en corps.

### Option B — clé composite (sans coût, sans Azure)

```
varCleUnique = toLower(concat(
    triggerBody()?['internetMessageId'], '|',
    item()?['name'], '|',
    string(item()?['size'])
))
```

Stockée dans `DocHash`. Détecte le rejeu du même mail à 100 %. **Ne détecte pas** le même PDF renvoyé
dans un second mail sous un autre nom — cas fréquent avec les relances fournisseurs. Acceptable pour
démarrer, à remplacer par l'option A dès que les doublons deviennent gênants.

### Option C — empreinte du contenu textuel

Après extraction, hacher les 4 000 premiers caractères du texte normalisé (minuscules, espaces
compressés). Détecte les rescans du même document dont le binaire diffère — ce qu'aucune des deux
autres options ne voit. À utiliser **en complément** de A, stocké dans une colonne
`DocHashTexte`, pour un signalement « probable doublon » plutôt qu'un blocage.

---

## 3.7 Réglages de fiabilité à appliquer partout

| Réglage | Où | Valeur |
|---|---|---|
| Politique de nouvelle tentative | Chaque action SharePoint et HTTP | Exponentiel, 4 tentatives, PT10S |
| Délai d'expiration d'action | Actions HTTP Document Intelligence | PT5M |
| Concurrence du déclencheur | `01-ingestion-mail` | 5 |
| Parallélisme `Apply to each` | Boucles de pièces jointes | **1** |
| Conservation des runs | Paramètres de la solution | 30 jours |
| Notification de propriétaire | Paramètres du flux | Activée — Power Automate désactive un flux après 90 jours d'échecs consécutifs, et prévient par mail |

**Le piège des 90 jours :** un flux qui échoue en continu est automatiquement suspendu par la
plateforme. Sans le flux `04-supervision` pour le détecter, on découvre le problème trois mois plus
tard avec 4 000 mails non traités. C'est la raison d'être du bloc ④ de cohérence.

---

Suite : [04 — Recherche plein texte](04-recherche-fulltext.md)

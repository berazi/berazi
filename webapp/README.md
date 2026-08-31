# DocFlow Compta — version web, coût zéro

Un seul fichier HTML. Aucun serveur, aucun abonnement, aucune licence.
Ouvrez-le, connectez votre boîte Microsoft 365, et cherchez dans le **contenu** de vos pièces
jointes — PDF scannés compris.

---

## Pourquoi cette version existe

La solution Power Platform décrite dans [`../docs/`](../docs/) coûte 85 à 110 € par mois, dont
~80 € pour le seul index Azure et une licence Power Automate Premium imposée par le connecteur HTTP.
Cette version-ci fait le même travail pour **0 €**, en déplaçant tout le traitement dans votre
navigateur.

| | Power Platform | Cette application |
|---|---|---|
| Coût mensuel | 85–110 € | **0 €** |
| Recherche dans le contenu des PDF | oui | oui |
| OCR des scans | Azure (payant) | Tesseract.js, dans le navigateur |
| Indexation | Azure AI Search | index inversé local, en mémoire |
| Automatique sans intervention | oui, 24/7 | **non** — quand vous ouvrez l'application |
| Partagé avec l'assistant | oui | **non** — un index par poste |
| Sauvegarde | SharePoint, versioning, rétention | **à votre charge** (export JSON) |

---

## Ce que vous perdez, dit franchement

Ce sont de vrais renoncements, pas des détails de confort.

1. **Rien ne tourne quand le navigateur est fermé.** Aucun flux ne s'exécute la nuit. Vous ouvrez
   l'application, vous cliquez sur *Synchroniser*, elle récupère les mails arrivés depuis la
   dernière fois. Pour un usage quotidien c'est indolore ; ce n'est pas de l'automatisation.

2. **L'index vit dans un seul navigateur, sur un seul poste.** Votre assistant ne voit pas votre
   index : il devra faire le sien. Deux index sur la même boîte, ça fonctionne, mais les
   reclassements ne se propagent pas.

3. **Effacer les données du navigateur détruit l'index.** Vos mails restent intacts dans Outlook —
   rien n'est perdu définitivement — mais tout le texte extrait serait à refaire, OCR compris.
   **Exportez une sauvegarde chaque mois.** Le bouton est dans Réglages.

4. **L'OCR est lent.** Tesseract tourne sur votre processeur : comptez 2 à 10 secondes par page.
   Reprendre trois ans d'archives scannées peut prendre plusieurs heures. Vous payez en temps ce
   que vous ne payez pas en euros. L'import se fait par tranches et peut être arrêté puis repris.

5. **Pas de rétention automatique, pas d'étiquettes de confidentialité, pas de journal d'audit.**
   Ces garanties venaient de SharePoint et de Purview. Ici, la conformité repose sur votre
   organisation, pas sur l'outil.

Si l'un de ces cinq points est rédhibitoire, la solution Power Platform reste dans le dépôt et
reste valable. Elle n'est pas annulée par celle-ci.

## Ce que vous gardez

- La **recherche plein texte dans le contenu**, y compris des scans — le besoin de départ.
- L'import Outlook avec pièces jointes, **tous formats**, pas seulement PDF.
- Le classement automatique par client et par type, sur des règles que vous éditez.
- L'aperçu des PDF sans téléchargement, et le lien vers le message d'origine.
- La déduplication par empreinte SHA-256 : rejouer une période ne crée aucun doublon.
- L'archivage optionnel dans **OneDrive**, en `DocFlow/Année/Client/Type` — vous le payez déjà.

Et une garantie de confidentialité plus simple qu'avant : **aucune copie de vos documents ne sort
de chez Microsoft**. Il n'y a plus d'index hébergé ailleurs, donc plus rien à justifier dans votre
registre des traitements sur ce point.

---

## Installation

### 1. Déclarer l'application dans votre annuaire Microsoft (5 minutes, gratuit)

Nécessaire pour que votre boîte accepte d'être lue. C'est la seule étape technique.

1. Ouvrez **entra.microsoft.com** → *Applications* → *Inscriptions d'applications* →
   **Nouvelle inscription**
2. Nom : `DocFlow Compta`. Comptes pris en charge : **ce répertoire d'organisation uniquement**
3. URI de redirection : type **Application monopage (SPA)**, valeur = l'adresse exacte à laquelle
   vous ouvrirez la page. L'écran d'accueil de l'application vous l'affiche ; exemples :
   - `http://localhost:8000/index.html` (usage local)
   - `https://votre-compte.github.io/docflow/index.html` (GitHub Pages)
4. **Enregistrer**, puis onglet *API autorisations* → *Ajouter une autorisation* →
   **Microsoft Graph** → **Autorisations déléguées** :

   | Autorisation | Pour |
   |---|---|
   | `User.Read` | connaître le compte connecté |
   | `Mail.Read` | lire vos mails et leurs pièces jointes |
   | `Files.ReadWrite` | archiver dans votre OneDrive (facultatif) |

5. Copiez l'**ID d'application (client)** de la page *Vue d'ensemble*.

> Ce sont des autorisations **déléguées** : l'application agit en votre nom, avec vos droits, sur
> votre seule boîte. Elle ne peut rien voir que vous ne puissiez déjà voir. Si votre annuaire
> interdit le consentement utilisateur, un administrateur devra cliquer sur *Accorder le
> consentement administrateur* — dans un petit cabinet, c'est vous.

### 2. Ouvrir l'application

L'authentification Microsoft exige `http://localhost` ou `https://`. Un double-clic sur le fichier
(`file://`) affichera l'interface mais la connexion échouera.

**En local** — le plus simple pour essayer :

```bash
cd webapp
python3 -m http.server 8000
# puis ouvrez http://localhost:8000/index.html
```

**Sur GitHub Pages** — gratuit, et l'adresse ne change plus :

1. Créez un dépôt public, déposez-y `index.html`
2. *Settings* → *Pages* → source **Deploy from a branch**, branche `main`, dossier `/ (root)`
3. Votre adresse : `https://<compte>.github.io/<dépôt>/index.html`
4. Ajoutez cette adresse comme URI de redirection SPA à l'étape 1

Le fichier est public ; **vos données ne le sont pas** — elles restent dans votre navigateur et dans
votre compte Microsoft. La page ne contient aucun secret : l'ID d'application n'en est pas un, et
l'authentification utilise le flux PKCE, conçu pour les applications sans secret.

### 3. Premier lancement

1. Collez l'ID d'application, **Enregistrer et se connecter**
2. Onglet **Référentiels** → créez vos clients avec leurs domaines et adresses mail.
   **Faites-le avant le premier import** : sans référentiel, tout arrive dans `_NON CLASSÉ`
3. Onglet **Import Outlook** → une période d'un mois, **Simulation cochée** → *Lancer*
4. Vérifiez les compteurs, décochez Simulation, relancez
5. Élargissez ensuite par tranches de trois mois, **du plus récent au plus ancien** : si vous
   interrompez, vous avez déjà ce qui sert au quotidien
6. Réglages → **Protéger le stockage local**, puis **Exporter la base**

Vous pouvez aussi cliquer sur **Essayer sans compte** pour voir l'application fonctionner sur neuf
documents fictifs, avant toute connexion.

---

## Utilisation

| Geste | Effet |
|---|---|
| `Ctrl+K` | Curseur dans la recherche |
| `↑` `↓` | Parcourir les résultats |
| `Échap` | Vider la recherche |
| Clic sur une facette | Filtre ; second clic, retrait |
| *Synchroniser* | Prépare l'import depuis la dernière synchronisation |

La recherche exige **tous** les termes saisis. Elle ignore les accents (`echeance` trouve
« échéance ») et complète le dernier mot au fil de la frappe (`fact` trouve déjà les factures).

L'onglet **À classer** regroupe les expéditeurs non rattachés. Le bouton *Rattacher et mémoriser*
fait les deux : il corrige les documents existants **et** enregistre l'adresse dans le référentiel,
pour ne pas recommencer le mois suivant.

---

## Sous le capot

| Rôle | Moyen | Coût |
|---|---|---|
| Connexion Microsoft | MSAL.js, flux PKCE | 0 € |
| Lecture d'Outlook | Microsoft Graph, pagination `@odata.nextLink`, respect de `Retry-After` | 0 € |
| Texte des PDF | pdf.js | 0 € |
| OCR des scans | Tesseract.js (WebAssembly, français) | 0 € |
| Recherche | index inversé écrit à la main, pondération par champ + idf | 0 € |
| Stockage | IndexedDB | 0 € |
| Archivage | OneDrive via Graph, session de téléversement au-delà de 4 Mo | inclus dans M365 |

Trois bibliothèques sont chargées depuis un CDN public. Pour un fonctionnement totalement hors
ligne, téléchargez-les à côté du fichier et remplacez les trois `<script src>` en tête de page.

**Un PDF est considéré comme scanné** quand il contient moins de 60 caractères par page — c'est le
signe qu'il n'a pas de couche texte. L'OCR ne se déclenche que dans ce cas, et seulement si vous
l'avez coché : c'est ce qui évite d'attendre des heures pour des documents déjà lisibles.

---

## Limites techniques à connaître

| Limite | Valeur | Conséquence |
|---|---|---|
| Pièce jointe | 45 Mo | Au-delà, journalisée et ignorée |
| OCR par document | 12 premières pages | Un relevé de 40 pages scannées n'est océrisé qu'en partie |
| Extraction texte | 300 pages | Au-delà, tronqué |
| Cache local des fichiers | 3 Mo par fichier | Les plus gros sont re-téléchargés depuis Outlook pour l'aperçu |
| Quota IndexedDB | ~60 % du disque libre | L'application ne stocke que le texte, pas les PDF : quelques dizaines de Mo pour des milliers de documents |

---

## En cas de problème

| Symptôme | Cause la plus fréquente |
|---|---|
| « AADSTS50011 : redirect URI mismatch » | L'URI déclarée ne correspond pas exactement à l'adresse ouverte. Comparez caractère par caractère, `index.html` compris |
| La fenêtre de connexion s'ouvre puis se ferme sans rien | Bloqueur de fenêtres surgissantes. Autorisez le site |
| « Graph 403 » | Autorisation manquante, ou consentement administrateur non accordé |
| Import très lent | L'OCR est coché. Décochez-le pour un premier passage, il reste activable plus tard |
| Base vide au retour | Données du navigateur effacées. Réglages → *Importer une sauvegarde* |
| Aperçu indisponible | Le fichier n'est pas en cache et la session Graph a expiré. Reconnectez-vous |

---

## Sauvegarde — le point à ne pas négliger

C'est la contrepartie du coût zéro : **vous êtes le seul responsable de la persistance**.

- *Réglages* → **Protéger le stockage local** (empêche le navigateur de vider la base)
- *Réglages* → **Exporter la base** une fois par mois, fichier rangé dans votre OneDrive
- Cochez **Archiver dans OneDrive** à l'import : les fichiers classés survivent alors à la perte
  de l'index, et l'index se reconstruit depuis Outlook

Vos mails d'origine ne bougent jamais. Le pire scénario reste : refaire l'import.

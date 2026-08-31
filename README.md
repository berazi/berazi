# DocFlow Compta

Retrouver le **contenu** d'une pièce jointe reçue dans Outlook — PDF scannés compris — en moins de
deux secondes.

Conçu pour un cabinet d'expertise comptable individuel : une boîte mail, des centaines de pièces
jointes par semaine, et le besoin permanent de remettre la main sur un document dont on ne se
rappelle ni le nom ni la date, mais dont on sait qu'il contient tel montant ou tel numéro.

Le dépôt contient **deux solutions au même problème**. Elles ne se remplacent pas : elles répondent
à deux budgets.

---

## ➜ [`webapp/`](webapp/) — Application web, 0 €/mois ✅

Un seul fichier HTML. Tout s'exécute dans votre navigateur : connexion à Microsoft 365, lecture
d'Outlook, extraction du texte, OCR des scans, index plein texte, aperçu des PDF. Aucun serveur,
aucun abonnement, aucune licence.

```bash
cd webapp && python3 -m http.server 8000
# puis http://localhost:8000/index.html
```

Un bouton **« Essayer sans compte »** charge neuf documents fictifs : vous voyez l'application
fonctionner avant toute connexion.

**Installation et limites assumées : [`webapp/README.md`](webapp/README.md)**

Ce que vous acceptez en échange du coût nul : rien ne tourne quand le navigateur est fermé, l'index
vit sur un seul poste, et la sauvegarde est à votre charge. Ces trois points sont détaillés sans
détour dans le README de l'application.

---

## ➜ [`docs/`](docs/) + [`scripts/`](scripts/) — Solution Power Platform, ~85–110 €/mois

Architecture d'entreprise : SharePoint, Power Automate, Power Apps, Azure AI Search. Elle apporte
ce que la version web ne peut pas offrir — automatisation permanente, index partagé entre plusieurs
personnes, rétention et journal d'audit gérés par Microsoft Purview.

Le détail du coût est dans [`docs/04 §4.8`](docs/04-recherche-fulltext.md#48-coût-mensuel-estimé-du-palier-2).
L'essentiel : ~80 € pour le seul abonnement Azure AI Search, plus une licence Power Automate
Premium imposée par le connecteur HTTP. L'OCR, lui, ne coûte que quelques euros.

| Chapitre | Contenu |
|---|---|
| [`01`](docs/01-architecture.md) | Vue d'ensemble, paliers de déploiement, idempotence |
| [`02`](docs/02-modele-donnees-sharepoint.md) | 38 colonnes, 12 index, 6 vues, 5 listes de référence |
| [`03`](docs/03-flux-power-automate.md) | Logique pas à pas des 5 flux, gestion d'erreurs |
| [`04`](docs/04-recherche-fulltext.md) | SharePoint natif vs Azure AI Search, et le coût |
| [`05`](docs/05-power-apps.md) | Écrans et formules Power Fx commentées |
| [`06`](docs/06-securite-rgpd.md) | Permissions, secret professionnel, RGPD, rétention |
| [`07`](docs/07-deploiement.md) | Checklist Dev → Prod, 20 tests de recette |
| [`08`](docs/08-maintenance.md) | Indicateurs, rythmes, runbook d'incident |
| [`09`](docs/09-import-outlook.md) | Import de l'historique, quatre chemins d'entrée |

Scripts PowerShell exécutables : provisioning SharePoint, cloisonnement des accès, import de masse
via Microsoft Graph, déploiement et reconstruction de l'index, contrôle de santé.

---

## Comparaison

| | Application web | Power Platform |
|---|---|---|
| **Coût mensuel** | **0 €** | 85–110 € |
| Recherche dans le contenu des PDF | ✅ | ✅ |
| OCR des documents scannés | ✅ Tesseract.js, local | ✅ Azure, payant |
| Délai avant qu'un document soit trouvable | à la synchronisation | ~1 s, automatique |
| Fonctionne navigateur fermé | ❌ | ✅ |
| Index partagé avec l'assistant | ❌ | ✅ |
| Archivage structuré | OneDrive, optionnel | SharePoint, avec métadonnées riches |
| Rétention, étiquettes, journal d'audit | ❌ | ✅ Purview |
| Sauvegarde | export JSON manuel | versioning + rétention Microsoft |
| Licence supplémentaire | aucune | Power Automate Premium |

**Commencez par la version web.** Elle répond au besoin réel — retrouver un document par son
contenu — et ne coûte rien. Si un jour l'absence d'automatisation ou le partage avec votre
assistant devient bloquant, le dossier Power Platform est prêt, et le modèle de données comme les
règles de classification y sont identiques.

---

## Ce que les deux versions ont en commun

- **Tous formats**, pas seulement les PDF : Word, Excel, CSV, images, messages.
- **Déduplication par empreinte SHA-256** : rejouer un import ne crée jamais de doublon.
- **Rattachement client** par adresse exacte, puis domaine, puis libellé dans l'objet — l'adresse
  exacte l'emporte toujours, parce qu'un domaine générique sert plusieurs clients.
- **Règles de classification éditables** sans toucher au code.
- **Lien permanent vers le message d'origine** dans Outlook, pour tout ce qui demande une
  vérification manuelle.
- **Aucune suppression automatique** de pièce comptable.

---

## Journal des versions

[`CHANGELOG.md`](CHANGELOG.md)

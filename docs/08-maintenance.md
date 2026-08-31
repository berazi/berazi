# 08 — Plan de maintenance et supervision

Livrable demandé : *« Plan de maintenance pour surveiller les performances. »*

---

## 8.1 Indicateurs suivis

| Indicateur | Cible | Seuil d'alerte | Source |
|---|---|---|---|
| Taux de succès du flux d'ingestion | > 99 % | < 97 % sur 24 h | Historique des exécutions |
| Délai mail reçu → document indexé | < 90 s (P95) | > 5 min | `MailDateReception` vs `DocIndexDate` |
| Documents non indexés | 0 | > 10 | Vue « Indexation en attente » |
| Documents `_NON CLASSE` | < 5 % du flux | > 15 % | Vue « Non classés » |
| Latence de recherche (P95) | < 400 ms | > 1 s | `gblDureeMs` + métriques Azure |
| Erreurs à traiter manuellement | < 3 / semaine | > 10 / semaine | `JournalTraitement` |
| Taille de l'index | < 1,6 Go | > 1,8 Go (Basic = 2 Go) | Portail Azure |
| Stockage SharePoint | < 80 % du quota | > 90 % | Centre d'administration |
| Runs Power Automate consommés | < 80 % du quota | > 90 % | Analytique Power Platform |
| Coût Azure mensuel | Budget défini | +20 % vs mois précédent | Azure Cost Management |

Un point sur l'indicateur « `_NON CLASSE` » : c'est le meilleur signal d'usure de la solution. Il
monte quand de nouveaux fournisseurs apparaissent sans être ajoutés au référentiel. Il ne provoque
aucune erreur technique — c'est exactement pour cela qu'il faut le surveiller, il se dégrade en
silence.

---

## 8.2 Rythme des tâches

### Quotidien — automatique

Le flux `04-supervision` (07h30) fait le travail : e-mail récapitulatif **uniquement s'il y a des
erreurs**, reprise automatique des indexations en échec, contrôle de cohérence, purge du journal.

Votre part : 2 minutes de lecture du mail s'il arrive, et traitement des liens vers les mails en
échec.

### Hebdomadaire — 10 minutes, le lundi

- [ ] Écran `scrAnomalies` : rattacher les `_NON CLASSE`, corriger les types erronés
- [ ] Pour chaque nouvel expéditeur récurrent → ajouter le client ou la règle
- [ ] Vérifier le taux de succès des flux sur les 7 jours

### Mensuel — 30 minutes

- [ ] `./scripts/monitoring/Get-EtatSolution.ps1 -Complet` → rapport de santé
- [ ] Rapport de rétention : documents dont `DocDatePurge` est dépassée → décision
- [ ] Coûts Azure comparés au mois précédent
- [ ] Croissance du stockage et de l'index, projection à 12 mois
- [ ] Revue des règles de classification : celles qui ne matchent jamais sont à corriger ou supprimer
- [ ] Export CSV des métadonnées vers le stockage froid

### Trimestriel — 2 heures

- [ ] **Test de restauration réel** : restaurer un fichier depuis la corbeille et une version
      antérieure. Une sauvegarde non testée n'est pas une sauvegarde
- [ ] Audit des permissions : `Set-Securite.ps1 -AuditSeulement` puis comparaison avec le rapport
      précédent. Toute différence non expliquée est un incident
- [ ] Revue du journal d'audit Purview : accès inhabituels, téléchargements en masse
- [ ] Rotation du secret du compte de service et des clés d'API
- [ ] Mise à jour de `PnP.PowerShell` et `Microsoft.Graph`, test des scripts en recette
- [ ] Revue des dépréciations Microsoft (versions de connecteurs, API Graph, versions d'API Search)

### Annuel — 1 journée

- [ ] Reconstruction complète de l'index, chronométrée (§8.5)
- [ ] Revue du registre des traitements et des durées de conservation
- [ ] Réexamen du dimensionnement : le niveau Basic tient-il encore ?
- [ ] Test de réversibilité : extraire 100 documents avec leurs métadonnées hors de la solution
- [ ] Revue de l'architecture : ce qui a été ajouté au fil de l'eau et mérite d'être consolidé

---

## 8.3 Alertes à configurer

### Power Platform

- Notification de propriétaire de flux : **activée** sur les 5 flux (Paramètres du flux). Sans elle,
  la suspension après 90 jours d'échecs passe inaperçue.
- Analytique Power Platform : rapport hebdomadaire par mail.

### Azure Monitor

| Alerte | Condition | Sévérité |
|---|---|---|
| Latence de recherche | `SearchLatency` moyenne > 1 s sur 15 min | 2 |
| Requêtes limitées | `ThrottledSearchQueriesPercentage` > 5 % | 2 |
| Erreurs d'indexation | Requêtes 4xx/5xx sur `/docs/index` > 5 en 1 h | 1 |
| Quota de stockage | Stockage de l'index > 1,8 Go | 2 |
| Budget | Dépense mensuelle > seuil | 3 |

### Microsoft 365

- Alerte Purview « Téléchargement inhabituel de fichiers » sur le site — utile aussi bien contre
  l'exfiltration que contre une synchronisation OneDrive lancée par erreur sur toute la bibliothèque.
- Alerte de quota de stockage SharePoint à 90 %.

---

## 8.4 Runbook d'incident

### Aucun document ne remonte depuis ce matin

1. Le flux `01-ingestion-mail` est-il activé ? *(vérifier en premier : la suspension automatique
   après échecs répétés est la cause la plus fréquente)*
2. Les connexions sont-elles valides ? Une connexion Outlook expire après changement de mot de passe.
3. Dernier run : quelle erreur ?
4. Y a-t-il eu des mails dans le dossier surveillé ? La règle Outlook fonctionne-t-elle toujours ?
5. Le quota de runs Power Automate est-il atteint ?
6. **Rien n'est perdu** : corriger, puis relancer `02-import-historique` sur la période concernée.

### Un document est introuvable en recherche

1. Est-il dans SharePoint ? (Vue « Tout le fonds », filtre sur le nom)
2. `DocIndexEtat` vaut quoi ? Si ≠ `Indexé`, il sera repris à 07h30 — ou forcer via
   `scrAnomalies`.
3. `DocTexteExtrait` est-il vide ? Alors l'OCR a échoué : consulter `JournalTraitement`, relancer
   l'extraction.
4. Le mot recherché figure-t-il réellement dans le document ? Un scan de mauvaise qualité produit un
   OCR partiel — c'est une limite physique, pas un bug.
5. Y a-t-il un filtre actif dans l'application ? (Cause n° 1 des « il a disparu ».)

### La recherche est devenue lente

1. Métriques Azure : latence et throttling.
2. Taille de l'index vs quota du niveau.
3. Requête trop large ? `searchMode: all` est-il bien appliqué ?
4. Si la latence est stable côté Azure, le ralentissement vient de Power Apps : contrôler l'absence
   d'appel dans une propriété de galerie.
5. Palliatif immédiat : passer à 2 réplicas (effet en quelques minutes, réversible).

### Suspicion de violation de données

1. **Isoler** : révoquer les sessions (`Revoke-MgUserSignInSession`), désactiver le compte suspect.
2. **Constater** : journal d'audit Purview, `FileAccessed` / `FileDownloaded` sur la période.
3. **Qualifier** : quelles données, combien de personnes concernées, quel risque.
4. **Notifier** : CNIL sous 72 h si risque pour les personnes ; information des personnes si risque
   élevé.
5. **Documenter** : toute violation est consignée dans le registre, **y compris celles qui ne sont
   pas notifiées** (art. 33.5).
6. **Corriger** puis rotation complète des secrets.

---

## 8.5 Reconstruction complète de l'index

À faire après un changement de schéma, une corruption, ou en test annuel.

```powershell
./scripts/azure/Deploy-AzureAISearch.ps1 -ServiceName docflow-compta `
    -ResourceGroup rg-docflow -Recreer

./scripts/azure/Reindex-Complet.ps1 `
    -SiteUrl "https://moncabinet.sharepoint.com/sites/CabinetCompta" `
    -SearchUrl "https://docflow-compta.search.windows.net" `
    -TailleLot 500
```

Durée observée : ~20 minutes pour 10 000 documents, en lots de 500 (limite de l'API : 1 000 documents
ou 16 Mo par appel).

Pendant la reconstruction, la recherche renvoie des résultats partiels. Deux options :
- basculer temporairement le flux `03-recherche-documents` sur le mode SharePoint natif (une variable
  d'environnement suffit) ;
- ou construire un nouvel index et basculer un alias — plus propre, mais les alias exigent un peu plus
  d'outillage.

**Le texte extrait est stocké dans `DocTexteExtrait`** : la reconstruction ne rappelle pas Document
Intelligence, donc elle ne coûte rien en OCR. C'est la raison d'être de cette colonne, au-delà du
palier 1 — sans elle, chaque reconstruction serait une refacturation intégrale de l'océrisation.

---

## 8.6 Trajectoire de capacité

| Volume | Palier | Points de vigilance |
|---|---|---|
| < 5 000 docs | Basic, 1 réplica | Rien de particulier |
| 5 000 – 50 000 | Basic, 1 réplica | Surveiller la taille de l'index (2 Go). Vérifier que toutes les vues filtrent sur colonne indexée |
| 50 000 – 200 000 | Standard S1 | Envisager une bibliothèque par exercice pour rester loin des limites de liste |
| > 200 000 | S1, 2 réplicas | Archivage des exercices clos dans un site distinct, index séparé |

Limites SharePoint à garder en mémoire : **30 millions d'éléments par bibliothèque** (théorique),
**5 000 éléments par vue non indexée** (opérationnel, c'est celle qui mord en premier),
**20 colonnes indexées par liste**, **400 caractères de chemin complet**.

---

## 8.7 Journal des versions

À tenir dans `CHANGELOG.md` à la racine. Une ligne par livraison :

```
## 1.2.0 — 2026-06-15
### Ajouté
- Extraction du numéro de commande sur les factures fournisseurs
### Modifié
- Seuil de confiance IA porté de 0,75 à 0,80
### Corrigé
- Doublons créés lorsque deux PJ d'un même mail portaient le même nom
```

Sans ce journal, la question « depuis quand ce champ n'est plus rempli ? » n'a pas de réponse.

---

Suite : [09 — Import Outlook](09-import-outlook.md)

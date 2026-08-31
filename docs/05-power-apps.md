# 05 — Interface Power Apps

Livrable demandé : *« Architecture de l'interface Power Apps et exemples de code Power Fx pour les
formules complexes (notamment la recherche full-text et l'affichage dynamique). »*

Les formules complètes, prêtes à coller, sont dans [`powerapps/formules/`](../powerapps/formules/).

---

## 5.1 Parti pris d'interface

Une application utilisée quarante fois par jour n'est pas une application de démonstration. Trois
règles ont guidé la conception :

1. **Un seul écran fait 90 % du travail.** Recherche, résultats et aperçu cohabitent. Aucun aller-retour
   entre écrans pour consulter trois documents.
2. **Le clavier avant la souris.** `Ctrl+K` place le curseur dans la recherche, `↑ ↓` parcourent les
   résultats, `Entrée` ouvre l'aperçu, `Échap` referme. Un comptable qui saisit vite ne doit jamais
   quitter le clavier.
3. **Zéro téléchargement pour lire.** L'aperçu est intégré. Le téléchargement reste possible, mais
   c'est une action explicite, pas le mode de consultation par défaut.

Palette : fond `#FAFAFA`, surfaces blanches, texte `#1A1A1A`, accent `#0F6CBD` (bleu Fluent),
alerte `#B85C00`, erreur `#C4314B`. Une seule police (Segoe UI), trois tailles. Rien d'autre : sur un
outil professionnel, la sobriété est une fonctionnalité — elle réduit la charge visuelle sur des
sessions de plusieurs heures.

---

## 5.2 Écrans

| Écran | Rôle |
|---|---|
| `scrRecherche` | **Écran principal.** Barre de recherche, facettes, liste de résultats, volet de détail avec aperçu |
| `scrImport` | Import de l'historique Outlook + dépôt manuel de fichiers |
| `scrAnomalies` | Documents non classés, en erreur ou en quarantaine — la file de traitement manuel |
| `scrParametres` | Référentiel clients, règles de classification, état du système |

### Disposition de `scrRecherche`

```
┌────────────────────────────────────────────────────────────────────────────┐
│  DocFlow Compta      🔍 [ facture edf mars                     ]  ⏎        │  72 px
│                         12 résultats · 340 ms                              │
├──────────────┬──────────────────────────────┬──────────────────────────────┤
│ FILTRES      │  RÉSULTATS                   │  DÉTAIL                      │
│ 240 px       │  380 px                      │  reste                       │
│              │                              │                              │
│ Année        │ ┌──────────────────────────┐ │  2026-03-14_DUPONT_...pdf    │
│ ☑ 2026  (128)│ │ 📄 Facture EDF mars 2026 │ │  ┌────────────┬───────────┐  │
│ ☐ 2025  ( 94)│ │ DUPONT SARL · Facture    │ │  │            │ Expéditeur│  │
│              │ │ « …montant TTC de        │ │  │            │ EDF Entr. │  │
│ Client       │ │ 1 284,50 € au titre de   │ │  │  APERÇU    │           │  │
│ ☐ DUPONT (42)│ │ la consommation de       │ │  │   PDF      │ Reçu le   │  │
│ ☐ MARTIN (31)│ │ mars… »                  │ │  │  intégré   │ 14/03/26  │  │
│              │ │ 14/03/2026 · 1 284,50 €  │ │  │            │           │  │
│ Type         │ └──────────────────────────┘ │  │            │ Objet     │  │
│ ☐ Facture(88)│ ┌──────────────────────────┐ │  │            │ Votre f…  │  │
│ ☐ Relevé (24)│ │ 📄 Relevé EDF février    │ │  │            │           │  │
│              │ │ …                        │ │  └────────────┴───────────┘  │
│ Période      │ └──────────────────────────┘ │  [Ouvrir le mail] [Télécharger]│
│ [__] → [__]  │                              │  [Valider] [Reclasser]        │
│              │                              │                              │
│ Montant      │                              │  N° F2026-0142 · HT 1070,42   │
│ [__] → [__]  │                              │  TVA 214,08 · TTC 1284,50 ⚠0,74│
└──────────────┴──────────────────────────────┴──────────────────────────────┘
```

Sous 900 px de large (tablette, mobile), le volet Filtres devient un panneau escamotable et le volet
Détail passe en plein écran par-dessus les résultats. Une seule propriété pilote tout :
`App.Width < 900`.

---

## 5.3 `App.OnStart` — initialisation

```powerappsfl
// ─── Contexte utilisateur ───────────────────────────────────────────────
Set(gblUtilisateur, User());
Set(gblEstAdmin, gblUtilisateur.Email = "moi@moncabinet.fr");

// ─── Constantes ─────────────────────────────────────────────────────────
Set(gblTaillePage, 25);
Set(gblCouleurs, {
    Fond:      RGBA(250, 250, 250, 1),
    Surface:   RGBA(255, 255, 255, 1),
    Texte:     RGBA( 26,  26,  26, 1),
    TexteDoux: RGBA(106, 106, 106, 1),
    Accent:    RGBA( 15, 108, 189, 1),
    Alerte:    RGBA(184,  92,   0, 1),
    Erreur:    RGBA(196,  49,  75, 1),
    Bordure:   RGBA(225, 225, 225, 1)
});

// ─── Référentiels chargés une fois (volumes faibles, pas de délégation) ──
ClearCollect(colClients,
    SortByColumns(
        Filter('Clients', CliActif = true),
        "Title", SortOrder.Ascending
    )
);
ClearCollect(colTypes, Choices('DocumentsComptables'.DocTypeDocument));
ClearCollect(colAnnees, Sequence(6, Year(Today()), -1));

// ─── État de la recherche ───────────────────────────────────────────────
Set(gblRequete, "");
Set(gblPage, 0);
Set(gblNbResultats, 0);
Set(gblDureeMs, 0);
Clear(colResultats);
Clear(colFacettes);
Set(gblDocSelectionne, Blank());

// ─── Compteurs d'anomalies pour le badge de navigation ──────────────────
Set(gblNbAnomalies,
    CountRows(
        Filter('DocumentsComptables',
            DocStatutTraitement.Value = "En erreur"
            Or DocClientTexte = "_NON CLASSE"
        )
    )
);

Navigate(scrRecherche);
```

> `Filter` sur `DocStatutTraitement.Value` n'est **pas délégable** en SharePoint (comparaison sur une
> colonne de choix). Avec quelques milliers de lignes, `CountRows` renverra un compte tronqué à 2 000.
> Solution retenue dans l'application : ce compteur est alimenté par le flux `04-supervision`, qui
> écrit le total exact dans la liste `ParametresApplication`. Lire un compteur pré-calculé plutôt que
> de le recalculer côté client est la règle générale à appliquer chaque fois qu'une agrégation
> non délégable apparaît.

---

## 5.4 La recherche plein texte — la formule centrale

### Pourquoi passer par un flux

Power Fx ne peut pas lire le contenu d'un PDF, et le connecteur SharePoint n'expose pas l'API de
recherche. `Search()` et `Filter()` n'interrogent que des **valeurs de colonnes**. La recherche de
contenu passe donc obligatoirement par `03-recherche-documents`, qui encapsule le moteur (SharePoint
ou Azure) et renvoie un JSON normalisé.

Bénéfice secondaire, décisif à l'usage : plus aucun problème de délégation. Le tri, la pagination et
le filtrage sont faits par le moteur ; Power Apps ne manipule qu'une collection de 25 lignes.

### Formule complète

```powerappsfl
// ══ btnRechercher.OnSelect ═══════════════════════════════════════════════
// Également appelée par txtRecherche.OnSelect (touche Entrée)
// et par tout changement de facette.

// 1. Garde-fous
If(
    Len(Trim(txtRecherche.Text)) < 2 And IsEmpty(colFiltresActifs),
    Notify("Saisissez au moins 2 caractères ou choisissez un filtre.",
           NotificationType.Warning, 3000);
    // Sortie anticipée : Power Fx n'a pas de Return, on encadre la suite
    Set(gblAnnulerRecherche, true),
    Set(gblAnnulerRecherche, false)
);

If(Not(gblAnnulerRecherche),

    UpdateContext({locChargement: true});
    Set(gblChrono, Now());
    Set(gblRequete, Trim(txtRecherche.Text));

    // 2. Construction du filtre OData transmis au moteur.
    //    Concat() sur une collection plutôt qu'une cascade de If() imbriqués :
    //    ajouter un filtre demain = ajouter une ligne, pas réécrire la formule.
    ClearCollect(colFiltresActifs,
        Ungroup(
            Table(
                { f: If(!IsBlank(cmbAnnee.Selected.Value),
                        "annee eq " & cmbAnnee.Selected.Value, "") },
                { f: If(!IsBlank(cmbClient.Selected.Title),
                        "client eq '" & Substitute(cmbClient.Selected.Title, "'", "''") & "'", "") },
                { f: If(!IsBlank(cmbType.Selected.Value),
                        "typeDocument eq '" & Substitute(cmbType.Selected.Value, "'", "''") & "'", "") },
                { f: If(!IsBlank(dpDebut.SelectedDate),
                        "dateReception ge " & Text(dpDebut.SelectedDate, "yyyy-mm-dd") & "T00:00:00Z", "") },
                { f: If(!IsBlank(dpFin.SelectedDate),
                        "dateReception le " & Text(dpFin.SelectedDate, "yyyy-mm-dd") & "T23:59:59Z", "") },
                { f: If(Value(txtMontantMin.Text) > 0,
                        "montantTTC ge " & Text(Value(txtMontantMin.Text), "[$-en-US]0.00"), "") },
                { f: If(Value(txtMontantMax.Text) > 0,
                        "montantTTC le " & Text(Value(txtMontantMax.Text), "[$-en-US]0.00"), "") },
                { f: If(tglSeulementPdf.Value, "extension eq 'pdf'", "") }
            ),
            "f"
        )
    );
    // Note : Substitute(x, "'", "''") échappe les apostrophes — sans cela,
    // un client nommé « L'Atelier » casse le filtre OData.
    // Le montant est formaté en locale en-US : le moteur attend un point décimal,
    // pas la virgule française.

    Set(gblFiltreOData,
        Concat(Filter(colFiltresActifs, !IsBlank(Value)), Value, " and ")
    );

    // 3. Appel du moteur
    Set(gblReponse,
        'DocFlow-RechercheDocuments'.Run(
            gblRequete,
            gblFiltreOData,
            Text(gblPage * gblTaillePage),
            Text(gblTaillePage),
            drpTri.Selected.Value            // "pertinence" | "date_desc" | "date_asc" | "montant_desc"
        )
    );

    // 4. Désérialisation du JSON en collection typée.
    //    Table(ParseJSON(...)) produit une table à colonne unique « Value »
    //    de type Untyped ; chaque champ doit être converti explicitement.
    ClearCollect(colResultats,
        ForAll(
            Table(ParseJSON(gblReponse.resultats)),
            {
                Id:             Text(ThisRecord.Value.id),
                ItemId:         Text(ThisRecord.Value.itemId),
                Nom:            Text(ThisRecord.Value.nomFichier),
                Extrait:        Text(ThisRecord.Value.extrait),
                Client:         Text(ThisRecord.Value.client),
                TypeDocument:   Text(ThisRecord.Value.typeDocument),
                ExpediteurNom:  Text(ThisRecord.Value.expediteurNom),
                ExpediteurMail: Text(ThisRecord.Value.expediteurAdresse),
                Objet:          Text(ThisRecord.Value.mailObjet),
                DateReception:  DateTimeValue(Text(ThisRecord.Value.dateReception)),
                MontantTTC:     Value(ThisRecord.Value.montantTTC),
                NumeroFacture:  Text(ThisRecord.Value.numeroFacture),
                Extension:      Text(ThisRecord.Value.extension),
                UrlSharePoint:  Text(ThisRecord.Value.sharePointUrl),
                LienMail:       Text(ThisRecord.Value.mailWebLink),
                Score:          Value(ThisRecord.Value.score),
                Confiance:      Value(ThisRecord.Value.confiance)
            }
        )
    );

    // 5. Facettes renvoyées par le moteur : les compteurs affichés sont réels,
    //    pas estimés côté client.
    ClearCollect(colFacettes,
        ForAll(
            Table(ParseJSON(gblReponse.facettes)),
            {
                Champ:  Text(ThisRecord.Value.champ),
                Valeur: Text(ThisRecord.Value.valeur),
                Nombre: Value(ThisRecord.Value.nombre)
            }
        )
    );

    Set(gblNbResultats, Value(gblReponse.total));
    Set(gblDureeMs, DateDiff(gblChrono, Now(), TimeUnit.Milliseconds));
    Set(gblDocSelectionne, First(colResultats));
    UpdateContext({locChargement: false});

    If(gblNbResultats = 0,
        Notify("Aucun document ne correspond. Essayez moins de mots ou retirez un filtre.",
               NotificationType.Information, 4000)
    )
);
```

### Recherche au fil de la frappe, sans marteler le moteur

Un `OnChange` qui déclenche la recherche à chaque touche envoie 15 requêtes pour « facture edf ».
La temporisation se fait avec un `Timer` — c'est le seul mécanisme d'attente non bloquante de Power
Apps.

```powerappsfl
// txtRecherche.OnChange
UpdateContext({locDerniereFrappe: Now()});
Reset(tmrDebounce);
UpdateContext({locTimerActif: true});

// tmrDebounce   Duration = 450   Repeat = false   AutoStart = false
// tmrDebounce.Start
locTimerActif

// tmrDebounce.OnTimerEnd
UpdateContext({locTimerActif: false});
If(Len(Trim(txtRecherche.Text)) >= 2, Select(btnRechercher));
```

### Autocomplétion

```powerappsfl
// lstSuggestions.Items
If(Len(txtRecherche.Text) >= 3,
    ForAll(
        Table(ParseJSON('DocFlow-Autocompletion'.Run(txtRecherche.Text).suggestions)),
        { Texte: Text(ThisRecord.Value.text) }
    ),
    Blank()
)
```

---

## 5.5 Galerie de résultats

```powerappsfl
// galResultats.Items
colResultats                       // déjà triée et paginée par le moteur

// galResultats.OnSelect
Set(gblDocSelectionne, ThisItem);
Select(btnChargerApercu)

// Bandeau coloré à gauche de chaque vignette : le type se lit d'un coup d'œil
// rctType.Fill
Switch(ThisItem.TypeDocument,
    "Facture fournisseur", RGBA( 15, 108, 189, 1),
    "Facture client",      RGBA(  0, 120,  90, 1),
    "Relevé bancaire",     RGBA(106,  60, 160, 1),
    "Note de frais",       RGBA(184,  92,   0, 1),
    "Bulletin de paie",    RGBA(160,  40,  90, 1),
    "Déclaration fiscale", RGBA( 60,  90, 120, 1),
    RGBA(150, 150, 150, 1)
)

// Extrait avec surlignage des termes trouvés.
// Contrôle HtmlText, pas Label — le moteur renvoie des <mark>.
// htmExtrait.HtmlText
"<div style='font-family:Segoe UI;font-size:13px;color:#4A4A4A;line-height:1.45'>" &
Substitute(
    Substitute(ThisItem.Extrait, "<mark>",  "<span style='background:#FFF3C4;font-weight:600'>"),
    "</mark>", "</span>"
) & "</div>"

// Ligne de métadonnées
// lblMeta.Text
ThisItem.Client & " · " & ThisItem.TypeDocument &
If(!IsBlank(ThisItem.NumeroFacture), " · n° " & ThisItem.NumeroFacture, "") &
" · " & Text(ThisItem.DateReception, "dd/mm/yyyy") &
If(ThisItem.MontantTTC > 0, " · " & Text(ThisItem.MontantTTC, "[$-fr-FR]# ##0,00 €"), "")

// Icône selon le format
// imgIcone.Image
Switch(Lower(ThisItem.Extension),
    "pdf",  imgPdf,
    "xlsx", imgExcel, "xls",  imgExcel, "csv", imgExcel,
    "docx", imgWord,  "doc",  imgWord,
    "png",  imgImage, "jpg",  imgImage, "jpeg", imgImage, "tiff", imgImage,
    imgFichier
)
```

### Navigation au clavier

```powerappsfl
// scrRecherche.OnKeyDown  (propriété disponible sur les écrans récents ;
//                          sinon, utiliser des boutons masqués avec raccourcis)
Switch(Self.Key,
    "ArrowDown", If(gblIndexSel < CountRows(colResultats) - 1,
                    Set(gblIndexSel, gblIndexSel + 1);
                    Set(gblDocSelectionne, Index(colResultats, gblIndexSel + 1));
                    Select(btnChargerApercu)),
    "ArrowUp",   If(gblIndexSel > 0,
                    Set(gblIndexSel, gblIndexSel - 1);
                    Set(gblDocSelectionne, Index(colResultats, gblIndexSel + 1));
                    Select(btnChargerApercu)),
    "Escape",    Set(gblDocSelectionne, Blank())
)
```

---

## 5.6 Volet Détail — aperçu sans téléchargement

### Le contrôle Visionneuse PDF et sa contrainte

Le contrôle `PDF viewer` accepte une URL ou une chaîne `data:`. Passer directement l'URL SharePoint
échoue dans la plupart des cas : le contrôle s'exécute dans un contexte iframe qui ne porte pas le
cookie d'authentification SharePoint, et l'utilisateur voit un cadre vide sans message d'erreur.

**La méthode fiable est de récupérer le contenu en base64 via un flux** et de l'injecter en `data:`
URI. Le flux s'exécute avec la connexion de l'utilisateur, donc les permissions SharePoint continuent
de s'appliquer intégralement — on ne contourne aucun contrôle d'accès.

```powerappsfl
// btnChargerApercu.OnSelect
If(IsBlank(gblDocSelectionne),
    Set(gblApercuB64, Blank()),

    UpdateContext({locApercu: true});
    Set(gblApercuErreur, "");

    // Au-delà de ~8 Mo, le base64 (≈ +33 %) sature la variable et fige le client.
    // On bascule alors sur l'ouverture externe plutôt que de faire ramer l'app.
    If(gblDocSelectionne.TailleOctets > 8 * 1024 * 1024,
        Set(gblApercuB64, Blank());
        Set(gblApercuErreur, "Document volumineux — utilisez « Ouvrir dans SharePoint »."),

        With(
            { r: 'DocFlow-ObtenirContenu'.Run(gblDocSelectionne.ItemId) },
            If(r.statut = "OK",
                Set(gblApercuB64, r.contenuBase64),
                Set(gblApercuB64, Blank());
                Set(gblApercuErreur, "Aperçu indisponible : " & r.message)
            )
        )
    );
    UpdateContext({locApercu: false})
)

// pdfApercu.Document
If(IsBlank(gblApercuB64),
    Blank(),
    "data:application/pdf;base64," & gblApercuB64
)

// pdfApercu.Visible
!IsBlank(gblApercuB64) And Lower(gblDocSelectionne.Extension) = "pdf"

// imgApercu.Image        (images : même principe, autre type MIME)
"data:image/" &
    If(Lower(gblDocSelectionne.Extension) = "jpg", "jpeg", Lower(gblDocSelectionne.Extension)) &
    ";base64," & gblApercuB64

// lblApercuIndispo.Text  (formats non prévisualisables : xlsx, docx, zip…)
"Aperçu non disponible pour les fichiers ." & Upper(gblDocSelectionne.Extension) &
Char(10) & "Ouvrez le document dans Microsoft 365 pour le consulter."
```

### Panneau de métadonnées, côte à côte avec le document

```powerappsfl
// galMetadonnees.Items — table construite à la volée, ce qui permet de masquer
// proprement les champs vides plutôt que d'afficher des lignes « — »
Filter(
    Table(
        { Ordre: 1,  Libelle: "Expéditeur",
          Valeur: gblDocSelectionne.ExpediteurNom & " <" & gblDocSelectionne.ExpediteurMail & ">",
          Type: "texte" },
        { Ordre: 2,  Libelle: "Reçu le",
          Valeur: Text(gblDocSelectionne.DateReception, "dddd d mmmm yyyy 'à' hh:mm", "fr-FR"),
          Type: "texte" },
        { Ordre: 3,  Libelle: "Objet du mail",
          Valeur: gblDocSelectionne.Objet, Type: "texte" },
        { Ordre: 4,  Libelle: "Client",
          Valeur: gblDocSelectionne.Client, Type: "texte" },
        { Ordre: 5,  Libelle: "Type",
          Valeur: gblDocSelectionne.TypeDocument, Type: "texte" },
        { Ordre: 6,  Libelle: "N° de facture",
          Valeur: gblDocSelectionne.NumeroFacture, Type: "texte" },
        { Ordre: 7,  Libelle: "Montant HT",
          Valeur: Text(gblDocSelectionne.MontantHT, "[$-fr-FR]# ##0,00 €"), Type: "montant" },
        { Ordre: 8,  Libelle: "TVA",
          Valeur: Text(gblDocSelectionne.MontantTVA, "[$-fr-FR]# ##0,00 €"), Type: "montant" },
        { Ordre: 9,  Libelle: "Montant TTC",
          Valeur: Text(gblDocSelectionne.MontantTTC, "[$-fr-FR]# ##0,00 €"), Type: "montant" },
        { Ordre: 10, Libelle: "Nom du fichier",
          Valeur: gblDocSelectionne.Nom, Type: "texte" }
    ),
    !IsBlank(Valeur) And Valeur <> "0,00 €" And Valeur <> " <>"
)

// lblValeur.Color — les champs extraits par IA sous le seuil de confiance
// passent en orange : on ne présente jamais une lecture automatique
// avec la même autorité qu'une donnée saisie.
If(ThisItem.Type = "montant" And gblDocSelectionne.Confiance < 0.8,
    gblCouleurs.Alerte,
    gblCouleurs.Texte
)

// lblAvertissementIA.Visible
gblDocSelectionne.Confiance > 0 And gblDocSelectionne.Confiance < 0.8

// lblAvertissementIA.Text
"⚠ Montants lus automatiquement (confiance " &
Text(gblDocSelectionne.Confiance, "0 %") & ") — à vérifier sur le document."
```

### Actions du volet

```powerappsfl
// btnOuvrirMail.OnSelect      ← l'exigence « retrouver le mail d'origine »
Launch(gblDocSelectionne.LienMail, {}, LaunchTarget.New)

// btnOuvrirSharePoint.OnSelect
Launch(gblDocSelectionne.UrlSharePoint & "?web=1", {}, LaunchTarget.New)

// btnTelecharger.OnSelect
Download(gblDocSelectionne.UrlSharePoint)

// btnValider.OnSelect
Patch('DocumentsComptables',
      LookUp('DocumentsComptables', ID = Value(gblDocSelectionne.ItemId)),
      { DocStatutTraitement: { Value: "Validé" } });
Notify("Document validé.", NotificationType.Success, 2000);
RemoveIf(colResultats, Id = gblDocSelectionne.Id);
Set(gblDocSelectionne, First(colResultats))

// btnReclasser.OnSelect  → ouvre un panneau de correction client/type
UpdateContext({locPanneauReclassement: true})

// btnEnregistrerReclassement.OnSelect
Patch('DocumentsComptables',
      LookUp('DocumentsComptables', ID = Value(gblDocSelectionne.ItemId)),
      {
          DocClient:       cmbReclassClient.Selected,
          DocClientTexte:  cmbReclassClient.Selected.Title,
          DocTypeDocument: { Value: cmbReclassType.Selected.Value },
          DocStatutTraitement: { Value: "Validé" }
      });
// Réindexation immédiate, sinon la correction n'est pas visible en recherche
'DocFlow-ReindexerDocument'.Run(gblDocSelectionne.ItemId);
Notify("Reclassé et réindexé.", NotificationType.Success, 2500);
UpdateContext({locPanneauReclassement: false});
Select(btnRechercher)
```

Ce dernier point mérite d'être souligné : **toute modification de métadonnée doit repousser le
document dans l'index**. Sans cela, l'application affiche une valeur et le moteur en connaît une
autre — la divergence est silencieuse et détruit la confiance dans l'outil en quelques jours.

---

## 5.7 Pagination

```powerappsfl
// btnPageSuivante.OnSelect
Set(gblPage, gblPage + 1); Select(btnRechercher)

// btnPagePrecedente.OnSelect
Set(gblPage, Max(0, gblPage - 1)); Select(btnRechercher)

// btnPageSuivante.DisplayMode
If((gblPage + 1) * gblTaillePage < gblNbResultats, DisplayMode.Edit, DisplayMode.Disabled)

// lblPagination.Text
"Résultats " & (gblPage * gblTaillePage + 1) &
" à " & Min((gblPage + 1) * gblTaillePage, gblNbResultats) &
" sur " & gblNbResultats & "  ·  " & gblDureeMs & " ms"
```

Toute facette modifiée doit remettre `gblPage` à 0, sinon l'utilisateur atterrit page 4 d'un résultat
qui n'en compte qu'une : `Set(gblPage, 0); Select(btnRechercher)`.

---

## 5.8 Écran `scrImport` — import Outlook et dépôt manuel

```powerappsfl
// btnLancerImport.OnSelect
If(IsBlank(dpImportDebut.SelectedDate) || IsBlank(dpImportFin.SelectedDate),
    Notify("Choisissez une période.", NotificationType.Error, 3000),

    UpdateContext({locImport: true});
    Set(gblResultatImport,
        'DocFlow-ImportHistorique'.Run(
            Text(dpImportDebut.SelectedDate, "yyyy-mm-dd"),
            Text(dpImportFin.SelectedDate,   "yyyy-mm-dd"),
            Coalesce(cmbDossierOutlook.Selected.Value, "Inbox"),
            txtFiltreExpediteur.Text,
            tglSeulementAvecPJ.Value,
            tglSimulation.Value
        )
    );
    UpdateContext({locImport: false});
    Notify(
        If(tglSimulation.Value, "SIMULATION — ", "") &
        gblResultatImport.nbMails & " mail(s), " &
        gblResultatImport.nbFichiers & " fichier(s), " &
        gblResultatImport.nbDoublons & " doublon(s), " &
        gblResultatImport.nbErreurs & " erreur(s).",
        If(Value(gblResultatImport.nbErreurs) > 0,
           NotificationType.Warning, NotificationType.Success),
        10000
    )
)
```

Le commutateur **Simulation** est activé par défaut. Un import rétroactif sur trois ans est une
opération à fort impact ; il faut pouvoir en voir le résultat avant qu'il ne se produise.

### Dépôt manuel de fichiers

```powerappsfl
// attPieces.OnChange — contrôle « Pièces jointes » détaché d'un formulaire
ForAll(
    attPieces.Attachments As pj,
    'DocFlow-TraiterFichier'.Run(
        pj.Name,
        JSON(pj.Value, JSONFormat.IncludeBinaryData),
        cmbDepotClient.Selected.Title,
        cmbDepotType.Selected.Value,
        "Dépôt manuel"
    )
);
Notify(CountRows(attPieces.Attachments) & " fichier(s) envoyé(s) au traitement.",
       NotificationType.Success, 4000);
Reset(attPieces)
```

`JSON(..., JSONFormat.IncludeBinaryData)` produit une chaîne `data:...;base64,...` que le flux découpe
avec `last(split(chaine, ','))` pour obtenir le base64 pur.

---

## 5.9 Écran `scrAnomalies`

```powerappsfl
// galAnomalies.Items — colonnes indexées, filtres délégables
SortByColumns(
    Filter('DocumentsComptables',
        StartsWith(DocClientTexte, "_NON CLASSE")
        Or DocIndexEtat.Value = "Erreur"
    ),
    "DocDateCapture", SortOrder.Descending
)

// btnRattacherLot.OnSelect — rattachement en masse à un client
ForAll(
    Filter(galAnomalies.AllItems, chkSelection.Value) As doc,
    Patch('DocumentsComptables', doc,
        {
            DocClient:      cmbLotClient.Selected,
            DocClientTexte: cmbLotClient.Selected.Title,
            DocStatutTraitement: { Value: "Validé" }
        }
    )
);
'DocFlow-ReindexerLot'.Run(
    Concat(Filter(galAnomalies.AllItems, chkSelection.Value), Text(ID), ",")
);
Notify("Lot rattaché et réindexé.", NotificationType.Success, 3000);
Refresh('DocumentsComptables')
```

`StartsWith` est délégable en SharePoint ; `in` et `Search()` sur du texte ne le sont pas
complètement. C'est pour cette raison que `_NON CLASSE` est un **préfixe** et non un drapeau
booléen : le filtre reste exécuté côté serveur au-delà de 5 000 lignes.

---

## 5.10 Performance — les cinq règles appliquées

| Règle | Application ici |
|---|---|
| **Rien de lourd dans `OnStart`** | Seuls les référentiels (< 200 lignes) sont chargés ; aucun accès à la bibliothèque de documents |
| **Le serveur trie et pagine** | La galerie ne reçoit jamais plus de 25 lignes |
| **Pas d'appel dans une propriété de galerie** | Un `LookUp` dans `Items` d'une galerie = un appel réseau par ligne visible, à chaque défilement |
| **`With()` plutôt que des variables jetables** | Réduit le nombre de variables globales et les recalculs en cascade |
| **Chargement différé des écrans** | `Paramètres > Fonctionnalités à venir > Chargement différé` activé |

Objectifs mesurés en recette : démarrage < 3 s, recherche < 1,5 s bout-en-bout, affichage de l'aperçu
d'un PDF de 2 Mo < 2 s.

---

Suite : [06 — Sécurité et conformité RGPD](06-securite-rgpd.md)

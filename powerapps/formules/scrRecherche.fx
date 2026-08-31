// ════════════════════════════════════════════════════════════════════════════
//  DocFlow Compta — écran scrRecherche
//  Barre de recherche, facettes, galerie de résultats, volet Détail + aperçu.
//  Conception et justifications : docs/05 §5.4 à §5.7.
// ════════════════════════════════════════════════════════════════════════════


// ══ btnRechercher.OnSelect ══════════════════════════════════════════════════
// Appelée aussi par txtRecherche.OnSelect (Entrée) et par tout changement
// de facette. C'est le point d'entrée unique de la recherche.

If(
    Len(Trim(txtRecherche.Text)) < 2 And IsEmpty(Filter(colFiltresActifs, !IsBlank(Value))),
    Notify("Saisissez au moins 2 caractères ou choisissez un filtre.",
           NotificationType.Warning, 3000);
    Set(gblAnnulerRecherche, true),
    Set(gblAnnulerRecherche, false)
);

If(Not(gblAnnulerRecherche),

    UpdateContext({ locChargement: true });
    Set(gblChrono, Now());
    Set(gblRequete, Trim(txtRecherche.Text));

    // ── Filtre OData transmis au moteur ────────────────────────────────────
    // Construction par table plutôt que par If() imbriqués : ajouter un
    // critère demain, c'est ajouter une ligne.
    ClearCollect(colFiltresActifs,
        Ungroup(
            Table(
                { f: If(!IsBlank(cmbAnnee.Selected.Value),
                        "annee eq " & cmbAnnee.Selected.Value, "") },
                { f: If(!IsBlank(cmbClient.Selected.Title),
                        "client eq '" & Substitute(cmbClient.Selected.Title, "'", "''") & "'", "") },
                { f: If(!IsBlank(cmbType.Selected.Value),
                        "typeDocument eq '" & Substitute(cmbType.Selected.Value, "'", "''") & "'", "") },
                { f: If(!IsBlank(txtExpediteur.Text),
                        "expediteurAdresse eq '" & Substitute(Lower(Trim(txtExpediteur.Text)), "'", "''") & "'", "") },
                { f: If(!IsBlank(dpDebut.SelectedDate),
                        "dateReception ge " & Text(dpDebut.SelectedDate, "yyyy-mm-dd") & "T00:00:00Z", "") },
                { f: If(!IsBlank(dpFin.SelectedDate),
                        "dateReception le " & Text(dpFin.SelectedDate, "yyyy-mm-dd") & "T23:59:59Z", "") },
                // Locale en-US imposée : le moteur attend un point décimal.
                { f: If(Value(txtMontantMin.Text) > 0,
                        "montantTTC ge " & Text(Value(txtMontantMin.Text), "[$-en-US]0.00"), "") },
                { f: If(Value(txtMontantMax.Text) > 0,
                        "montantTTC le " & Text(Value(txtMontantMax.Text), "[$-en-US]0.00"), "") },
                { f: If(tglSeulementPdf.Value, "extension eq 'pdf'", "") },
                { f: If(tglSeulementScannes.Value, "ocrApplique eq true", "") }
            ),
            "f"
        )
    );

    Set(gblFiltreOData,
        Concat(Filter(colFiltresActifs, !IsBlank(Value)), Value, " and ")
    );

    // ── Appel du moteur ───────────────────────────────────────────────────
    Set(gblReponse,
        'DocFlow-RechercheDocuments'.Run(
            gblRequete,
            gblFiltreOData,
            Text(gblPage * gblTaillePage),
            Text(gblTaillePage),
            Coalesce(drpTri.Selected.Cle, "pertinence")
        )
    );

    // ── Désérialisation ───────────────────────────────────────────────────
    // Table(ParseJSON(...)) donne une table à colonne unique « Value » de type
    // Untyped : chaque champ doit être converti explicitement.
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
                MontantHT:      Value(ThisRecord.Value.montantHT),
                NumeroFacture:  Text(ThisRecord.Value.numeroFacture),
                Extension:      Text(ThisRecord.Value.extension),
                Confiance:      Value(ThisRecord.Value.confiance),
                TailleOctets:   Value(ThisRecord.Value.tailleOctets),
                UrlSharePoint:  Text(ThisRecord.Value.sharePointUrl),
                LienMail:       Text(ThisRecord.Value.mailWebLink),
                Score:          Value(ThisRecord.Value.score)
            }
        )
    );

    // Facettes renvoyées par le moteur : les compteurs affichés sont réels.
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
    Set(gblIndexSel, 0);
    Set(gblDocSelectionne, First(colResultats));
    UpdateContext({ locChargement: false });

    If(!IsBlank(gblDocSelectionne), Select(btnChargerApercu));

    If(gblNbResultats = 0,
        Notify("Aucun document ne correspond. Essayez moins de mots ou retirez un filtre.",
               NotificationType.Information, 4000)
    )
);


// ══ Recherche au fil de la frappe (temporisation) ═══════════════════════════
// Sans temporisation, « facture edf » déclenche 12 requêtes.
// tmrDebounce : Duration = 450, Repeat = false, AutoStart = false

// txtRecherche.OnChange
Reset(tmrDebounce);
UpdateContext({ locTimerActif: true })

// tmrDebounce.Start
locTimerActif

// tmrDebounce.OnTimerEnd
UpdateContext({ locTimerActif: false });
Set(gblPage, 0);
If(Len(Trim(txtRecherche.Text)) >= 2, Select(btnRechercher))


// ══ Autocomplétion ══════════════════════════════════════════════════════════
// lstSuggestions.Items
If(Len(txtRecherche.Text) >= 3 And locTimerActif,
    ForAll(
        Table(ParseJSON('DocFlow-Autocompletion'.Run(txtRecherche.Text).suggestions)),
        { Texte: Text(ThisRecord.Value.text) }
    ),
    Blank()
)

// lstSuggestions.OnSelect
Reset(tmrDebounce);
UpdateContext({ locTimerActif: false });
Set(gblRequete, ThisItem.Texte);
Set(gblPage, 0);
Select(btnRechercher)


// ══ Facettes ════════════════════════════════════════════════════════════════

// galFacetteClient.Items
SortByColumns(Filter(colFacettes, Champ = "client"), "Nombre", SortOrder.Descending)

// galFacetteType.Items
SortByColumns(Filter(colFacettes, Champ = "typeDocument"), "Nombre", SortOrder.Descending)

// lblFacette.Text
ThisItem.Valeur & "  (" & ThisItem.Nombre & ")"

// Toute facette modifiée remet la pagination à zéro : sans cela l'utilisateur
// atterrit page 4 d'un résultat qui n'en compte qu'une.
// cmbClient.OnChange / cmbType.OnChange / cmbAnnee.OnChange / dp*.OnChange
Set(gblPage, 0);
Select(btnRechercher)

// btnReinitialiserFiltres.OnSelect
Reset(cmbAnnee); Reset(cmbClient); Reset(cmbType);
Reset(dpDebut); Reset(dpFin);
Reset(txtMontantMin); Reset(txtMontantMax); Reset(txtExpediteur);
Reset(tglSeulementPdf); Reset(tglSeulementScannes);
Set(gblPage, 0);
Select(btnRechercher)


// ══ Galerie de résultats ════════════════════════════════════════════════════

// galResultats.Items
colResultats

// galResultats.OnSelect
Set(gblDocSelectionne, ThisItem);
Set(gblIndexSel, CountRows(Filter(colResultats, Score > ThisItem.Score)));
Select(btnChargerApercu)

// rctType.Fill — bandeau coloré : le type se lit d'un coup d'œil
Switch(ThisItem.TypeDocument,
    "Facture fournisseur", RGBA( 15, 108, 189, 1),
    "Facture client",      RGBA(  0, 120,  90, 1),
    "Relevé bancaire",     RGBA(106,  60, 160, 1),
    "Note de frais",       RGBA(184,  92,   0, 1),
    "Bulletin de paie",    RGBA(160,  40,  90, 1),
    "Déclaration fiscale", RGBA( 60,  90, 120, 1),
    "Corps de mail",       RGBA(150, 150, 150, 1),
    RGBA(180, 180, 180, 1)
)

// rctSelection.Visible — surbrillance de la ligne active
ThisItem.Id = gblDocSelectionne.Id

// htmExtrait.HtmlText — surlignage des termes trouvés
// Contrôle HtmlText, pas Label : le moteur renvoie des balises <mark>.
"<div style='font-family:Segoe UI;font-size:13px;color:#4A4A4A;line-height:1.45'>" &
Substitute(
    Substitute(ThisItem.Extrait, "<mark>",  "<span style='background:#FFF3C4;font-weight:600'>"),
    "</mark>", "</span>"
) & "</div>"

// lblMeta.Text
ThisItem.Client & " · " & ThisItem.TypeDocument &
If(!IsBlank(ThisItem.NumeroFacture), " · n° " & ThisItem.NumeroFacture, "") &
" · " & Text(ThisItem.DateReception, "dd/mm/yyyy") &
If(ThisItem.MontantTTC > 0, " · " & Text(ThisItem.MontantTTC, "[$-fr-FR]# ##0,00 €"), "")

// imgIcone.Image
Switch(Lower(ThisItem.Extension),
    "pdf",  imgPdf,
    "xlsx", imgExcel, "xls", imgExcel, "csv", imgExcel,
    "docx", imgWord,  "doc", imgWord,
    "png",  imgImage, "jpg", imgImage, "jpeg", imgImage, "tiff", imgImage,
    imgFichier
)


// ══ Navigation au clavier ═══════════════════════════════════════════════════
// scrRecherche.OnKeyDown
Switch(Self.Key,
    "ArrowDown",
        If(gblIndexSel < CountRows(colResultats) - 1,
            Set(gblIndexSel, gblIndexSel + 1);
            Set(gblDocSelectionne, Index(colResultats, gblIndexSel + 1));
            Select(btnChargerApercu)
        ),
    "ArrowUp",
        If(gblIndexSel > 0,
            Set(gblIndexSel, gblIndexSel - 1);
            Set(gblDocSelectionne, Index(colResultats, gblIndexSel + 1));
            Select(btnChargerApercu)
        ),
    "Escape",
        Set(gblDocSelectionne, Blank())
)


// ══ Volet Détail — aperçu sans téléchargement ═══════════════════════════════

// btnChargerApercu.OnSelect
If(IsBlank(gblDocSelectionne),
    Set(gblApercuB64, Blank()),

    UpdateContext({ locApercu: true });
    Set(gblApercuErreur, "");
    Set(gblApercuB64, Blank());

    // Au-delà du seuil, le base64 (+33 % de volume) fige le client.
    // On bascule alors sur l'ouverture externe plutôt que de faire ramer l'app.
    If(gblDocSelectionne.TailleOctets > gblTailleMaxApercuMo * 1024 * 1024,
        Set(gblApercuErreur,
            "Document volumineux (" &
            Round(gblDocSelectionne.TailleOctets / 1048576, 1) &
            " Mo) — utilisez « Ouvrir dans SharePoint »."),

        With(
            { r: 'DocFlow-ObtenirContenu'.Run(gblDocSelectionne.ItemId) },
            If(r.statut = "OK",
                Set(gblApercuB64, r.contenuBase64),
                Set(gblApercuErreur, "Aperçu indisponible : " & r.message)
            )
        )
    );
    UpdateContext({ locApercu: false })
)

// pdfApercu.Document
If(IsBlank(gblApercuB64), Blank(), "data:application/pdf;base64," & gblApercuB64)

// pdfApercu.Visible
!IsBlank(gblApercuB64) And Lower(gblDocSelectionne.Extension) = "pdf"

// imgApercu.Image
"data:image/" &
    If(Lower(gblDocSelectionne.Extension) = "jpg", "jpeg", Lower(gblDocSelectionne.Extension)) &
    ";base64," & gblApercuB64

// imgApercu.Visible
!IsBlank(gblApercuB64) And Lower(gblDocSelectionne.Extension) in ["png","jpg","jpeg","tiff","bmp"]

// lblApercuIndispo.Visible
!IsBlank(gblDocSelectionne) And IsBlank(gblApercuB64) And Not(locApercu)

// lblApercuIndispo.Text
If(!IsBlank(gblApercuErreur),
    gblApercuErreur,
    "Aperçu non disponible pour les fichiers ." & Upper(gblDocSelectionne.Extension) &
    Char(10) & "Ouvrez le document dans Microsoft 365 pour le consulter."
)


// ══ Panneau de métadonnées, côte à côte avec le document ════════════════════

// galMetadonnees.Items
// Table construite à la volée : les champs vides disparaissent au lieu
// d'afficher des lignes « — ».
Filter(
    Table(
        { Ordre: 1,  Libelle: "Expéditeur",
          Valeur: Trim(gblDocSelectionne.ExpediteurNom & " " &
                       If(!IsBlank(gblDocSelectionne.ExpediteurMail),
                          "<" & gblDocSelectionne.ExpediteurMail & ">", "")),
          Type: "texte" },
        { Ordre: 2,  Libelle: "Reçu le",
          Valeur: Text(gblDocSelectionne.DateReception,
                       "dddd d mmmm yyyy 'à' hh:mm", "fr-FR"),
          Type: "texte" },
        { Ordre: 3,  Libelle: "Objet du mail",
          Valeur: gblDocSelectionne.Objet, Type: "texte" },
        { Ordre: 4,  Libelle: "Client",
          Valeur: gblDocSelectionne.Client, Type: "texte" },
        { Ordre: 5,  Libelle: "Type de document",
          Valeur: gblDocSelectionne.TypeDocument, Type: "texte" },
        { Ordre: 6,  Libelle: "N° de facture",
          Valeur: gblDocSelectionne.NumeroFacture, Type: "texte" },
        { Ordre: 7,  Libelle: "Montant HT",
          Valeur: If(gblDocSelectionne.MontantHT > 0,
                     Text(gblDocSelectionne.MontantHT, "[$-fr-FR]# ##0,00 €"), ""),
          Type: "montant" },
        { Ordre: 8,  Libelle: "Montant TTC",
          Valeur: If(gblDocSelectionne.MontantTTC > 0,
                     Text(gblDocSelectionne.MontantTTC, "[$-fr-FR]# ##0,00 €"), ""),
          Type: "montant" },
        { Ordre: 9,  Libelle: "Nom du fichier",
          Valeur: gblDocSelectionne.Nom, Type: "texte" },
        { Ordre: 10, Libelle: "Taille",
          Valeur: Round(gblDocSelectionne.TailleOctets / 1024, 0) & " Ko", Type: "texte" }
    ),
    !IsBlank(Valeur)
)

// lblValeur.Color — un champ lu par l'IA n'a jamais l'autorité d'une saisie
If(ThisItem.Type = "montant" And gblDocSelectionne.Confiance > 0
   And gblDocSelectionne.Confiance < gblSeuilConfiance,
    gblCouleurs.Alerte,
    gblCouleurs.Texte
)

// lblAvertissementIA.Visible
gblDocSelectionne.Confiance > 0 And gblDocSelectionne.Confiance < gblSeuilConfiance

// lblAvertissementIA.Text
"⚠ Montants lus automatiquement (confiance " &
Text(gblDocSelectionne.Confiance, "0 %") & ") — à vérifier sur le document."


// ══ Actions du volet Détail ═════════════════════════════════════════════════

// btnOuvrirMail.OnSelect — retrouver le message d'origine dans Outlook
Launch(gblDocSelectionne.LienMail, {}, LaunchTarget.New)

// btnOuvrirMail.DisplayMode
If(IsBlank(gblDocSelectionne.LienMail), DisplayMode.Disabled, DisplayMode.Edit)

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
Set(gblDocSelectionne, First(colResultats));
If(!IsBlank(gblDocSelectionne), Select(btnChargerApercu))

// btnReclasser.OnSelect
Reset(cmbReclassClient); Reset(cmbReclassType);
UpdateContext({ locPanneauReclassement: true })

// btnEnregistrerReclassement.OnSelect
// Toute modification de métadonnée repousse le document dans l'index :
// sans cela l'application affiche une valeur et le moteur en connaît une autre.
Patch('DocumentsComptables',
      LookUp('DocumentsComptables', ID = Value(gblDocSelectionne.ItemId)),
      {
          DocClient:           cmbReclassClient.Selected,
          DocClientTexte:      cmbReclassClient.Selected.Title,
          DocTypeDocument:     { Value: cmbReclassType.Selected.Value },
          DocStatutTraitement: { Value: "Validé" }
      });
'DocFlow-ReindexerDocument'.Run(gblDocSelectionne.ItemId);
Notify("Reclassé et réindexé.", NotificationType.Success, 2500);
UpdateContext({ locPanneauReclassement: false });
Select(btnRechercher)


// ══ Pagination ══════════════════════════════════════════════════════════════

// btnPageSuivante.OnSelect
Set(gblPage, gblPage + 1); Select(btnRechercher)

// btnPagePrecedente.OnSelect
Set(gblPage, Max(0, gblPage - 1)); Select(btnRechercher)

// btnPageSuivante.DisplayMode
If(PeutPageSuivante, DisplayMode.Edit, DisplayMode.Disabled)

// btnPagePrecedente.DisplayMode
If(PeutPagePrecedente, DisplayMode.Edit, DisplayMode.Disabled)

// lblPagination.Text
LibellePagination


// ══ États vides et chargement ═══════════════════════════════════════════════

// lblEtatVide.Visible
Not(locChargement) And IsEmpty(colResultats) And !IsBlank(gblRequete)

// lblEtatVide.Text
"Aucun document ne correspond à « " & gblRequete & " »." & Char(10) & Char(10) &
"Pistes :" & Char(10) &
"• retirer un filtre actif" & Char(10) &
"• employer moins de mots" & Char(10) &
"• vérifier que le document a bien été indexé (écran Anomalies)"

// lblAccueil.Visible
Not(locChargement) And IsEmpty(colResultats) And IsBlank(gblRequete)

// lblAccueil.Text
"Recherchez dans le contenu de vos documents." & Char(10) &
"Le texte des PDF, y compris scannés, est interrogeable."

// spnChargement.Visible
locChargement Or locApercu

// lblBadgeAnomalies.Text / .Visible
gblNbAnomalies      /      gblNbAnomalies > 0

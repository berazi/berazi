// ════════════════════════════════════════════════════════════════════════════
//  DocFlow Compta — écrans scrImport et scrAnomalies
//  Import Outlook, dépôt manuel, file de traitement des anomalies.
//  Conception : docs/05 §5.8-5.9, docs/09.
// ════════════════════════════════════════════════════════════════════════════


// ╔══════════════════════════════════════════════════════════════════════════╗
// ║  scrImport — reprise de l'historique Outlook                             ║
// ╚══════════════════════════════════════════════════════════════════════════╝

// scrImport.OnVisible
// Le commutateur Simulation est activé PAR DÉFAUT : un import rétroactif sur
// trois ans est une opération à fort impact, on doit pouvoir en voir le
// résultat avant qu'il ne se produise.
Reset(tglSimulation);
UpdateContext({ locImport: false });
Set(gblResultatImport, Blank());
ClearCollect(colCampagnes,
    SortByColumns(
        Filter('ImportsHistoriques', Created > DateAdd(Today(), -90)),
        "Created", SortOrder.Descending
    )
);
ClearCollect(colDossiersOutlook,
    Table(
        { Cle: "Inbox",        Libelle: "Boîte de réception" },
        { Cle: "_A_ARCHIVER",  Libelle: "_A_ARCHIVER (recommandé)" },
        { Cle: "Archive",      Libelle: "Archive" },
        { Cle: "SentItems",    Libelle: "Éléments envoyés" }
    )
)


// ══ btnLancerImport.OnSelect ════════════════════════════════════════════════
If(IsBlank(dpImportDebut.SelectedDate) || IsBlank(dpImportFin.SelectedDate),
    Notify("Choisissez une période de début et de fin.", NotificationType.Error, 3000),

    If(DateDiff(dpImportDebut.SelectedDate, dpImportFin.SelectedDate, TimeUnit.Days) > 120
       And Not(tglSimulation.Value),
        Notify(
            "Période supérieure à 4 mois. L'action Outlook plafonne à 250 messages : " &
            "découpez en tranches, ou utilisez le script PowerShell pour la reprise initiale.",
            NotificationType.Warning, 8000
        ),

        UpdateContext({ locImport: true });
        Set(gblResultatImport,
            'DocFlow-ImportHistorique'.Run(
                Text(dpImportDebut.SelectedDate, "yyyy-mm-dd"),
                Text(dpImportFin.SelectedDate,   "yyyy-mm-dd"),
                Coalesce(cmbDossierOutlook.Selected.Cle, "Inbox"),
                Trim(txtFiltreExpediteur.Text),
                If(tglSeulementAvecPJ.Value, "true", "false"),
                If(tglSimulation.Value, "true", "false")
            )
        );
        UpdateContext({ locImport: false });

        Notify(
            If(tglSimulation.Value, "SIMULATION — ", "") &
            gblResultatImport.nbMails    & " mail(s), " &
            gblResultatImport.nbFichiers & " fichier(s), " &
            gblResultatImport.nbDoublons & " doublon(s), " &
            gblResultatImport.nbErreurs  & " erreur(s).",
            If(Value(gblResultatImport.nbErreurs) > 0,
               NotificationType.Warning, NotificationType.Success),
            10000
        );

        ClearCollect(colCampagnes,
            SortByColumns(
                Filter('ImportsHistoriques', Created > DateAdd(Today(), -90)),
                "Created", SortOrder.Descending
            )
        )
    )
)

// btnLancerImport.Text
If(tglSimulation.Value, "Simuler l'import", "Lancer l'import réel")

// btnLancerImport.Fill
If(tglSimulation.Value, gblCouleurs.TexteDoux, gblCouleurs.Accent)

// btnLancerImport.DisplayMode
If(locImport, DisplayMode.Disabled, DisplayMode.Edit)

// lblAvertissementSimulation.Visible
Not(tglSimulation.Value)

// lblAvertissementSimulation.Text
"⚠ Mode réel : les documents seront écrits dans SharePoint." & Char(10) &
"Les doublons sont détectés automatiquement — relancer une période déjà " &
"importée ne crée rien en double."


// ══ Suivi des campagnes ═════════════════════════════════════════════════════

// galCampagnes.Items
colCampagnes

// lblCampagneResume.Text
ThisItem.Title & "  ·  " &
Text(ThisItem.ImpDateDebut, "dd/mm/yyyy") & " → " & Text(ThisItem.ImpDateFin, "dd/mm/yyyy") &
Char(10) &
ThisItem.ImpNbMailsLus & " mails · " & ThisItem.ImpNbFichiers & " fichiers · " &
ThisItem.ImpNbDoublons & " doublons · " & ThisItem.ImpNbErreurs & " erreurs"

// lblCampagneStatut.Color
Switch(ThisItem.ImpStatut.Value,
    "Terminé",    gblCouleurs.Succes,
    "En cours",   gblCouleurs.Accent,
    "Interrompu", gblCouleurs.Alerte,
    gblCouleurs.Erreur
)

// btnReprendreCampagne.Visible — reprise exacte grâce au curseur
ThisItem.ImpStatut.Value = "Interrompu" And !IsBlank(ThisItem.ImpCurseur)

// btnReprendreCampagne.OnSelect
UpdateContext({ locImport: true });
Set(gblResultatImport,
    'DocFlow-ImportHistorique'.Run(
        Text(DateValue(ThisItem.ImpCurseur), "yyyy-mm-dd"),
        Text(ThisItem.ImpDateFin, "yyyy-mm-dd"),
        ThisItem.ImpDossier,
        "",
        "true",
        "false"
    )
);
UpdateContext({ locImport: false });
Notify("Reprise terminée : " & gblResultatImport.nbFichiers & " fichier(s).",
       NotificationType.Success, 6000)


// ══ Dépôt manuel de fichiers ════════════════════════════════════════════════
// Pour les documents qui n'arrivent pas par mail : remis en main propre,
// téléchargés d'un portail fournisseur, scannés.

// attPieces.OnChange
// JSON(..., IncludeBinaryData) produit une chaîne « data:...;base64,... » ;
// le flux isole le base64 avec last(split(chaine, ',')).
If(cmbDepotClient.Selected.Title = Blank(),
    Notify("Choisissez un client avant d'envoyer.", NotificationType.Warning, 3000),

    UpdateContext({ locDepot: true });
    ForAll(
        attPieces.Attachments As pj,
        'DocFlow-TraiterFichier'.Run(
            pj.Name,
            JSON(pj.Value, JSONFormat.IncludeBinaryData),
            cmbDepotClient.Selected.Title,
            Coalesce(cmbDepotType.Selected.Value, "Non déterminé"),
            "Dépôt manuel"
        )
    );
    UpdateContext({ locDepot: false });
    Notify(CountRows(attPieces.Attachments) & " fichier(s) envoyé(s) au traitement.",
           NotificationType.Success, 4000);
    Reset(attPieces)
)

// lblFormatsAcceptes.Text
"PDF, Word, Excel, CSV, images (JPG/PNG/TIFF), e-mails (.eml/.msg), archives ZIP." &
Char(10) & "Taille maximale : 45 Mo par fichier."


// ╔══════════════════════════════════════════════════════════════════════════╗
// ║  scrAnomalies — file de traitement manuel                               ║
// ╚══════════════════════════════════════════════════════════════════════════╝

// scrAnomalies.OnVisible
Set(gblFiltreAnomalie, "non_classes");
UpdateContext({ locChargementAnomalies: false })

// galAnomalies.Items
// StartsWith est délégable en SharePoint ; c'est la raison pour laquelle
// « _NON CLASSE » est un PRÉFIXE et non un drapeau booléen — le filtre reste
// exécuté côté serveur au-delà de 5 000 lignes.
SortByColumns(
    Switch(gblFiltreAnomalie,
        "non_classes",
            Filter('DocumentsComptables', StartsWith(DocClientTexte, "_NON CLASSE")),
        "erreurs",
            Filter('DocumentsComptables', DocStatutTraitement.Value = "En erreur"),
        "non_indexes",
            Filter('DocumentsComptables', DocIndexEtat.Value <> "Indexé"),
        "quarantaine",
            Filter('DocumentsComptables', DocStatutTraitement.Value = "Quarantaine"),
        Filter('DocumentsComptables', StartsWith(DocClientTexte, "_NON CLASSE"))
    ),
    "DocDateCapture", SortOrder.Descending
)

// btnFiltreNonClasses.OnSelect  (idem pour les autres onglets)
Set(gblFiltreAnomalie, "non_classes")

// btnFiltreNonClasses.Fill
If(gblFiltreAnomalie = "non_classes", gblCouleurs.AccentDoux, gblCouleurs.Surface)


// ══ Rattachement en lot ═════════════════════════════════════════════════════
// L'action la plus rentable de l'application : un expéditeur récurrent mal
// rattaché génère des dizaines de non-classés, corrigés ici en un geste.

// btnRattacherLot.OnSelect
If(IsBlank(cmbLotClient.Selected.Title),
    Notify("Choisissez le client de destination.", NotificationType.Warning, 3000),

    UpdateContext({ locChargementAnomalies: true });

    ForAll(
        Filter(galAnomalies.AllItems, chkSelection.Value) As doc,
        Patch('DocumentsComptables', doc.ThisRecord,
            {
                DocClient:           cmbLotClient.Selected,
                DocClientTexte:      cmbLotClient.Selected.Title,
                DocStatutTraitement: { Value: "Validé" }
            }
        )
    );

    'DocFlow-ReindexerLot'.Run(
        Concat(Filter(galAnomalies.AllItems, chkSelection.Value), Text(ThisRecord.ID), ",")
    );

    UpdateContext({ locChargementAnomalies: false });
    Notify(
        CountRows(Filter(galAnomalies.AllItems, chkSelection.Value)) &
        " document(s) rattachés à " & cmbLotClient.Selected.Title & " et réindexés.",
        NotificationType.Success, 4000
    );
    Refresh('DocumentsComptables')
)

// btnRattacherLot.DisplayMode
If(CountRows(Filter(galAnomalies.AllItems, chkSelection.Value)) > 0,
   DisplayMode.Edit, DisplayMode.Disabled)

// lblSelection.Text
CountRows(Filter(galAnomalies.AllItems, chkSelection.Value)) & " sélectionné(s)"


// ══ Ajouter l'expéditeur au référentiel client ══════════════════════════════
// Traiter la cause plutôt que le symptôme : rattacher les 40 documents d'un
// fournisseur sans enregistrer son adresse garantit de recommencer le mois
// prochain.

// btnAjouterAuReferentiel.OnSelect
With(
    { c: LookUp('Clients', Title = cmbLotClient.Selected.Title) },
    Patch('Clients', c,
        {
            CliEmails: Trim(
                Coalesce(c.CliEmails, "") & Char(10) &
                Lower(ThisItem.MailExpediteurAdresse)
            )
        }
    )
);
Notify(
    ThisItem.MailExpediteurAdresse & " ajouté au client " &
    cmbLotClient.Selected.Title & ". Les prochains mails seront rattachés automatiquement.",
    NotificationType.Success, 5000
);
ClearCollect(colClients,
    SortByColumns(Filter('Clients', CliActif = true), "Title", SortOrder.Ascending)
)


// ══ Relancer l'indexation d'un document ═════════════════════════════════════

// btnReindexer.OnSelect
'DocFlow-ReindexerDocument'.Run(Text(ThisItem.ID));
Notify("Indexation relancée.", NotificationType.Success, 2000);
Refresh('DocumentsComptables')

// btnOuvrirMailAnomalie.OnSelect
Launch(ThisItem.MailWebLink, {}, LaunchTarget.New)

// lblAnomalieDetail.Text
ThisItem.FileLeafRef & Char(10) &
"De : " & Coalesce(ThisItem.MailExpediteurNom, ThisItem.MailExpediteurAdresse) & Char(10) &
"Objet : " & ThisItem.MailObjet & Char(10) &
"Capturé le " & Text(ThisItem.DocDateCapture, "dd/mm/yyyy hh:mm") &
"  ·  index : " & ThisItem.DocIndexEtat.Value

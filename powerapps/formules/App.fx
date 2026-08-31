// ════════════════════════════════════════════════════════════════════════════
//  DocFlow Compta — App.OnStart
//  Formules prêtes à coller. Commentaires de conception : docs/05 §5.3.
// ════════════════════════════════════════════════════════════════════════════

// ─── Contexte utilisateur ───────────────────────────────────────────────────
Set(gblUtilisateur, User());
Set(gblEstAdmin, gblUtilisateur.Email = "moi@moncabinet.fr");
Set(gblEstMobile, App.Width < 900);

// ─── Constantes d'affichage ─────────────────────────────────────────────────
Set(gblTaillePage, 25);
Set(gblCouleurs, {
    Fond:      RGBA(250, 250, 250, 1),
    Surface:   RGBA(255, 255, 255, 1),
    Texte:     RGBA( 26,  26,  26, 1),
    TexteDoux: RGBA(106, 106, 106, 1),
    Accent:    RGBA( 15, 108, 189, 1),
    AccentDoux:RGBA(232, 241, 250, 1),
    Alerte:    RGBA(184,  92,   0, 1),
    Succes:    RGBA(  0, 120,  90, 1),
    Erreur:    RGBA(196,  49,  75, 1),
    Bordure:   RGBA(225, 225, 225, 1),
    Surlignage:RGBA(255, 243, 196, 1)
});

// ─── Référentiels : volumes faibles, chargés une seule fois ─────────────────
ClearCollect(colClients,
    SortByColumns(Filter('Clients', CliActif = true), "Title", SortOrder.Ascending)
);
ClearCollect(colTypes, Choices('DocumentsComptables'.DocTypeDocument));
ClearCollect(colAnnees, Sequence(6, Year(Today()), -1));
ClearCollect(colTris,
    Table(
        { Cle: "pertinence",   Libelle: "Pertinence" },
        { Cle: "date_desc",    Libelle: "Plus récent d'abord" },
        { Cle: "date_asc",     Libelle: "Plus ancien d'abord" },
        { Cle: "montant_desc", Libelle: "Montant décroissant" }
    )
);

// ─── État de la recherche ───────────────────────────────────────────────────
Set(gblRequete, "");
Set(gblFiltreOData, "");
Set(gblPage, 0);
Set(gblNbResultats, 0);
Set(gblDureeMs, 0);
Set(gblIndexSel, 0);
Set(gblDocSelectionne, Blank());
Set(gblApercuB64, Blank());
Set(gblApercuErreur, "");
Set(gblAnnulerRecherche, false);
Clear(colResultats);
Clear(colFacettes);

// ─── Compteur d'anomalies : valeur pré-calculée par 04-supervision ──────────
// Recalculer ici une agrégation non délégable renverrait un compte tronqué.
Set(gblNbAnomalies,
    Value(
        Coalesce(
            LookUp('ParametresApplication', Title = "NbAnomalies", ParValeur),
            "0"
        )
    )
);

Set(gblSeuilConfiance,
    Value(
        Coalesce(
            LookUp('ParametresApplication', Title = "SeuilConfianceIA", ParValeur),
            "0.8"
        )
    )
);

Set(gblTailleMaxApercuMo,
    Value(
        Coalesce(
            LookUp('ParametresApplication', Title = "TailleMaxApercuMo", ParValeur),
            "8"
        )
    )
);

Navigate(scrRecherche);


// ════════════════════════════════════════════════════════════════════════════
//  App.OnError — journalisation silencieuse plutôt que bandeau rouge
// ════════════════════════════════════════════════════════════════════════════
Patch('JournalTraitement', Defaults('JournalTraitement'),
    {
        Title:            "PowerApps-" & Text(Now(), "yyyymmddhhmmss"),
        JrnFlux:          "Application",
        JrnEtape:         FirstError.Source,
        JrnNiveau:        { Value: "Erreur" },
        JrnMessage:       FirstError.Message,
        JrnStatutReprise: { Value: "Sans objet" },
        JrnDateEvenement: Now()
    }
);
Notify("Une erreur est survenue. Elle a été enregistrée.", NotificationType.Error, 4000)


// ════════════════════════════════════════════════════════════════════════════
//  App.Formulas — formules nommées, évaluées à la demande
//  Préférables aux variables globales : pas de recalcul en cascade, pas de
//  dépendance à l'ordre d'exécution de OnStart.
// ════════════════════════════════════════════════════════════════════════════
LargeurPanneauFiltres = If(gblEstMobile, 0, 240);
LargeurPanneauDetail  = If(gblEstMobile, App.Width, App.Width - 240 - 380);
ADesResultats         = CountRows(colResultats) > 0;
PeutPageSuivante      = (gblPage + 1) * gblTaillePage < gblNbResultats;
PeutPagePrecedente    = gblPage > 0;
LibellePagination     =
    If(gblNbResultats = 0,
        "Aucun résultat",
        "Résultats " & (gblPage * gblTaillePage + 1) &
        " à "  & Min((gblPage + 1) * gblTaillePage, gblNbResultats) &
        " sur " & gblNbResultats & "  ·  " & gblDureeMs & " ms"
    );

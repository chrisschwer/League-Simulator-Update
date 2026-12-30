# Saisonausgaenge je Liga: die Prognose, gebuendelt zu den Zonen aus
# league_views() plus "Mittelfeld". Ueberlappungsfrei, Zeilensumme 1.
#
# Eigene Einheit, weil zwei Seiten daraus lesen: der Hingucker der Woche und der
# Chancen-Verlauf. Eine zweite Zonendefinition soll es nicht geben.

.hg_hole <- function(name, data_env) {
  if (!is.null(name) && exists(name, envir = data_env, inherits = FALSE)) {
    get(name, envir = data_env, inherits = FALSE)
  } else {
    NULL
  }
}

# Die Ausgangsspalten EINES Panels (`top` oder `bottom` aus league_views()) als
# benannte Liste Label -> benannter Vektor Kuerzel -> Wahrscheinlichkeit.
#
# Platzgruppen werden aus der Prognosematrix summiert (negative Grenzen zaehlen
# von unten, wie in .resolve_bounds()), berechnete Spalten (Regionalligen)
# unveraendert uebernommen. `computed_optional`-Spalten sind ZUSAETZLICHE
# Zahlen ("Abstieg gesamt" neben "Abstieg"), keine eigenen Ausgaenge: Sie
# zaehlten dieselbe Masse doppelt und bleiben draussen.
.hg_panel_spalten <- function(panel, data_env) {
  # Direktstaffel mit Aufstiegsverzicht (#320): Existiert das Objekt der
  # Aufstiegsspalte, ersetzt es die Platzgruppe -- wie in render_league_page().
  # Gezaehlt wird dann der erste Berechtigte, nicht Platz 1; ein verzichtender
  # Meister traegt keine Aufstiegswahrscheinlichkeit.
  if (!is.null(panel$aufstieg_source) &&
        !is.null(.hg_hole(panel$aufstieg_source, data_env))) {
    panel <- list(source = panel$aufstieg_source, computed = TRUE,
                  labels = panel$labels)
  }
  computed <- if (is.null(panel$computed)) {
    rep(FALSE, length(panel$labels))
  } else {
    rep_len(as.logical(panel$computed), length(panel$labels))
  }
  if (isTRUE(panel$computed_optional)) {
    # Optional sind nur die berechneten Spalten; die Platzgruppen bleiben.
    behalten <- !computed
    panel$labels <- panel$labels[behalten]
    computed <- computed[behalten]
  }

  spalten <- list()

  if (!all(computed)) {
    obj <- .hg_hole(panel$source, data_env)
    if (is.null(obj)) {
      return(NULL)
    }
    m <- as.matrix(unclass(obj))
    n <- ncol(m)
    grenzen <- panel$groups
    grenzen <- ifelse(grenzen < 0, n + 1 + grenzen, grenzen)
    labels <- panel$labels[!computed]
    for (i in seq_along(labels)) {
      spalten[[labels[i]]] <- rowSums(m[, grenzen[1, i]:grenzen[2, i], drop = FALSE])
    }
  }

  if (any(computed)) {
    quelle <- if (all(computed)) panel$source else panel$computed_source
    obj <- .hg_hole(quelle, data_env)
    if (is.null(obj)) {
      return(NULL)
    }
    df <- as.data.frame(obj)
    for (label in panel$labels[computed]) {
      if (label %in% colnames(df)) {
        spalten[[label]] <- stats::setNames(df[[label]], rownames(df))
      }
    }
  }

  spalten
}

# Die Saisonausgaenge einer Liga als Matrix Teams x Ausgaenge, Zeilensumme 1.
#
# Die Ausgaenge sind die Zonen aus league_views() -- dieselben, die Panels und
# Tabelle zeigen --, der Rest ist "Mittelfeld".
#
# Regionalliga Nord und Bayern: Der erste Berechtigte (ohne Verzicht der
# Meister) bestreitet die Aufstiegsspiele. Die Saison dieses Teams entscheidet
# sich daran, DASS es dort antritt; ob es die Spiele gewinnt, ist eine zweite
# Frage nach dem Ende der Saison. Der Ausgang heisst deshalb "Aufstiegsspiele"
# (P(erster Berechtigter), Attribut des Aufstiegsobjekts) und ersetzt Meister
# und Aufstieg: keine Ueberlappung, keine eigene Zone "verloren". Wer
# verzichtet, spielt nicht: P ist null.
#
# Direktstaffeln (West, Nordost, SuedWest): "Aufstieg" ist P(erster
# Berechtigter) -- mit Verzicht oder Sperre aus dem Aufstiegsobjekt, sonst ist
# der erste Berechtigte der Meister (Platz 1).
#
# 3. Liga und 2. Frauen-Bundesliga: Das obere Panel ist der Rang unter den
# Berechtigten (Ergebnis3_Aufstieg, ADR 0009; gesperrte Zweitvertretungen
# tragen null), das untere der Tabellenplatz. Beide stammen aus demselben Lauf.
# Der Rang unter den Berechtigten ist hoechstens der Tabellenplatz, die Zonen
# ueberlappen also nicht und die Zeilensumme ist hoechstens 1. Die Normierung
# unten faengt nur Rundung und entartete Eingaben ab.
#
# NULL, wenn eine tragende Quelle fehlt: Eine Liga ohne Ausgaenge wird nicht
# bewertet, statt mit halben Zonen falsch zu rangieren.
liga_ausgaenge <- function(view, data_env) {
  basis <- .hg_hole(view$plot_source, data_env)
  if (is.null(basis)) {
    return(NULL)
  }
  teams <- rownames(basis)

  oben <- .hg_panel_spalten(view$top, data_env)
  unten <- .hg_panel_spalten(view$bottom, data_env)
  if (is.null(oben) || is.null(unten)) {
    return(NULL)
  }

  if (all(c("Meister", "Aufstieg") %in% names(oben))) {
    meister <- oben[["Meister"]]
    # Wer die Aufstiegsspiele bestreitet: der erste Berechtigte (Attribut des
    # Aufstiegsobjekts); ohne das Attribut verzichtet niemand, dann der Meister.
    erster <- attr(.hg_hole(view$top$computed_source, data_env), "p_erster_berechtigter")
    spielt <- if (is.null(erster)) meister else unname(erster[names(meister)])
    spielt[is.na(spielt)] <- 0
    oben[["Meister"]] <- NULL
    oben[["Aufstieg"]] <- NULL
    oben <- c(list(Aufstiegsspiele = stats::setNames(spielt, names(meister))), oben)
  }

  je_team <- function(spalte) {
    wert <- unname(spalte[teams])
    wert[is.na(wert)] <- 0
    wert
  }
  m <- vapply(c(oben, unten), je_team, numeric(length(teams)))
  m <- matrix(m, nrow = length(teams), dimnames = list(teams, names(c(oben, unten))))

  summe <- rowSums(m)
  m <- m / pmax(1, summe)
  mittelfeld <- pmax(0, 1 - rowSums(m))

  cbind(m[, names(oben), drop = FALSE],
        Mittelfeld = mittelfeld,
        m[, names(unten), drop = FALSE])
}

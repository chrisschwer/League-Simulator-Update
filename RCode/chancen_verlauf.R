# Chancen-Verlauf: die Saisonausgaenge einer Liga ueber die Saison.
#
# Nichts wird gespeichert, was ein Neustart nicht wiederherstellt: Je Stichtag
# (Berliner Tag mit feststehendem Ergebnis) werden spaetere Ergebnisse
# ausgeblendet und die Saison neu simuliert. Der letzte Punkt ist die aktuelle
# Prognose selbst. Es ist die Prognose des HEUTIGEN Modells zum damaligen
# Ergebnisstand, nicht die damals veroeffentlichte Zahl (ADR 0002, Nachtrag).
#
# Der Schluessel eines Laufs ist ein Hash ueber alles, was seine Prognose
# bestimmt; der Seed folgt daraus. Gleicher Spielstand ergibt damit dieselbe
# Prognose, auch nach einem Neustart des Schedulers.

.cv_dir <- local({
  d <- NULL
  for (f in rev(sys.frames())) {
    if (!is.null(f$ofile)) {
      d <- dirname(f$ofile)
      break
    }
  }
  if (is.null(d) || is.na(d) || !nzchar(d)) "RCode" else d
})

for (.cv_teil in list(
  c("league_registry", "goal_model_args"), c("league_views", "league_views"),
  c("league_details", "STATUS_AWARDED"), c("transform_data", "transform_data"),
  c("rust_integration", "leagueSimulatorRust"), c("render_helpers", ".ergebnis_objektname"),
  c("saisonausgaenge", "liga_ausgaenge"), c("elo_verlauf", "elo_verlauf_saison")
)) {
  if (!exists(.cv_teil[2])) {
    source(file.path(.cv_dir, paste0(.cv_teil[1], ".R")), local = TRUE)
  }
}
rm(.cv_teil)

# Schluessel eines Laufs. `spielplan` kommt aus transform_data(): vier
# Spielspalten, ab Spalte 5 je Team die Start-ELO in Zeile 1.
#
# Staffel-Zuordnung und verfolgte Teams gehoeren NICHT hinein: Sie werten
# dieselben Laeufe nur aus. Alles wird auf einfache Typen gebracht, damit
# integer/double oder tibble/data.frame keinen Unterschied machen.
sim_schluessel <- function(spielplan, n, tormodell = list(), masken = NULL) {
  spielplan_df <- as.data.frame(spielplan)
  teams <- names(spielplan_df)[5:ncol(spielplan_df)]
  neutral <- attr(spielplan, "elo_neutral")
  if (is.null(neutral)) neutral <- rep(FALSE, nrow(spielplan_df))
  zahl <- function(x) if (is.null(x)) NA_real_ else as.numeric(x)

  digest::digest(list(
    heim = as.character(spielplan_df$TeamHeim),
    gast = as.character(spielplan_df$TeamGast),
    tore_heim = as.numeric(spielplan_df$ToreHeim),
    tore_gast = as.numeric(spielplan_df$ToreGast),
    neutral = as.logical(neutral),
    teams = teams,
    elo = as.numeric(unlist(spielplan_df[1, teams], use.names = FALSE)),
    n = as.numeric(n),
    tormodell = c(zahl(tormodell$tore_slope), zahl(tormodell$tore_intercept)),
    masken = lapply(masken, function(m) as.logical(unname(m)))
  ), algo = "sha256")
}

# Seed aus dem Schluessel: 28 Bit, damit er in einen R-Integer passt und in
# JSON als Ganzzahl steht.
sim_seed <- function(schluessel) {
  strtoi(substr(schluessel, 1L, 7L), base = 16L)
}

# --- Speicher ----------------------------------------------------------------

# `haupt`:  je Liga der letzte erfolgreiche Hauptlauf (Spieldaten, Zonen,
#           Stichtage und deren Schluessel).
# `punkte`: je Liga Schluessel -> Zonenmatrix (Kuerzel x Zonen).
chancen_speicher_neu <- function() {
  speicher <- new.env(parent = emptyenv())
  speicher$haupt <- list()
  speicher$punkte <- list()
  speicher
}

# Nur anlegen, wenn es ihn noch nicht gibt: Der Loop sourct seine Module bei
# jedem Aufruf neu, und der Tageslauf soll die Punkte des Fruehlaufs behalten.
if (!exists(".chancen_speicher", inherits = FALSE)) {
  .chancen_speicher <- chancen_speicher_neu()
}

# --- Stichtage ---------------------------------------------------------------

.cv_hauptrunde <- function(fixtures) {
  runden <- if (is.data.frame(fixtures$league)) fixtures$league$round else NULL
  if (is.null(runden)) {
    return(rep(TRUE, length(fixtures$fixture$id)))
  }
  is_regular_season_round(as.character(runden))
}

.cv_anstoss <- function(fixtures) {
  datum <- as.character(fixtures$fixture$date)
  datum <- sub("Z$", "+0000", datum)
  datum <- sub("([+-]\\d{2}):(\\d{2})$", "\\1\\2", datum)
  as.POSIXct(datum, format = "%Y-%m-%dT%H:%M:%S%z", tz = "UTC")
}

.cv_tag <- function(fixtures) format(.cv_anstoss(fixtures), "%Y-%m-%d", tz = "Europe/Berlin")

# Wie transform_data(): beendet oder gewertet, und beide Tore da.
.cv_steht <- function(fixtures) {
  fixtures$fixture$status$short %in% c(STATUS_BEENDET, STATUS_AWARDED) &
    !is.na(fixtures$goals$home) & !is.na(fixtures$goals$away)
}

# Berliner Tage mit feststehendem Ergebnis der Hauptrunde, aufsteigend.
chancen_stichtage <- function(fixtures) {
  tage <- .cv_tag(fixtures)[.cv_steht(fixtures) & .cv_hauptrunde(fixtures)]
  sort(unique(tage[!is.na(tage)]))
}

# Die Spieldaten, wie sie am Abend des Stichtags aussahen; NA = vor dem ersten
# Spiel. Ausgeblendet wird VOR transform_data(), danach fehlt das Datum.
chancen_stand <- function(fixtures, stichtag) {
  tag <- .cv_tag(fixtures)
  bekannt <- .cv_steht(fixtures) & !is.na(stichtag) & !is.na(tag) & tag <= stichtag
  fixtures$fixture$status$short[!bekannt] <- "NS"
  fixtures$goals$home[!bekannt] <- NA
  fixtures$goals$away[!bekannt] <- NA
  fixtures
}

# Schluessel eines Punktes, ohne transform_data(): hundert Stichtage in fuenf
# Ligen waeren sonst zu teuer. Statt der Anstosszeiten zaehlt die REIHENFOLGE,
# denn nur sie geht in die Simulation ein.
.cv_punkt_schluessel <- function(fixtures, stichtag, teams, n) {
  stand <- chancen_stand(fixtures, stichtag)
  dabei <- which(.cv_hauptrunde(stand))
  dabei <- dabei[order(as.character(stand$fixture$date)[dabei], na.last = TRUE)]
  heim <- stand$teams$home$id[dabei]
  gast <- stand$teams$away$id[dabei]
  zeilen <- as.data.frame(teams)[teams$TeamID %in% c(heim, gast), ]
  digest::digest(list(
    as.numeric(heim), as.numeric(gast), as.character(stand$fixture$status$short[dabei]),
    as.numeric(stand$goals$home[dabei]), as.numeric(stand$goals$away[dabei]),
    lapply(as.list(zeilen[order(zeilen$TeamID), ]), as.character), as.numeric(n)
  ), algo = "sha256")
}

# --- Rechnung ----------------------------------------------------------------

# Die Zonen einer Prognose (Kuerzel x Zonen, Zeilensumme 1). Der Rang unter den
# Berechtigten reist als Attribut der Prognose mit (ADR 0009).
chancen_zonen <- function(key, prognose) {
  env <- new.env(parent = emptyenv())
  assign(.ergebnis_objektname(key), prognose, envir = env)
  rang <- attr(prognose, "eligible_rank_probabilities")
  if (!is.null(rang)) {
    assign(.ergebnis_objektname(paste0(key, "_aufstieg")), rang[[1]], envir = env)
  }
  zonen <- liga_ausgaenge(unclass(league_views())[[key]], env)
  if (is.null(zonen)) {
    stop("keine Saisonausgaenge fuer ", key, call. = FALSE)
  }
  zonen
}

.cv_punkt_rechnen <- function(key, haupt, stichtag) {
  liga <- league_registry()[[key]]$api_id
  spielplan <- transform_data(chancen_stand(haupt$fixtures, stichtag), haupt$teams)
  tormodell <- goal_model_args(liga)
  masken <- NULL
  if (has_promotion_restriction(liga)) {
    masken <- list(suppressWarnings(berechtigung_aus_teamlist(spielplan, haupt$teams, liga)))
  }
  prognose <- suppressMessages(leagueSimulatorRust(
    spielplan, n = haupt$n, seed = sim_seed(sim_schluessel(spielplan, haupt$n, tormodell, masken)),
    toreSlope = tormodell$tore_slope, toreIntercept = tormodell$tore_intercept,
    eligibilityMasks = masken
  ))
  chancen_zonen(key, prognose)
}

# Haelt den erfolgreichen Hauptlauf einer Liga fest: Grundlage aller Punkte und
# selbst der letzte. Punkte, deren Schluessel nicht mehr vorkommt, fallen weg.
chancen_hauptlauf_merken <- function(key, fixtures, teams, prognose, n,
                                     speicher = .chancen_speicher) {
  # Zuerst weg mit dem alten Stand: Scheitert das Festhalten, soll die Seite
  # nicht eine andere Prognose zeigen als die Ligaseite.
  speicher$haupt[[key]] <- NULL
  stichtage <- c(NA_character_, chancen_stichtage(fixtures))
  schluessel <- vapply(stichtage, function(tag) {
    .cv_punkt_schluessel(fixtures, tag, teams, n)
  }, character(1), USE.NAMES = FALSE)
  haupt <- list(fixtures = fixtures, teams = teams, n = n, stichtage = stichtage,
                schluessel = schluessel, zonen = chancen_zonen(key, prognose))
  speicher$haupt[[key]] <- haupt
  alt <- speicher$punkte[[key]]
  punkte <- alt[intersect(names(alt), schluessel)]
  punkte[[schluessel[length(schluessel)]]] <- haupt$zonen
  speicher$punkte[[key]] <- punkte
  invisible(NULL)
}

# Fuellt fehlende Punkte, bis das Zeitbudget verbraucht ist: ueber alle Ligen
# von neu nach alt, damit die Veraenderung zum letzten Stichtag zuerst da ist.
# Gibt die Ligen zurueck, die neue Punkte haben. Scheitert ein Punkt, ruht
# seine Liga bis zur naechsten Runde.
chancen_nachrechnen <- function(budget_s = 20, speicher = .chancen_speicher,
                                jetzt = Sys.time) {
  beginn <- jetzt()
  offen <- do.call(rbind, lapply(names(speicher$haupt), function(key) {
    haupt <- speicher$haupt[[key]]
    i <- which(!haupt$schluessel %in% names(speicher$punkte[[key]]))
    if (length(i) == 0L) return(NULL)
    data.frame(key = key, i = i, alter = length(haupt$schluessel) - i)
  }))
  if (is.null(offen)) {
    return(invisible(character(0)))
  }
  offen <- offen[order(offen$alter), ]

  neu <- character(0)
  gescheitert <- character(0)
  for (z in seq_len(nrow(offen))) {
    if (as.numeric(difftime(jetzt(), beginn, units = "secs")) >= budget_s) break
    key <- offen$key[z]
    if (key %in% gescheitert) next
    haupt <- speicher$haupt[[key]]
    zonen <- tryCatch(.cv_punkt_rechnen(key, haupt, haupt$stichtage[offen$i[z]]), error = function(e) {
      message(sprintf("Chancen-Verlauf: %s uebersprungen: %s", key, conditionMessage(e)))
      NULL
    })
    if (is.null(zonen)) {
      gescheitert <- c(gescheitert, key)
    } else {
      speicher$punkte[[key]][[haupt$schluessel[offen$i[z]]]] <- zonen
      neu <- c(neu, key)
    }
  }
  message(sprintf("Chancen-Verlauf: %d Punkte gerechnet, %d fehlen noch (%.1f s)",
                  length(neu), nrow(offen) - length(neu),
                  as.numeric(difftime(jetzt(), beginn, units = "secs"))))
  invisible(unique(neu))
}

# --- Daten der Seite ---------------------------------------------------------

# Bis zu drei Zonen nach heutiger Wahrscheinlichkeit; Gleichstand in
# Anzeigereihenfolge, unter 0,5 % entfallen sie.
.cv_top <- function(werte) {
  oben <- utils::head(order(-werte), 3L)
  names(werte)[oben[werte[oben] >= 0.005]]
}

# Der Vertrag mit Seite und Widget (#chancen-daten). NULL ohne Hauptlauf oder
# ohne Tabelle; fehlende Punkte sind NA.
chancen_daten <- function(key, league_entry, stand, speicher = .chancen_speicher) {
  haupt <- speicher$haupt[[key]]
  tab <- league_entry$tabelle
  if (is.null(haupt) || is.null(tab)) {
    return(NULL)
  }
  zonen <- colnames(haupt$zonen)
  punkte <- unname(speicher$punkte[[key]][haupt$schluessel])
  punkte[[length(haupt$schluessel)]] <- haupt$zonen
  fremd <- setdiff(tab$kuerzel, rownames(haupt$zonen))
  if (length(fremd) > 0L) {
    stop("Vereine ohne Prognose: ", paste(fremd, collapse = ", "), call. = FALSE)
  }

  teams <- lapply(seq_len(nrow(tab)), function(i) {
    kz <- tab$kuerzel[i]
    verlauf <- lapply(stats::setNames(zonen, zonen), function(z) {
      vapply(punkte, function(p) if (is.null(p)) NA_real_ else p[[kz, z]], numeric(1))
    })
    list(id = tab$team_id[i], kuerzel = kz, name = tab$name[i],
         top = .cv_top(haupt$zonen[kz, ]), verlauf = verlauf)
  })

  view <- unclass(league_views())[[key]]
  list(
    version = 1L,
    # Nicht nav_label: Das heisst auch bei den Frauen nur "Bundesliga".
    liga = sub("^Saisonprognose ", "", view$plot_title),
    saison = elo_verlauf_saison(.cv_anstoss(haupt$fixtures)),
    stand = sub("(\\d{2})$", ":\\1", format(stand, "%Y-%m-%dT%H:%M:%S%z", tz = "Europe/Berlin")),
    zonen = zonen, stichtage = haupt$stichtage, teams = teams
  )
}

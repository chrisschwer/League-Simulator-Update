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
#
# Regionalligen: Ihre Zonen haengen an anderen Ligen (.cv_gekoppelt()). Ein
# Punkt rechnet deshalb auch diese auf dem Stand desselben Stichtags, und sein
# Schluessel umfasst alle beteiligten Staende.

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
  c("saisonausgaenge", "liga_ausgaenge"), c("elo_verlauf", "elo_verlauf_saison"),
  c("staffel_zuordnung", "STAFFELN"), c("rl_abstiegskopplung", "rl_abstiegsprognose"),
  c("aufstiegsspiele", "p_sieg_matrix"), c("rl_aufstieg", "aufstiegsmodus"),
  c("rl_verdrahtung", "rl_kopplung"), c("relegation_2bl", "relegation_spalten"),
  c("rl_sperre", "sperrverteilung"), c("liga_simulation", "liga_sim_eingaben")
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

# `haupt`:  je Liga der letzte erfolgreiche Hauptlauf (Spieldaten, Prognose,
#           Zonen). `tage` sind ihre eigenen Spieltage und `eigen` die Schluessel
#           der Spielstaende an deren Abend; `stichtage` und `schluessel` gehoeren
#           zu den Punkten. Verschieden ist beides nur bei Regionalligen.
# `punkte`: je Liga Schluessel -> Zonenmatrix (Kuerzel x Zonen).
# `laeufe`: Prognose und ELO je Spielstand der Ligen, an denen andere haengen:
#           Schluessel des Spielstands -> list(spielplan, prognose, elo).
# `duelle`: Relegation 2. Bundesliga gegen 3. Liga je Paar von Spielstaenden.
chancen_speicher_neu <- function() {
  speicher <- new.env(parent = emptyenv())
  speicher$haupt <- list()
  speicher$punkte <- list()
  speicher$laeufe <- list()
  speicher$duelle <- list()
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

# --- Kopplung der Regionalligen ----------------------------------------------

.cv_ist_rl <- function(key) !is.null(league_registry()[[key]]$staffel)

# Die Ligen, an deren Stand die Zonen von `key` haengen: an der 3. Liga die Zahl
# der Absteiger, an 2. Bundesliga und Relegation die Sperre der Reserven. Nords
# Absteigerzahl haengt zusaetzlich am eigenen Aufstieg und damit am Gegner der
# Aufstiegsspiele. Dessen Zonen brauchen die Spiele nicht: "Aufstiegsspiele"
# heisst, sie zu erreichen.
.cv_gekoppelt <- function(key, saison) {
  if (!.cv_ist_rl(key)) {
    return(character(0))
  }
  gegner <- character(0)
  if (identical(league_registry()[[key]]$staffel, "Nord")) {
    playoff <- rl_playoff_keys(names(league_registry()), saison)
    if (key %in% playoff) gegner <- setdiff(playoff, key)
  }
  c("zweite_bundesliga", "dritte_liga", gegner)
}

# Die Ligen in der Reihenfolge, in der ihre Hauptlaeufe festzuhalten sind: jede
# nach denen, an denen sie haengt. Sonst truege ihr Schluessel deren alten Stand,
# und alle Punkte wuerden unnoetig neu gerechnet.
chancen_reihenfolge <- function(keys, saison) {
  keys[order(lengths(lapply(keys, .cv_gekoppelt, saison = saison)))]
}

# Die gekoppelte Liga, deren Hauptlauf fehlt, oder NULL.
.cv_fehlende_liga <- function(key, saison, speicher) {
  fehlend <- setdiff(.cv_gekoppelt(key, saison), names(speicher$haupt))
  if (length(fehlend)) fehlend[1]
}

# Nummer des eigenen Spieltags, auf dessen Stand eine Liga am Abend von `tag` war.
.cv_index_am <- function(haupt, tag) {
  if (is.na(tag)) 1L else 1L + sum(haupt$tage[-1] <= tag)
}

# Dasselbe fuer Punkt Nr. `i` der Liga `haupt`, fuer sie selbst oder eine
# gekoppelte Liga. Der letzte Punkt ist die aktuelle Prognose, sieht also
# deren neuesten Stand.
.cv_index_am_punkt <- function(haupt, i, liga = haupt) {
  if (i == length(haupt$stichtage)) length(liga$eigen) else .cv_index_am(liga, haupt$stichtage[i])
}

# Stichtage einer Regionalliga: jeder Tag, an dem sie selbst oder eine gekoppelte
# Liga gespielt hat. Sonst endete die Linie vor dem letzten Spiel mit Einfluss,
# und dessen Wirkung stuende unter einem zu fruehen Datum. Was vor dem ersten
# eigenen Spiel geschah, steckt im ersten Punkt danach.
.cv_stichtage_gekoppelt <- function(haupt, gekoppelt, speicher) {
  if (length(haupt$tage) == 1L) {
    return(haupt$tage)
  }
  fremd <- unlist(lapply(speicher$haupt[gekoppelt], function(h) h$tage[-1]), use.names = FALSE)
  c(NA_character_, sort(unique(c(haupt$tage[-1], fremd[fremd > haupt$tage[2]]))))
}

# Schluessel der RL-Punkte: eigener Stand plus Staende der gekoppelten Ligen am
# selben Tag.
.cv_schluessel_gekoppelt <- function(haupt, gekoppelt, speicher) {
  vapply(seq_along(haupt$stichtage), function(i) {
    staende <- vapply(gekoppelt, function(k) {
      h <- speicher$haupt[[k]]
      if (is.null(h)) "fehlt" else h$eigen[.cv_index_am_punkt(haupt, i, h)]
    }, character(1), USE.NAMES = FALSE)
    digest::digest(c(haupt$eigen[.cv_index_am_punkt(haupt, i)], staende), algo = "sha256")
  }, character(1))
}

# --- Rechnung ----------------------------------------------------------------

# Die Zonen einer Prognose (Kuerzel x Zonen, Zeilensumme 1). Der Rang unter den
# Berechtigten reist als Attribut der Prognose mit (ADR 0009); die Regional-
# ligen lesen stattdessen ihre Spalten aus rl_kopplung() (`ergebnisse`).
chancen_zonen <- function(key, prognose, ergebnisse = NULL) {
  env <- new.env(parent = emptyenv())
  lege_ab <- function(name, wert) {
    if (!is.null(wert)) assign(.ergebnis_objektname(name), wert, envir = env)
  }
  lege_ab(key, prognose)
  if (.cv_ist_rl(key)) {
    for (name in paste0(key, c("_aufstieg", "_abstieg"))) lege_ab(name, ergebnisse[[name]])
  } else {
    lege_ab(paste0(key, "_aufstieg"), attr(prognose, "eligible_rank_probabilities")[[1]])
  }
  zonen <- liga_ausgaenge(unclass(league_views())[[key]], env)
  if (is.null(zonen)) {
    stop("keine Saisonausgaenge fuer ", key, call. = FALSE)
  }
  zonen
}

# Spielplan und Prognose der Liga auf dem Stand ihres eigenen Spieltags Nr. `i`.
.cv_lauf <- function(key, i, speicher) {
  haupt <- speicher$haupt[[key]]
  stand <- haupt$eigen[i]
  gemerkt <- speicher$laeufe[[key]][[stand]]
  if (!is.null(gemerkt)) {
    return(gemerkt)
  }
  spielplan <- transform_data(chancen_stand(haupt$fixtures, haupt$tage[i]), haupt$teams)
  prognose <- haupt$prognose
  if (i < length(haupt$eigen)) {
    e <- liga_sim_eingaben(key, spielplan, haupt$teams)
    prognose <- liga_prognose_ordnen(suppressMessages(leagueSimulatorRust(
      spielplan, n = haupt$n, seed = sim_seed(sim_schluessel(spielplan, haupt$n, e$tormodell, e$masken)),
      groupOfTeam = e$zuordnung, relegationPlaces = e$plaetze,
      toreSlope = e$tormodell$tore_slope, toreIntercept = e$tormodell$tore_intercept,
      eligibilityMasks = e$masken, trackedTeams = e$verfolgt,
      trackedDirectPlaces = e$direktplaetze, trackedPlayoffPlaces = e$playoffplaetze
    )), e)
  }
  lauf <- list(spielplan = spielplan, prognose = prognose)
  # Andere Punkte brauchen ihn wieder: bei 2. Bundesliga und 3. Liga die der
  # Regionalligen, bei diesen die Tage, an denen nur die anderen spielten.
  if (.cv_ist_rl(key) || key %in% c("zweite_bundesliga", "dritte_liga")) {
    speicher$laeufe[[key]][[stand]] <- lauf
  }
  lauf
}

.cv_elo <- function(key, i, speicher, lauf = .cv_lauf(key, i, speicher)) {
  stand <- speicher$haupt[[key]]$eigen[i]
  elo <- speicher$laeufe[[key]][[stand]]$elo
  if (is.null(elo)) {
    elo <- rl_aktuelle_elo(lauf$spielplan,
                           goal_model_args(league_registry()[[key]]$api_id))
    if (is.null(elo)) stop("keine aktuelle ELO fuer ", key, call. = FALSE)
    if (!is.null(speicher$laeufe[[key]][[stand]])) speicher$laeufe[[key]][[stand]]$elo <- elo
  }
  elo
}

# Ausgang der Relegation der 2. Bundesliga gegen die 3. Liga, wie der Loop ihn
# unter `zweite_bundesliga_gesamt` ablegt.
.cv_relegation <- function(i_zweite, i_dritte, speicher) {
  i <- c(zweite_bundesliga = i_zweite, dritte_liga = i_dritte)
  paar <- paste(speicher$haupt$zweite_bundesliga$eigen[i_zweite],
                speicher$haupt$dritte_liga$eigen[i_dritte])
  if (is.null(speicher$duelle[[paar]])) {
    dritte <- .cv_lauf("dritte_liga", i_dritte, speicher)$prognose
    speicher$duelle[[paar]] <- relegation_spalten(
      list(zweite_bundesliga = .cv_lauf("zweite_bundesliga", i_zweite, speicher)$prognose,
           dritte_liga = attr(dritte, "eligible_rank_probabilities")[[1]]),
      lapply(stats::setNames(names(i), names(i)), function(k) .cv_elo(k, i[[k]], speicher))
    )$zweite_bundesliga
  }
  speicher$duelle[[paar]]
}

.cv_punkt_rechnen <- function(key, i, speicher) {
  haupt <- speicher$haupt[[key]]
  i_eigen <- .cv_index_am_punkt(haupt, i)
  lauf <- .cv_lauf(key, i_eigen, speicher)
  prognose <- lauf$prognose
  if (!.cv_ist_rl(key)) {
    return(chancen_zonen(key, prognose))
  }

  gekoppelt <- .cv_gekoppelt(key, haupt$saison)
  am_tag <- vapply(stats::setNames(gekoppelt, gekoppelt), function(k) {
    .cv_index_am_punkt(haupt, i, speicher$haupt[[k]])
  }, integer(1))
  ergebnisse <- lapply(stats::setNames(gekoppelt, gekoppelt), function(k) {
    .cv_lauf(k, am_tag[[k]], speicher)$prognose
  })
  ergebnisse[[key]] <- prognose
  if (!is.null(attr(ergebnisse$zweite_bundesliga, "tracked_class_patterns"))) {
    ergebnisse$zweite_bundesliga_gesamt <- .cv_relegation(
      am_tag[["zweite_bundesliga"]], am_tag[["dritte_liga"]], speicher
    )
  }

  gegner <- setdiff(gekoppelt, c("zweite_bundesliga", "dritte_liga"))
  elos <- lapply(stats::setNames(gegner, gegner), function(k) .cv_elo(k, am_tag[[k]], speicher))
  if (length(gegner)) {
    elos[[key]] <- .cv_elo(key, i_eigen, speicher, lauf)
  } else if (key %in% rl_playoff_keys(key, haupt$saison)) {
    # Ohne den Gegner gibt es keine Aufstiegswahrscheinlichkeit, aber die Zone
    # liest aus dieser Spalte nur, wer die Aufstiegsspiele bestreitet.
    gemischt <- rl_prognose_mischen(prognose, rl_sperrverteilung(ergebnisse, key, stop))
    erster <- erster_berechtigter(gemischt)
    ergebnisse[[paste0(key, "_aufstieg")]] <- .aufstiegsspalte(erster, erster, gemischt)
  }
  # Der Loop faellt bei Fehlern auf einfachere Zahlen zurueck; ein Punkt, der
  # so entstuende, bliebe unbemerkt falsch. Deshalb meldung = stop.
  chancen_zonen(key, prognose, rl_kopplung(
    ergebnisse, c(key, gegner), elos,
    attr(ergebnisse$dritte_liga, "relegation_group_counts"), haupt$saison, meldung = stop
  ))
}

# Haelt den erfolgreichen Hauptlauf einer Liga fest: Grundlage aller Punkte und
# selbst der letzte. Was zu keinem heutigen Schluessel mehr gehoert, faellt weg.
# Regionalligen brauchen `saison` und die `ergebnisse` des Loops nach
# rl_kopplung(); Reihenfolge: chancen_reihenfolge().
chancen_hauptlauf_merken <- function(key, fixtures, teams, prognose, n,
                                     speicher = .chancen_speicher, saison = NULL,
                                     ergebnisse = NULL) {
  # Zuerst weg mit dem alten Stand: Scheitert das Festhalten, soll die Seite
  # nicht eine andere Prognose zeigen als die Ligaseite.
  alt <- speicher$haupt[[key]]
  speicher$haupt[[key]] <- NULL
  haupt <- list(fixtures = fixtures, teams = teams, n = n, saison = saison, prognose = prognose,
                zonen = chancen_zonen(key, prognose, ergebnisse))
  if (identical(alt[c("fixtures", "teams", "n")], haupt[c("fixtures", "teams", "n")])) {
    # Regionalliga, in deren Umfeld sich etwas getan hat, nicht bei ihr selbst.
    haupt[c("tage", "eigen")] <- alt[c("tage", "eigen")]
  } else {
    haupt$tage <- c(NA_character_, chancen_stichtage(fixtures))
    haupt$eigen <- vapply(haupt$tage, function(tag) {
      .cv_punkt_schluessel(fixtures, tag, teams, n)
    }, character(1), USE.NAMES = FALSE)
  }
  haupt$stichtage <- haupt$tage
  haupt$schluessel <- haupt$eigen
  if (.cv_ist_rl(key)) {
    gekoppelt <- .cv_gekoppelt(key, saison)
    haupt$stichtage <- .cv_stichtage_gekoppelt(haupt, gekoppelt, speicher)
    haupt$schluessel <- .cv_schluessel_gekoppelt(haupt, gekoppelt, speicher)
  }
  speicher$haupt[[key]] <- haupt

  behalten <- function(liste, namen) liste[intersect(names(liste), namen)]
  punkte <- behalten(speicher$punkte[[key]], haupt$schluessel)
  punkte[[haupt$schluessel[length(haupt$schluessel)]]] <- haupt$zonen
  speicher$punkte[[key]] <- punkte
  speicher$laeufe[[key]] <- behalten(speicher$laeufe[[key]], haupt$eigen)
  paare <- outer(speicher$haupt$zweite_bundesliga$eigen, speicher$haupt$dritte_liga$eigen, paste)
  if (length(paare)) speicher$duelle <- behalten(speicher$duelle, paare)
  invisible(NULL)
}

# Fuellt fehlende Punkte, bis das Zeitbudget verbraucht ist: ueber alle Ligen
# von neu nach alt, damit die Veraenderung zum letzten Stichtag zuerst da ist.
# Gibt die Ligen zurueck, die neue Punkte haben. Scheitert ein Punkt, ruht
# seine Liga bis zur naechsten Runde; fehlt einer Regionalliga der Hauptlauf
# einer gekoppelten Liga, ebenso.
chancen_nachrechnen <- function(budget_s = 20, speicher = .chancen_speicher,
                                jetzt = Sys.time) {
  beginn <- jetzt()
  offen <- do.call(rbind, lapply(names(speicher$haupt), function(key) {
    haupt <- speicher$haupt[[key]]
    i <- which(!haupt$schluessel %in% names(speicher$punkte[[key]]))
    if (length(i) == 0L) return(NULL)
    fehlt <- .cv_fehlende_liga(key, haupt$saison, speicher)
    if (!is.null(fehlt)) {
      message(sprintf("Chancen-Verlauf: %s ruht: kein Hauptlauf von %s", key, fehlt))
      return(NULL)
    }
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
    zonen <- tryCatch(.cv_punkt_rechnen(key, offen$i[z], speicher), error = function(e) {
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

# Der Stichtag, gegen den "zuletzt" rechnet: der letzte vor dem zuletzt
# abgeschlossenen Spieltag der Liga (wie im Rueckblick). Der vorige Punkt taugt
# dafuer nicht: Er liegt oft mitten im Spieltag, und bei den Regionalligen
# haben seither womoeglich nur andere Ligen gespielt. NA = vor dem ersten Spiel.
.cv_vergleich <- function(haupt) {
  spieltag <- letzter_fertiger_spieltag(extract_fixture_details(haupt$fixtures))
  if (is.null(spieltag) || length(haupt$tage) == 1L) {
    return(NA_character_)
  }
  # Ein weit vorgezogenes Spiel kann einen Beginn in der Zukunft ergeben; dann
  # zaehlt der letzte Tag, an dem die Liga gespielt hat.
  beginn <- format(as.POSIXct(spieltag$beginn, origin = "1970-01-01", tz = "UTC"),
                   "%Y-%m-%d", tz = "Europe/Berlin")
  beginn <- min(beginn, haupt$tage[length(haupt$tage)])
  haupt$stichtage[1L + sum(haupt$stichtage[-1] < beginn)]
}

# Der Vertrag mit Seite und Widget (#chancen-daten). NULL ohne Hauptlauf oder
# ohne Tabelle; fehlende Punkte sind NA. `vergleich` ist einer der `stichtage`.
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
    zonen = zonen, stichtage = haupt$stichtage,
    vergleich = .cv_vergleich(haupt), teams = teams
  )
}

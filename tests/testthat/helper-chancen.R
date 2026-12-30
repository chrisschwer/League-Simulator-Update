# Helfer fuer den Chancen-Verlauf: Spieldaten in der Form der API (flache
# Spalten, wie jsonlite sie liefert), Tabelle dazu und eine Simulator-Attrappe.
#
# Spielplan: 18 Vereine, einfache Runde (17 Spieltage, je 9 Spiele), woechentlich
# ab Samstag, 22.08.2026. Acht Spiele am Samstag, das neunte um 22:30 UTC --
# in Berlin schon Sonntag (Sommerzeit). Jeder Spieltag hat also ZWEI Stichtage.

chancen_teams <- function(liga = 78, n = 18L, basis = 91000) {
  data.frame(TeamID = basis + seq_len(n), ShortText = sprintf("V%02d", seq_len(n)),
             Promotion = 0, InitialELO = 1700 - 25 * seq_len(n), League = liga,
             stringsAsFactors = FALSE)
}

# `gespielt`: Zahl der beendeten Spieltage. Ergebnisse haengen nur von der
# Fixture-ID ab, ein laengerer Spielplan ist also eine Fortsetzung des kuerzeren.
chancen_spiele <- function(gespielt = 3L, teams = chancen_teams(), spieltage = 17L) {
  n <- nrow(teams)
  rot <- teams$TeamID
  zeilen <- list()
  for (r in seq_len(spieltage)) {
    paare <- cbind(rot[seq_len(n / 2)], rev(rot)[seq_len(n / 2)])
    if (r %% 2 == 0) paare <- paare[, 2:1]
    samstag <- as.POSIXct("2026-08-22 13:30:00", tz = "UTC") + (r - 1) * 7 * 86400
    zeilen[[r]] <- data.frame(runde = r, heim = paare[, 1], gast = paare[, 2],
                              zeit = samstag + c(rep(0, n / 2 - 1), 9 * 3600))
    rot <- c(rot[1], rot[n], rot[2:(n - 1)])
  }
  df <- do.call(rbind, zeilen)
  id <- seq_len(nrow(df))
  fertig <- df$runde <= gespielt

  fixtures <- data.frame(row.names = id)
  fixtures$fixture <- data.frame(id = id, date = format(df$zeit, "%Y-%m-%dT%H:%M:%S+00:00"),
                                 stringsAsFactors = FALSE)
  fixtures$fixture$status <- data.frame(short = ifelse(fertig, "FT", "NS"), stringsAsFactors = FALSE)
  fixtures$league <- data.frame(round = paste("Regular Season -", df$runde), stringsAsFactors = FALSE)
  verein <- function(x) data.frame(id = x, name = paste("Verein", teams$ShortText[match(x, teams$TeamID)]),
                                   stringsAsFactors = FALSE)
  fixtures$teams <- data.frame(row.names = id)
  fixtures$teams$home <- verein(df$heim)
  fixtures$teams$away <- verein(df$gast)
  fixtures$goals <- data.frame(home = ifelse(fertig, (id * 7L) %% 4L, NA),
                               away = ifelse(fertig, (id * 5L) %% 3L, NA))
  fixtures
}

# Setzt Status und Tore eines Spiels.
chancen_ergebnis <- function(fixtures, id, heim, gast, status = "FT") {
  i <- which(fixtures$fixture$id == id)
  fixtures$fixture$status$short[i] <- status
  fixtures$goals$home[i] <- heim
  fixtures$goals$away[i] <- gast
  fixtures
}

# league_entry ohne Rust: Der Chancen-Verlauf braucht nur die Tabelle.
chancen_entry <- function(fixtures, teams = chancen_teams(), namen = NULL) {
  ld <- source_module("league_details")
  details <- ld$extract_fixture_details(fixtures)
  tabelle <- ld$build_league_table(details, teams)
  tabelle$kuerzel <- teams$ShortText[match(tabelle$team_id, teams$TeamID)]
  tabelle$name <- paste("Verein", tabelle$kuerzel)
  if (!is.null(namen)) {
    treffer <- match(names(namen), tabelle$kuerzel)
    tabelle$name[treffer] <- unname(namen)
  }
  tabelle$elo <- teams$InitialELO[match(tabelle$team_id, teams$TeamID)]
  tabelle$delta_elo <- 0
  list(details = details, teams = teams, tabelle = tabelle)
}

# Simulator-Attrappe: Die Prognose haengt am Seed und damit an ALLEN Eingaben.
# `aufrufe()` nennt je Lauf Seed, Iterationen, Tormodell, Masken und die Zahl
# der bekannten Ergebnisse.
chancen_simulator <- function() {
  protokoll <- list()
  sim <- function(season, n = 10000, toreSlope = NULL, toreIntercept = NULL,
                  eligibilityMasks = NULL, seed = NULL, ...) {
    protokoll[[length(protokoll) + 1L]] <<- list(
      seed = seed, n = n, slope = toreSlope, intercept = toreIntercept,
      masken = eligibilityMasks, ergebnisse = sum(!is.na(season$ToreHeim))
    )
    teams <- names(season)[5:ncol(season)]
    k <- length(teams)
    matrix_aus <- function(s) {
      m <- withr::with_seed(s, matrix(stats::rexp(k * k), k))
      matrix(m / rowSums(m), k, dimnames = list(teams, as.character(seq_len(k))))
    }
    m <- matrix_aus(seed)
    if (!is.null(eligibilityMasks)) {
      # Rang unter den Berechtigten: nie schlechter als der Tabellenplatz.
      attr(m, "eligible_rank_probabilities") <- lapply(eligibilityMasks, function(maske) {
        rang <- unclass(m)
        attr(rang, "eligible_rank_probabilities") <- NULL
        rang[!maske, ] <- 0
        rang
      })
    }
    m
  }
  list(sim = sim, aufrufe = function() protokoll)
}

# Modulumgebung mit Attrappe. `lauf(fixtures)` spielt einen Hauptlauf ein,
# wie der Loop es tut; `daten()` liefert die Daten der Seite.
chancen_umgebung <- function(key = "bundesliga", teams = chancen_teams(), n = 100) {
  cv <- source_module("chancen_verlauf")
  attrappe <- chancen_simulator()
  cv$leagueSimulatorRust <- attrappe$sim
  speicher <- cv$chancen_speicher_neu()
  aktuell <- NULL
  liga <- source_module("league_registry")$league_registry()[[key]]$api_id

  lauf <- function(fixtures) {
    aktuell <<- fixtures
    prognose <- chancen_hauptprognose(cv, fixtures, teams, liga, n)
    cv$chancen_hauptlauf_merken(key, fixtures, teams, prognose, n, speicher = speicher)
    invisible(prognose)
  }
  # Zeitpunkte mit laufender Uhr: Jeder Blick auf die Uhr kostet `takt` Sekunden.
  rechnen <- function(budget_s = Inf, takt = 0) {
    t <- as.POSIXct("2026-12-30 12:00:00", tz = "Europe/Berlin") - takt
    suppressMessages(cv$chancen_nachrechnen(budget_s, speicher = speicher, jetzt = function() {
      t <<- t + takt
      t
    }))
  }
  daten <- function(...) {
    cv$chancen_daten(key, chancen_entry(aktuell, teams, ...),
                     as.POSIXct("2026-12-30 11:00:00", tz = "Europe/Berlin"), speicher = speicher)
  }
  list(cv = cv, speicher = speicher, lauf = lauf, rechnen = rechnen, daten = daten,
       aufrufe = function() attrappe$aufrufe())
}

# Der Hauptlauf, wie ihn der Loop rechnet (ohne Staffel- und Relegationsteile).
chancen_hauptprognose <- function(cv, fixtures, teams, liga, n) {
  registry <- source_module("league_registry")
  spielplan <- transform_data(fixtures, teams)
  tormodell <- registry$goal_model_args(liga)
  masken <- NULL
  if (registry$has_promotion_restriction(liga)) {
    masken <- list(berechtigung_aus_teamlist(spielplan, teams, liga))
  }
  cv$leagueSimulatorRust(
    spielplan, n = n, seed = cv$sim_seed(cv$sim_schluessel(spielplan, n, tormodell, masken)),
    toreSlope = tormodell$tore_slope, toreIntercept = tormodell$tore_intercept,
    eligibilityMasks = masken
  )
}

# Ein Verein aus den Daten, nach Kuerzel.
chancen_verein <- function(daten, kuerzel) {
  Filter(function(t) identical(t$kuerzel, kuerzel), daten$teams)[[1]]
}

# Der eingebettete Block einer Seite, ohne JavaScript gelesen wie im Widget.
chancen_json_lesen <- function(html) {
  muster <- '(?s)<script type="application/json" id="chancen-daten">(.*?)</script>'
  treffer <- regmatches(html, regexec(muster, html, perl = TRUE))[[1]]
  if (length(treffer) != 2L) stop("kein #chancen-daten gefunden", call. = FALSE)
  jsonlite::fromJSON(treffer[2], simplifyVector = FALSE)
}

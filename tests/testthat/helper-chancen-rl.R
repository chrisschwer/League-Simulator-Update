# Helfer fuer den Chancen-Verlauf der Regionalligen: 2. Bundesliga, 3. Liga und
# alle fuenf Staffeln mit Reserven, deren Erstmannschaft in der 2. Bundesliga
# spielt. Gerechnet wird mit dem echten Rust-Server (skip_if_no_rust()).

.CHANCEN_RL_LIGEN <- c(zweite_bundesliga = 79, dritte_liga = 80, rl_nord = 84, rl_nordost = 85,
                       rl_west = 87, rl_suedwest = 86, rl_bayern = 83)

# 18 Vereine je Liga, 20 in der 3. Liga, mit eigenem Praefix je Liga. In jeder
# Staffel ist Team 2 die Reserve eines Zweitligisten.
chancen_rl_teams <- function() {
  regionen <- c("Nord", "Nordost", "West", "SuedWest", "Bayern")
  praefix <- c("Z", "D", "N", "O", "W", "S", "B")
  do.call(rbind, lapply(seq_along(.CHANCEN_RL_LIGEN), function(i) {
    n <- if (names(.CHANCEN_RL_LIGEN)[i] == "dritte_liga") 20L else 18L
    t <- chancen_teams(.CHANCEN_RL_LIGEN[[i]], n, basis = 90000 + 1000 * i)
    t$ShortText <- sub("V", praefix[i], t$ShortText)
    t$Region <- rep_len(regionen, n)
    t$Erstvertretung_TeamID <- ""
    # Die Erstmannschaften stehen hinten in der Liga, damit ihr Abstieg Masse hat.
    if (i > 2L) t$Erstvertretung_TeamID[2] <- as.character(91000 + 10 + i)
    t
  }))
}

chancen_rl_ligateams <- function(teams, key) teams[teams$League == .CHANCEN_RL_LIGEN[[key]], ]

# Verlauf mit allen sieben Ligen. `lauf(stand)` spielt einen Zyklus ein wie der
# Loop: erst alle Hauptlaeufe, dann die Kopplung, dann die Staffeln.
# `stand`: Liste Schluessel -> Spieldaten.
chancen_rl_umgebung <- function(n = 300) {
  cv <- skip_if_no_rust(source_module(
    "league_registry", "league_views", "league_details", "transform_data", "rust_integration",
    "staffel_zuordnung", "rl_abstiegskopplung", "aufstiegsspiele", "rl_aufstieg", "rl_verdrahtung",
    "relegation_2bl", "rl_sperre", "liga_simulation", "chancen_verlauf"
  ))
  teams <- chancen_rl_teams()
  speicher <- cv$chancen_speicher_neu()
  laeufe <- character(0)
  echt <- cv$leagueSimulatorRust
  cv$leagueSimulatorRust <- function(season, ...) {
    laeufe[length(laeufe) + 1L] <<- substr(names(season)[5], 1, 1)
    suppressMessages(echt(season, ...))
  }
  ergebnisse <- NULL

  lauf <- function(stand) {
    erg <- list()
    plaene <- lapply(stand, function(f) cv$transform_data(f, teams))
    for (key in names(stand)) {
      e <- cv$liga_sim_eingaben(key, plaene[[key]], teams)
      erg[[key]] <- cv$liga_prognose_ordnen(echt_lauf(plaene[[key]], e), e)
      if (key %in% c("zweite_bundesliga", "dritte_liga")) {
        cv$chancen_hauptlauf_merken(key, stand[[key]], teams, erg[[key]], n, speicher = speicher)
      }
    }
    elos <- lapply(plaene, cv$rl_aktuelle_elo)
    rl <- grep("^rl_", names(stand), value = TRUE)
    if (all(c("zweite_bundesliga", "dritte_liga") %in% names(stand))) {
      erg$zweite_bundesliga_gesamt <- cv$relegation_spalten(
        list(zweite_bundesliga = erg$zweite_bundesliga,
             dritte_liga = attr(erg$dritte_liga, "eligible_rank_probabilities")[[1]]), elos
      )$zweite_bundesliga
      erg <- cv$rl_kopplung(erg, rl, elos, attr(erg$dritte_liga, "relegation_group_counts"), 2026)
    }
    for (key in cv$chancen_reihenfolge(rl, 2026)) {
      cv$chancen_hauptlauf_merken(key, stand[[key]], teams, erg[[key]], n, speicher = speicher,
                                  saison = 2026, ergebnisse = erg)
    }
    ergebnisse <<- erg
    laeufe <<- character(0)
    invisible(erg)
  }
  echt_lauf <- function(plan, e) {
    suppressMessages(echt(
      plan, n = n, seed = cv$sim_seed(cv$sim_schluessel(plan, n, e$tormodell, e$masken)),
      groupOfTeam = e$zuordnung, relegationPlaces = e$plaetze, eligibilityMasks = e$masken,
      trackedTeams = e$verfolgt, trackedDirectPlaces = e$direktplaetze,
      trackedPlayoffPlaces = e$playoffplaetze
    ))
  }
  list(cv = cv, teams = teams, speicher = speicher, lauf = lauf,
       rechnen = function(...) suppressMessages(cv$chancen_nachrechnen(Inf, speicher = speicher, ...)),
       # Zahl der Simulationen je Liga (Praefix der Kuerzel) seit dem letzten lauf().
       laeufe = function() table(laeufe),
       ergebnisse = function() ergebnisse,
       # Zonenmatrizen einer Liga je Stichtag ("Start" vor dem ersten Spiel).
       punkte = function(key) {
         h <- speicher$haupt[[key]]
         stats::setNames(unname(speicher$punkte[[key]][h$schluessel]),
                         ifelse(is.na(h$stichtage), "Start", h$stichtage))
       })
}

# Alle sieben Ligen auf demselben Spieltag.
chancen_rl_stand <- function(gespielt = 2L, teams = chancen_rl_teams()) {
  lapply(stats::setNames(names(.CHANCEN_RL_LIGEN), names(.CHANCEN_RL_LIGEN)), function(key) {
    chancen_spiele(gespielt, chancen_rl_ligateams(teams, key))
  })
}

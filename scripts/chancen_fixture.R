#!/usr/bin/env Rscript

# Synthetische Daten fuer die Sichtpruefung der Chancen-Seiten. Vier Staende,
# reproduzierbar (fester Seed):
#   bundesliga         18 Vereine, 20 Spieltage ueber die Winterpause, vollstaendig
#   zweite_bundesliga  18 Vereine, 10 Spieltage, aeltere Punkte fehlen noch
#   dritte_liga        20 Vereine vor dem ersten Spiel
#   rl_nord            18 Vereine, 12 Spieltage, gekoppelt an eigene Staende von
#                      2. Bundesliga, 3. Liga und Bayern
# Die Prognosen kommen aus dem echten /simulate: Der Rust-Server muss laufen
# (RUST_API_URL, Default http://localhost:8080).
#
# Usage: Rscript scripts/chancen_fixture.R <chancen.rds>
# Danach: Rscript scripts/preview_site.R <Ergebnis.Rds> <out> <league_data.rds> <chancen.rds>

args <- commandArgs(trailingOnly = TRUE)
if (length(args) < 1) {
  stop("Aufruf: Rscript scripts/chancen_fixture.R <chancen.rds>")
}
ziel <- args[[1]]

# Pfad wie in preview_site.R: R kodiert Leerzeichen im --file=-Argument als "~+~".
file_arg <- sub("^--file=", "",
                grep("^--file=", commandArgs(trailingOnly = FALSE), value = TRUE))
file_arg <- gsub("~+~", " ", file_arg, fixed = TRUE)
script_dir <- dirname(file_arg)
rcode_dir <- if (length(script_dir) == 1 && nzchar(script_dir)) {
  file.path(dirname(script_dir), "RCode")
} else {
  file.path("RCode")
}
source(file.path(rcode_dir, "chancen_verlauf.R"))
if (!connect_rust_simulator()) {
  stop(sprintf("chancen_fixture: Rust-Server unter %s nicht erreichbar -- erst starten",
               Sys.getenv("RUST_API_URL", "http://localhost:8080")))
}

set.seed(367)

# Doppelrunde nach der Kreismethode, samstags und sonntags, nach Spieltag 17
# fuenf Wochen Pause.
spieldaten <- function(teams, gespielt, start) {
  n <- nrow(teams)
  rot <- teams$TeamID
  hin <- vector("list", n - 1)
  for (r in seq_len(n - 1)) {
    paare <- cbind(rot[seq_len(n / 2)], rev(rot)[seq_len(n / 2)])
    hin[[r]] <- if (r %% 2 == 0) paare[, 2:1] else paare
    rot <- c(rot[1], rot[n], rot[2:(n - 1)])
  }
  runden <- c(hin, lapply(hin, function(p) p[, 2:1]))
  df <- do.call(rbind, lapply(seq_along(runden), function(r) {
    data.frame(runde = r, heim = runden[[r]][, 1], gast = runden[[r]][, 2],
               tag = as.Date(start) + (r - 1) * 7 + (if (r > 17) 35 else 0) +
                 rep_len(c(0, 0, 0, 1), n / 2))
  }))
  staerke <- function(id) teams$InitialELO[match(id, teams$TeamID)]
  vorteil <- (staerke(df$heim) + 40 - staerke(df$gast)) * 0.0018
  fertig <- df$runde <= gespielt
  tore <- function(erwartung) {
    ifelse(fertig, stats::rpois(nrow(df), pmax(0.1, erwartung)), NA)
  }

  fixtures <- data.frame(row.names = seq_len(nrow(df)))
  fixtures$fixture <- data.frame(id = seq_len(nrow(df)),
                                 date = paste0(format(df$tag), "T13:30:00+00:00"))
  fixtures$fixture$status <- data.frame(short = ifelse(fertig, "FT", "NS"))
  fixtures$league <- data.frame(round = paste("Regular Season -", df$runde))
  fixtures$teams <- data.frame(row.names = seq_len(nrow(df)))
  verein <- function(id) data.frame(id = id, name = teams$Name[match(id, teams$TeamID)])
  fixtures$teams$home <- verein(df$heim)
  fixtures$teams$away <- verein(df$gast)
  fixtures$goals <- data.frame(home = tore(1.45 + vorteil / 2), away = tore(1.45 - vorteil / 2))
  fixtures
}

vereine <- function(key, praefix, basis) {
  n <- unclass(league_views())[[key]]$teams
  data.frame(TeamID = basis + seq_len(n), ShortText = sprintf("%s%02d", praefix, seq_len(n)),
             Name = sprintf("Verein %s%02d", praefix, seq_len(n)),
             Promotion = 0, InitialELO = round(stats::rnorm(n, 1500, 100), 1),
             League = league_registry()[[key]]$api_id,
             Region = rep_len(STAFFELN, n), Erstvertretung_TeamID = "")
}

hauptlauf <- function(key, spielplan, teams) {
  e <- liga_sim_eingaben(key, spielplan, teams)
  liga_prognose_ordnen(leagueSimulatorRust(
    spielplan, n = 10000, seed = sim_seed(sim_schluessel(spielplan, 10000, e$tormodell, e$masken)),
    groupOfTeam = e$zuordnung, relegationPlaces = e$plaetze, eligibilityMasks = e$masken,
    trackedTeams = e$verfolgt, trackedDirectPlaces = e$direktplaetze,
    trackedPlayoffPlaces = e$playoffplaetze
  ), e)
}

seitendaten <- function(key, fixtures, teams, budget_s, speicher) {
  # Jeder Blick auf die Uhr zaehlt eine Sekunde: Das Budget ist hier eine
  # Zahl von Punkten, die Luecken sind damit reproduzierbar.
  uhr <- as.POSIXct("2027-01-01", tz = "UTC")
  chancen_nachrechnen(budget_s, speicher = speicher, jetzt = function() {
    uhr <<- uhr + 1
    uhr
  })
  details <- extract_fixture_details(fixtures)
  tabelle <- build_league_table(details, teams)
  tabelle$kuerzel <- teams$ShortText[match(tabelle$team_id, teams$TeamID)]
  tabelle$name <- teams$Name[match(tabelle$team_id, teams$TeamID)]
  chancen_daten(key, list(tabelle = tabelle), Sys.time(), speicher = speicher)
}

liga <- function(key, praefix, basis, gespielt, start, budget_s) {
  teams <- vereine(key, praefix, basis)
  fixtures <- spieldaten(teams, gespielt, start)
  speicher <- chancen_speicher_neu()
  chancen_hauptlauf_merken(key, fixtures, teams, hauptlauf(key, transform_data(fixtures, teams), teams),
                           10000, speicher = speicher)
  seitendaten(key, fixtures, teams, budget_s, speicher)
}

# Nord mit allem, woran die Staffel haengt, ein Zyklus wie im Update-Loop. Die
# Reserve N02 gehoert zu einem Zweitligisten. Der Kreisplan oben kann nur
# gerade Vereinszahlen, Bayern spielt hier deshalb mit 18.
regionalliga_nord <- function() {
  keys <- c("zweite_bundesliga", "dritte_liga", "rl_bayern", "rl_nord")
  je_liga <- Map(vereine, keys, c("Z", "D", "B", "N"), c(94000, 95000, 96000, 97000))
  je_liga$rl_bayern <- je_liga$rl_bayern[1:18, ]
  je_liga$rl_nord$Erstvertretung_TeamID[2] <- as.character(je_liga$zweite_bundesliga$TeamID[
    which.min(je_liga$zweite_bundesliga$InitialELO)
  ])
  teams <- do.call(rbind, unname(je_liga))
  fixtures <- Map(spieldaten, je_liga, 12, c("2026-08-08", "2026-08-07", "2026-07-25", "2026-08-01"))
  plaene <- lapply(fixtures, transform_data, teams)
  ergebnisse <- Map(hauptlauf, keys, plaene, list(teams))
  elos <- lapply(plaene, rl_aktuelle_elo)
  ergebnisse$zweite_bundesliga_gesamt <- relegation_spalten(
    list(zweite_bundesliga = ergebnisse$zweite_bundesliga,
         dritte_liga = attr(ergebnisse$dritte_liga, "eligible_rank_probabilities")[[1]]), elos
  )$zweite_bundesliga
  ergebnisse <- rl_kopplung(ergebnisse, c("rl_bayern", "rl_nord"), elos,
                            attr(ergebnisse$dritte_liga, "relegation_group_counts"), 2026)
  speicher <- chancen_speicher_neu()
  for (key in chancen_reihenfolge(keys, 2026)) {
    chancen_hauptlauf_merken(key, fixtures[[key]], teams, ergebnisse[[key]], 10000,
                             speicher = speicher, saison = 2026, ergebnisse = ergebnisse)
  }
  seitendaten("rl_nord", fixtures$rl_nord, je_liga$rl_nord, Inf, speicher)
}

chancen <- list(
  bundesliga = liga("bundesliga", "BL", 91000, 20, "2026-08-22", Inf),
  zweite_bundesliga = liga("zweite_bundesliga", "ZB", 92000, 10, "2026-08-01", 12),
  dritte_liga = liga("dritte_liga", "DL", 93000, 0, "2026-07-25", Inf),
  rl_nord = regionalliga_nord()
)
saveRDS(chancen, ziel)
cat(ziel, "\n", sep = "")

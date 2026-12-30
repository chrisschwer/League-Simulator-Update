#!/usr/bin/env Rscript

# Synthetische Daten fuer die Sichtpruefung der Chancen-Seiten. Drei Staende,
# reproduzierbar (fester Seed):
#   bundesliga         18 Vereine, 20 Spieltage ueber die Winterpause, vollstaendig
#   zweite_bundesliga  18 Vereine, 10 Spieltage, aeltere Punkte fehlen noch
#   dritte_liga        20 Vereine vor dem ersten Spiel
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

liga <- function(key, praefix, basis, gespielt, start, budget_s) {
  view <- unclass(league_views())[[key]]
  api_id <- league_registry()[[key]]$api_id
  n <- view$teams
  teams <- data.frame(TeamID = basis + seq_len(n), ShortText = sprintf("%s%02d", praefix, seq_len(n)),
                      Name = sprintf("Verein %s%02d", praefix, seq_len(n)),
                      Promotion = 0, InitialELO = round(stats::rnorm(n, 1500, 100), 1), League = api_id)
  fixtures <- spieldaten(teams, gespielt, start)
  spielplan <- transform_data(fixtures, teams)
  masken <- NULL
  if (has_promotion_restriction(api_id)) {
    masken <- list(berechtigung_aus_teamlist(spielplan, teams, api_id))
  }
  prognose <- leagueSimulatorRust(spielplan, n = 10000, eligibilityMasks = masken,
                                  seed = sim_seed(sim_schluessel(spielplan, 10000, list(), masken)))
  speicher <- chancen_speicher_neu()
  chancen_hauptlauf_merken(key, fixtures, teams, prognose, 10000, speicher = speicher)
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

chancen <- list(
  bundesliga = liga("bundesliga", "BL", 91000, 20, "2026-08-22", Inf),
  zweite_bundesliga = liga("zweite_bundesliga", "ZB", 92000, 10, "2026-08-01", 12),
  dritte_liga = liga("dritte_liga", "DL", 93000, 0, "2026-07-25", Inf)
)
saveRDS(chancen, ziel)
cat(ziel, "\n", sep = "")

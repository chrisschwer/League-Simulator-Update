# Verdrahtung des Chancen-Verlaufs im Loop: Nachgerechnet wird nach dem Rendern
# und auch in Leerlaufrunden, und ein Fehler darin haelt den Loop nicht an.

library(mockery)

source("../../RCode/update_all_leagues_loop.R", local = TRUE)

# Faehrt `loops` Runden mit Attrappen und protokolliert die Reihenfolge der
# Ereignisse. Runde 1 holt alles, danach ist Leerlauf (nichts live).
luc_lauf <- function(loops = 3, nachrechnen = function(...) character(0), daten = function(...) NULL,
                     hauptlauf = function(...) invisible(NULL), sim_fehler_ab = Inf, ...) {
  ereignisse <- list()
  notiere <- function(art, ...) ereignisse[[length(ereignisse) + 1L]] <<- list(art = art, ...)
  uhr <- runden_uhr(takt = 120)
  stub(update_all_leagues_loop, "connect_rust_simulator", function() TRUE)
  stub(update_all_leagues_loop, "retrieveResults", function(league, season) {
    fake_fixtures(c("FT", "NS"), ids = c(100L, 101L), goals_home = c(2L, NA), goals_away = c(0L, NA))
  })
  stub(update_all_leagues_loop, "retrieveLiveFixtures", uhr$tick(function(...) integer(0)))
  stub(update_all_leagues_loop, "transform_data", function(...) fake_transformed())
  stub(update_all_leagues_loop, "leagueSimulatorRust", function(..., eligibilityMasks = NULL) {
    m <- matrix(1 / 18, nrow = 18, ncol = 18)
    if (!is.null(eligibilityMasks)) attr(m, "eligible_rank_probabilities") <- list(m)
    m
  })
  stub(update_all_leagues_loop, "build_league_page_data", function(...) list(marke = "Tabelle"))
  stub(update_all_leagues_loop, "generate_static_site", function(...) {
    notiere("seite", args = list(...))
    invisible(character(0))
  })
  stub(update_all_leagues_loop, "chancen_hauptlauf_merken", function(key, ...) {
    notiere("hauptlauf", key = key)
    hauptlauf(key, ...)
  })
  stub(update_all_leagues_loop, "chancen_nachrechnen", function(...) {
    notiere("nachrechnen", args = list(...))
    nachrechnen(...)
  })
  # Tiefe 2: chancen_daten() darf auch in einer Hilfsfunktion des Loops stehen.
  stub(update_all_leagues_loop, "chancen_daten", daten, depth = 2)
  stub(update_all_leagues_loop, "chancen_seiten_schreiben", function(chancen, ...) {
    notiere("chancen_seiten", keys = names(chancen), daten = chancen, args = list(...))
    invisible(character(0))
  })
  meldungen <- capture_messages(with_repo_root(update_all_leagues_loop(
    duration = 0, loops = loops, initial_wait = 0, n = 10, saison = "2024",
    TeamList_file = "tests/testthat/fixtures/rust-required/TeamList_minimal.csv",
    static_site_dir = tempdir(), full_fetch_mindestens_alle = 1e6, jetzt = uhr$jetzt, ...
  )))
  list(art = vapply(ereignisse, function(e) e$art, ""), ereignisse = ereignisse, meldungen = meldungen)
}
luc_von <- function(l, art) Filter(function(e) e$art == art, l$ereignisse)

luc_ligen <- c("bundesliga", "zweite_bundesliga", "dritte_liga", "frauen_bundesliga", "zweite_frauen_bundesliga")

test_that("ohne Abstiegsspalte halten nur die uebrigen fuenf Ligen ihren Hauptlauf fest", {
  l <- luc_lauf(loops = 1)
  expect_setequal(vapply(luc_von(l, "hauptlauf"), function(e) e$key, ""), luc_ligen)
})

test_that("nachgerechnet wird nach dem Rendern und auch in Leerlaufrunden", {
  l <- luc_lauf(loops = 3)
  expect_identical(l$art[l$art != "hauptlauf"], c("seite", "nachrechnen", "nachrechnen", "nachrechnen"))
  expect_true(any(grepl("idle", l$meldungen)))
})

test_that("das Budget betraegt 20 Sekunden je Runde und laesst sich setzen", {
  budget <- function(l) luc_von(l, "nachrechnen")[[1]]$args$budget_s
  expect_equal(budget(luc_lauf(loops = 1)), 20)
  expect_equal(budget(luc_lauf(loops = 1, chancen_budget_s = 300)), 300)
})

test_that("der Generator bekommt die Daten aller Ligen, die welche haben", {
  l <- luc_lauf(loops = 1, daten = function(key, ...) if (key != "dritte_liga") list(liga = key))
  chancen <- luc_von(l, "seite")[[1]]$args$chancen
  expect_setequal(names(chancen), setdiff(luc_ligen, "dritte_liga"))
  expect_identical(chancen$bundesliga, list(liga = "bundesliga"))
})

test_that("neu geschrieben werden nur geaenderte Seiten, mit Tabelle und Stand der letzten Seitenerzeugung", {
  runde <- 0L
  l <- luc_lauf(
    loops = 3,
    nachrechnen = function(...) {
      runde <<- runde + 1L
      if (runde == 2L) "bundesliga" else character(0)
    },
    daten = function(key, league_entry, stand, ...) list(liga = key, entry = league_entry, stand = stand)
  )
  seiten <- luc_von(l, "chancen_seiten")
  expect_length(seiten, 1L)
  expect_identical(seiten[[1]]$keys, "bundesliga")
  expect_identical(seiten[[1]]$daten$bundesliga$entry, list(marke = "Tabelle"))
  # Die Leerlaufrunde hat keine neuen Ergebnisse gesehen: kein neuer Stand.
  stand <- luc_von(l, "seite")[[1]]$args$now
  expect_s3_class(stand, "POSIXct")
  expect_identical(seiten[[1]]$args$now, stand)
  expect_identical(seiten[[1]]$daten$bundesliga$stand, stand)
})

test_that("ein Fehler im Chancen-Verlauf kostet weder Prognose noch Seite noch die naechste Runde", {
  l <- luc_lauf(
    loops = 2,
    hauptlauf = function(key, ...) if (key == "bundesliga") stop("Festhalten kaputt"),
    daten = function(key, ...) if (key == "dritte_liga") stop("Daten kaputt") else list(liga = key),
    nachrechnen = function(...) stop("Rechnung kaputt")
  )
  seite <- luc_von(l, "seite")
  expect_length(seite, 1L)
  expect_true(all(c("bundesliga", "dritte_liga") %in% names(seite[[1]]$args$ergebnisse)))
  expect_false("dritte_liga" %in% names(seite[[1]]$args$chancen))
  expect_true("zweite_bundesliga" %in% names(seite[[1]]$args$chancen))
  expect_length(luc_von(l, "nachrechnen"), 2L)
  for (grund in c("Festhalten kaputt", "Daten kaputt", "Rechnung kaputt")) {
    expect_true(any(grepl(grund, l$meldungen)), info = grund)
  }
})

test_that("Durchlauf mit echtem Simulator: Seite vollstaendig und im Einklang mit der Ligaseite", {
  skip_if_no_rust(source_module("rust_integration"))
  out <- withr::local_tempdir()
  teamlist <- withr::local_tempfile(fileext = ".csv")
  utils::write.table(chancen_teams(), teamlist, sep = ";", row.names = FALSE, quote = FALSE)
  ergebnisse <- NULL
  stub(update_all_leagues_loop, "retrieveResults", function(league, season) {
    if (league == "78") chancen_spiele(3) else NULL
  })
  stub(update_all_leagues_loop, "generate_static_site", function(...) {
    ergebnisse <<- list(...)$ergebnisse
    # Arbeitsverzeichnis ist hier die Repo-Wurzel, source_module() geht nicht.
    gen <- new.env()
    source("RCode/generate_static_site.R", local = gen)
    gen$generate_static_site(...)
  })
  suppressWarnings(suppressMessages(with_repo_root(update_all_leagues_loop(
    duration = 0, loops = 1, initial_wait = 0, n = 500, saison = "2026",
    TeamList_file = teamlist, static_site_dir = out
  ))))

  j <- chancen_json_lesen(html_lesen(file.path(out, "bundesliga-chancen.html")))
  expect_length(j$stichtage, 7L)
  abstieg <- rowSums(unclass(ergebnisse$bundesliga)[, 17:18])
  for (t in j$teams) {
    reihen <- lapply(t$verlauf, function(r) vapply(r, function(p) if (is.null(p)) NA_real_ else p, numeric(1)))
    expect_false(anyNA(unlist(reihen)), info = t$kuerzel)
    expect_equal(Reduce(`+`, reihen), rep(1, 7), tolerance = 1e-3, info = t$kuerzel)
    expect_equal(reihen$Abstieg[7], abstieg[[t$kuerzel]], tolerance = 1e-4, info = t$kuerzel)
  }
  expect_match(html_lesen(file.path(out, "index.html")), 'href="bundesliga-chancen.html"', fixed = TRUE)
})

test_that("Durchlauf mit allen Regionalligen: Verlauf im Einklang mit der Ligaseite, auch nach der 3. Liga allein", {
  skip_if_no_rust(source_module("rust_integration"))
  out <- withr::local_tempdir()
  teams <- chancen_rl_teams()
  teamlist <- withr::local_tempfile(fileext = ".csv")
  utils::write.table(teams, teamlist, sep = ";", row.names = FALSE, quote = FALSE)
  stand <- chancen_rl_stand(2, teams)
  spaeter <- chancen_spiele(3, chancen_rl_ligateams(teams, "dritte_liga"))
  abrufe <- 0L
  seiten <- list()
  uhr <- runden_uhr(takt = 120)
  stub(update_all_leagues_loop, "retrieveLiveFixtures", uhr$tick(function(...) integer(0)))
  stub(update_all_leagues_loop, "retrieveResults", function(league, season) {
    key <- names(.CHANCEN_RL_LIGEN)[match(league, .CHANCEN_RL_LIGEN)]
    if (is.na(key)) return(NULL)
    if (key == "dritte_liga") {
      abrufe <<- abrufe + 1L
      if (abrufe > 1L) return(spaeter)
    }
    stand[[key]]
  })
  stub(update_all_leagues_loop, "generate_static_site", function(...) {
    seiten[[length(seiten) + 1L]] <<- list(...)
    invisible(character(0))
  })
  suppressWarnings(suppressMessages(with_repo_root(update_all_leagues_loop(
    duration = 0, loops = 2, initial_wait = 0, n = 200, saison = "2026", TeamList_file = teamlist,
    static_site_dir = out, full_fetch_mindestens_alle = 1, jetzt = uhr$jetzt
  ))))

  expect_length(seiten, 2L)
  for (s in seiten) {
    for (key in grep("^rl_", names(.CHANCEN_RL_LIGEN), value = TRUE)) {
      abstieg <- s$ergebnisse[[paste0(key, "_abstieg")]]
      for (t in s$chancen[[key]]$teams) {
        expect_equal(utils::tail(t$verlauf$Abstieg, 1), abstieg[t$kuerzel, "Abstieg"], tolerance = 1e-9,
                     info = paste(key, t$kuerzel))
      }
      expect_length(s$chancen[[key]]$teams, 18L)
    }
  }
  # Runde 2 kennt nur neue Drittliga-Ergebnisse; Nordost rechnet sie ein.
  nordost <- function(s) lapply(s$chancen$rl_nordost$teams, function(t) utils::tail(t$verlauf$Abstieg, 1))
  expect_false(identical(nordost(seiten[[1]]), nordost(seiten[[2]])))
  # Nachgerechnet wurde nach Runde 1; geschrieben werden auch die RL-Seiten.
  expect_true(file.exists(file.path(out, "rl-nord-chancen.html")))
})

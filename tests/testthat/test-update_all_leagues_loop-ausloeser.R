# Was eine neue Prognose ausloest -- und mit welchem Seed sie rechnet.
#
# Verglichen werden die feststehenden Ergebnisse (ID, Status, Tore), nicht nur
# die Menge der beendeten Spiele: Eine Torkorrektur des Anbieters und eine
# Wertung am gruenen Tisch aendern die Endtabelle ebenso. Laufende Spiele
# loesen weiterhin nichts aus (test-update_all_leagues_loop-gating.R).

library(testthat)
library(mockery)

source("../../RCode/update_all_leagues_loop.R", local = TRUE)

# Faehrt drei Runden mit zwei Vollabrufen (Runde 1 und Sicherheitsabruf in
# Runde 3) und gibt die Simulationsaufrufe zurueck: Liste der `seed`-Argumente.
ausloeser_lauf <- function(vorher, nachher) {
  bl_abrufe <- 0L
  seeds <- list()
  stub(update_all_leagues_loop, "connect_rust_simulator", function() TRUE)
  stub(update_all_leagues_loop, "retrieveResults", function(league, season) {
    if (league == "78") bl_abrufe <<- bl_abrufe + 1L
    if (bl_abrufe <= 1L) vorher else nachher
  })
  uhr <- runden_uhr(takt = 120)
  stub(update_all_leagues_loop, "retrieveLiveFixtures",
       uhr$tick(function(...) integer(0)))
  stub(update_all_leagues_loop, "transform_data", function(...) fake_transformed())
  stub(update_all_leagues_loop, "leagueSimulatorRust", function(..., seed = NULL,
                                                                eligibilityMasks = NULL) {
    seeds[[length(seeds) + 1L]] <<- if (is.null(seed)) NA_integer_ else seed
    m <- matrix(1 / 18, nrow = 18, ncol = 18)
    if (!is.null(eligibilityMasks)) attr(m, "eligible_rank_probabilities") <- list(m)
    m
  })
  stub(update_all_leagues_loop, "build_league_page_data", function(...) NULL)
  stub(update_all_leagues_loop, "generate_static_site", function(...) invisible(character(0)))

  suppressMessages(with_repo_root({
    update_all_leagues_loop(
      duration = 0, loops = 3, initial_wait = 0, n = 10,
      saison = "2024", TeamList_file = "tests/testthat/fixtures/rust-required/TeamList_minimal.csv",
      static_site_dir = tempdir(),
      full_fetch_mindestens_alle = 2 * 120, jetzt = uhr$jetzt
    )
  }))
  expect_equal(bl_abrufe, 2L)
  unlist(seeds)
}

ausloeser_spiele <- function(status, heim, gast) {
  fake_fixtures(status, ids = c(100L, 101L), goals_home = heim, goals_away = gast)
}

test_that("eine Torkorrektur an einem beendeten Spiel loest eine neue Prognose aus", {
  seeds <- ausloeser_lauf(
    vorher = ausloeser_spiele(c("FT", "NS"), c(2L, NA), c(0L, NA)),
    nachher = ausloeser_spiele(c("FT", "NS"), c(2L, NA), c(1L, NA))
  )
  expect_length(seeds, 2L * n_sims_pro_runde())
})

test_that("eine Wertung mit Toren loest eine neue Prognose aus", {
  seeds <- ausloeser_lauf(
    vorher = ausloeser_spiele(c("FT", "NS"), c(2L, NA), c(0L, NA)),
    nachher = ausloeser_spiele(c("FT", "AWD"), c(2L, 3L), c(0L, 0L))
  )
  expect_length(seeds, 2L * n_sims_pro_runde())
})

test_that("eine nachtraegliche Wertung mit unveraenderten Toren loest eine neue Prognose aus", {
  # FT -> AWD: Das Ergebnis bleibt, bewegt aber die ELO nicht mehr.
  seeds <- ausloeser_lauf(
    vorher = ausloeser_spiele(c("FT", "FT"), c(2L, 3L), c(0L, 0L)),
    nachher = ausloeser_spiele(c("FT", "AWD"), c(2L, 3L), c(0L, 0L))
  )
  expect_length(seeds, 2L * n_sims_pro_runde())
})

test_that("ein zurueckgenommenes Ergebnis loest eine neue Prognose aus", {
  seeds <- ausloeser_lauf(
    vorher = ausloeser_spiele(c("FT", "FT"), c(2L, 1L), c(0L, 1L)),
    nachher = ausloeser_spiele(c("FT", "NS"), c(2L, NA), c(0L, NA))
  )
  expect_length(seeds, 2L * n_sims_pro_runde())
})

test_that("unveraenderte Ergebnisse loesen nichts aus, auch in anderer Reihenfolge", {
  seeds <- ausloeser_lauf(
    vorher = fake_fixtures(c("FT", "FT"), ids = c(100L, 101L),
                           goals_home = c(2L, 1L), goals_away = c(0L, 1L)),
    nachher = fake_fixtures(c("FT", "FT"), ids = c(101L, 100L),
                            goals_home = c(1L, 2L), goals_away = c(1L, 0L))
  )
  expect_length(seeds, n_sims_pro_runde())
})

test_that("die fuenf Ligen mit Chancen-Seite rechnen mit festem Seed, die Regionalligen ohne", {
  spiele <- ausloeser_spiele(c("FT", "NS"), c(2L, NA), c(0L, NA))
  erster <- ausloeser_lauf(spiele, spiele)
  zweiter <- ausloeser_lauf(spiele, spiele)

  views <- unclass(source_module("league_views")$league_views())
  mit_chancen <- vapply(source_module("league_registry")$active_league_keys(),
                        function(k) !is.null(views[[k]]$chancen_slug), logical(1))
  expect_equal(sum(mit_chancen), 5L)
  expect_identical(!is.na(erster), unname(mit_chancen))
  # Derselbe Spielstand, ein neuer Lauf: derselbe Seed.
  expect_identical(erster, zweiter)
})

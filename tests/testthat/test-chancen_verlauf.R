library(testthat)

# Schluessel und Seed eines Simulationslaufs: gleiche Eingaben ergeben
# denselben Lauf, auch nach einem Neustart des Schedulers.

cv_spielplan <- function(tore_heim = c(2, NA), elo_a = 1500) {
  df <- data.frame(
    TeamHeim = c("AAA", "BBB"), TeamGast = c("BBB", "AAA"),
    ToreHeim = tore_heim, ToreGast = c(1, NA),
    AAA = c(elo_a, NA), BBB = c(1480, NA)
  )
  attr(df, "elo_neutral") <- c(FALSE, FALSE)
  df
}

test_that("sim_schluessel haengt an jeder Eingabe, die die Prognose aendert", {
  cv <- source_module("chancen_verlauf")
  basis <- cv$sim_schluessel(cv_spielplan(), n = 10000)

  expect_type(basis, "character")
  expect_length(basis, 1L)
  expect_identical(cv$sim_schluessel(cv_spielplan(), n = 10000), basis)

  gewertet <- cv_spielplan()
  attr(gewertet, "elo_neutral") <- c(TRUE, FALSE)
  gedreht <- cv_spielplan()
  gedreht$TeamHeim <- rev(gedreht$TeamHeim)
  gedreht$TeamGast <- rev(gedreht$TeamGast)
  varianten <- c(
    tore = cv$sim_schluessel(cv_spielplan(tore_heim = c(3, NA)), n = 10000),
    offen = cv$sim_schluessel(cv_spielplan(tore_heim = c(NA, NA)), n = 10000),
    elo = cv$sim_schluessel(cv_spielplan(elo_a = 1500.1), n = 10000),
    neutral = cv$sim_schluessel(gewertet, n = 10000),
    paarung = cv$sim_schluessel(gedreht, n = 10000),
    n = cv$sim_schluessel(cv_spielplan(), n = 5000),
    tormodell = cv$sim_schluessel(cv_spielplan(), n = 10000,
                                  tormodell = list(tore_slope = 0.0024, tore_intercept = 1.65)),
    maske = cv$sim_schluessel(cv_spielplan(), n = 10000, masken = list(c(TRUE, FALSE)))
  )
  expect_false(anyDuplicated(c(basis, varianten)) > 0L)
})

test_that("sim_schluessel ignoriert die Darstellung der Daten", {
  cv <- source_module("chancen_verlauf")
  basis <- cv$sim_schluessel(cv_spielplan(), n = 10000)

  ganzzahlig <- cv_spielplan()
  ganzzahlig$ToreHeim <- as.integer(ganzzahlig$ToreHeim)
  ganzzahlig$ToreGast <- as.integer(ganzzahlig$ToreGast)
  expect_identical(cv$sim_schluessel(ganzzahlig, n = 10000L), basis)

  als_tibble <- tibble::as_tibble(cv_spielplan())
  attr(als_tibble, "elo_neutral") <- c(FALSE, FALSE)
  expect_identical(cv$sim_schluessel(als_tibble, n = 10000), basis)

  # Ohne Attribut ist kein Spiel ELO-neutral -- wie in leagueSimulatorRust().
  ohne <- cv_spielplan()
  attr(ohne, "elo_neutral") <- NULL
  expect_identical(cv$sim_schluessel(ohne, n = 10000), basis)

  # NULL-Felder und eine leere Liste heissen beide: Defaults der Engine.
  expect_identical(cv$sim_schluessel(cv_spielplan(), n = 10000, tormodell = NULL), basis)
})

test_that("sim_seed macht aus dem Schluessel eine Ganzzahl, die JSON und u64 tragen", {
  cv <- source_module("chancen_verlauf")
  schluessel <- vapply(seq_len(50), function(n) cv$sim_schluessel(cv_spielplan(), n = n), "")
  seeds <- vapply(schluessel, cv$sim_seed, integer(1))

  expect_false(anyNA(seeds))
  expect_true(all(seeds >= 0L & seeds < 2^28))
  expect_gt(length(unique(seeds)), 45L)
  expect_identical(cv$sim_seed(schluessel[[1]]), unname(seeds[1]))
})

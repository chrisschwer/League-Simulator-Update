# Stichtage und Spielstand je Stichtag: Welche Tage der Verlauf zeigt und
# welche Ergebnisse an einem Tag schon bekannt waren.

test_that("Stichtage sind Berliner Tage mit Ergebnis, aufsteigend und ohne Doppel", {
  cv <- source_module("chancen_verlauf")
  # Das neunte Spiel je Runde beginnt 22:30 UTC, in Berlin also am Sonntag.
  expect_identical(cv$chancen_stichtage(chancen_spiele(2)),
                   c("2026-08-22", "2026-08-23", "2026-08-29", "2026-08-30"))
  expect_identical(cv$chancen_stichtage(chancen_spiele(0)), character(0))
})

test_that("Stichtage zaehlen nur feststehende Ergebnisse", {
  cv <- source_module("chancen_verlauf")
  fx <- chancen_spiele(1)
  basis <- cv$chancen_stichtage(fx)
  # Spiel 10 gehoert zum zweiten Spieltag (Samstag, 29.08.).
  mit <- function(status, heim = 1, gast = 0) {
    cv$chancen_stichtage(chancen_ergebnis(fx, 10, heim, gast, status = status))
  }
  for (status in c("FT", "AET", "PEN", "AWD", "WO")) {
    expect_identical(mit(status), c(basis, "2026-08-29"), info = status)
  }
  for (status in c("NS", "1H", "HT", "PST", "CANC", "ABD")) {
    expect_identical(mit(status), basis, info = status)
  }
  # Ohne beide Tore steht kein Ergebnis fest -- wie in transform_data().
  expect_identical(mit("AWD", NA, NA), basis)
  expect_identical(mit("FT", 1, NA), basis)
})

test_that("Relegationsspiele nach der Hauptrunde bilden keinen Stichtag", {
  cv <- source_module("chancen_verlauf")
  fx <- chancen_spiele(1)
  fx <- chancen_ergebnis(fx, 10, 1, 0)
  fx$league$round[10] <- "Relegation Round"
  expect_identical(cv$chancen_stichtage(fx), c("2026-08-22", "2026-08-23"))
})

test_that("der Stand eines Stichtags blendet spaetere Ergebnisse aus und sonst nichts", {
  cv <- source_module("chancen_verlauf")
  fx <- chancen_spiele(3)
  stand <- cv$chancen_stand(fx, "2026-08-29")

  # Spieltag 1 (1-9) und die acht Samstagsspiele von Spieltag 2 (10-17).
  bekannt <- fx$fixture$id <= 17
  expect_identical(stand$goals$home[bekannt], fx$goals$home[bekannt])
  expect_identical(stand$goals$away[bekannt], fx$goals$away[bekannt])
  expect_true(all(is.na(stand$goals$home[!bekannt])))
  expect_true(all(is.na(stand$goals$away[!bekannt])))
  expect_identical(unique(stand$fixture$status$short[!bekannt]), "NS")
  expect_identical(stand$fixture$date, fx$fixture$date)
  expect_identical(stand$teams, fx$teams)

  # transform_data() macht daraus denselben Spielplan, als waere danach noch
  # nichts gespielt.
  frueher <- chancen_spiele(2)
  frueher <- chancen_ergebnis(frueher, 18, NA, NA, status = "NS")
  expect_equal(transform_data(stand, chancen_teams()), transform_data(frueher, chancen_teams()))
})

test_that("der Startpunkt kennt kein Ergebnis", {
  cv <- source_module("chancen_verlauf")
  stand <- cv$chancen_stand(chancen_spiele(3), NA_character_)
  expect_true(all(is.na(stand$goals$home)))
  expect_identical(unique(stand$fixture$status$short), "NS")
})

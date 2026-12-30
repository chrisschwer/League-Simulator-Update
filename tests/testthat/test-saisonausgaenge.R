library(testthat)

# Saisonausgaenge je Liga: liga_ausgaenge() buendelt die Prognose zu Zonen plus
# Mittelfeld. Abnehmer sind der Hingucker und der Chancen-Verlauf.

sa <- source_module("saisonausgaenge", "hingucker", "league_views", "league_details")

test_that("liga_ausgaenge buendelt die Bundesliga-Plaetze zu Zonen plus Mittelfeld", {
  aus <- sa$liga_ausgaenge(hg_views("bundesliga")$bundesliga, hg_env_bundesliga())

  expect_equal(colnames(aus),
               c("Meister", "Champions League", "Europa League",
                 "Conference League Quali", "Mittelfeld", "Relegation", "Abstieg"))
  expect_equal(unname(aus["T1", ]) * 18, c(1, 3, 1, 1, 9, 1, 2))
  expect_equal(unname(rowSums(aus)), rep(1, 18))
  # (1 + 9 + 1 + 1 + 81 + 1 + 4) / 18^2 = 98 / 324
  expect_equal(sa$inverse_simpson(aus["T1", ]), 324 / 98)
})

test_that("ein Team mit sicherem Platz hat die effektive Zahl 1", {
  env <- hg_env_bundesliga()
  m <- unclass(env$Ergebnis)
  m["T1", ] <- c(1, rep(0, 17))
  env$Ergebnis <- as.table(m)

  aus <- sa$liga_ausgaenge(hg_views("bundesliga")$bundesliga, env)

  expect_equal(sa$inverse_simpson(aus["T1", ]), 1)
})

test_that("liga_ausgaenge zaehlt negative Grenzen von unten (Frauen-Bundesliga)", {
  env <- new.env()
  env$Ergebnis_frauen_bundesliga <- hg_gleichverteilt(14L)

  aus <- sa$liga_ausgaenge(hg_views("frauen_bundesliga")$frauen_bundesliga, env)

  expect_equal(unname(aus["T1", "Abstieg"]), 2 / 14)
  expect_equal(unname(aus["T1", "Meister"]), 1 / 14)
  expect_equal(unname(rowSums(aus)), rep(1, 14))
})

test_that("optionale berechnete Spalten zaehlen nicht als eigener Ausgang", {
  # 2. Bundesliga: "Aufstieg gesamt" und "Abstieg gesamt" sind Zusatzzahlen.
  env <- new.env()
  env$Ergebnis2 <- hg_gleichverteilt(18L)

  aus <- sa$liga_ausgaenge(hg_views("zweite_bundesliga")$zweite_bundesliga, env)

  expect_false(any(grepl("gesamt", colnames(aus))))
  expect_equal(unname(rowSums(aus)), rep(1, 18))
})

test_that("die 3. Liga liest das obere Panel als Rang unter den Berechtigten, das untere als Tabellenplatz", {
  env <- new.env()
  env$Ergebnis3 <- hg_gleichverteilt(20L)
  # Eine gesperrte Zweitvertretung traegt im oberen Panel null (ADR 0009).
  top <- unclass(hg_gleichverteilt(20L))
  top["T2", ] <- 0
  env$Ergebnis3_Aufstieg <- as.table(top)

  aus <- sa$liga_ausgaenge(hg_views("dritte_liga")$dritte_liga, env)

  expect_equal(unname(aus["T2", c("Aufstieg", "Relegation", "DFB-Pokal")]), c(0, 0, 0))
  expect_equal(unname(aus["T2", "Abstieg"]), 4 / 20)
  expect_equal(unname(aus["T1", "Aufstieg"]), 2 / 20)
  expect_equal(unname(rowSums(aus)), rep(1, 20))
})

test_that("die Normierung faengt entartete Eingaben ab: die Zeilensumme bleibt 1", {
  env <- new.env()
  env$Ergebnis3 <- hg_gleichverteilt(20L)
  top <- unclass(hg_gleichverteilt(20L))
  top["T1", ] <- c(0.7, rep(0.3 / 19, 19))
  env$Ergebnis3_Aufstieg <- as.table(top)
  unten <- unclass(hg_gleichverteilt(20L))
  unten["T1", ] <- c(rep(0.3 / 19, 19), 0.7)
  env$Ergebnis3 <- as.table(unten)

  aus <- sa$liga_ausgaenge(hg_views("dritte_liga")$dritte_liga, env)

  expect_equal(unname(rowSums(aus)), rep(1, 20))
  expect_equal(unname(aus["T1", "Mittelfeld"]), 0)
})

test_that("Regionalliga Bayern: Aufstiegsspiele und Abstieg kommen aus den berechneten Objekten", {
  teams <- paste0("T", 1:19)
  env <- new.env()
  env$Ergebnis_rl_bayern <- hg_gleichverteilt(19L)
  # Meister (Platz 1) = 1/19 je Team.
  env$Ergebnis_rl_bayern_aufstieg <- data.frame(Aufstieg = rep(0.02, 19),
                                                row.names = teams)
  env$Ergebnis_rl_bayern_abstieg <- data.frame(Relegation = rep(0.1, 19),
                                               Abstieg = rep(0.1, 19),
                                               row.names = teams)

  aus <- sa$liga_ausgaenge(hg_views("rl_bayern")$rl_bayern, env)

  # Eine Zone "Aufstiegsspiele" (erster Berechtigter = hier der Meister, 1/19),
  # kein Aufstieg und kein "verloren": Teilnahme zaehlt, nicht der Ausgang.
  expect_equal(colnames(aus), c("Aufstiegsspiele", "Mittelfeld", "Relegation", "Abstieg"))
  expect_equal(unname(aus["T1", "Aufstiegsspiele"]), 1 / 19)
  expect_equal(unname(rowSums(aus)), rep(1, 19))
})

test_that("Verzicht in Nord oder Bayern: wer verzichtet, spielt keine Aufstiegsspiele", {
  teams <- paste0("T", 1:19)
  env <- new.env()
  env$Ergebnis_rl_bayern <- hg_gleichverteilt(19L)
  # T1 verzichtet (spielt nie), T2 rueckt nach und spielt mit 10 %.
  aufstieg <- data.frame(Aufstieg = c(0, 0.04, rep(0.01, 17)), row.names = teams)
  attr(aufstieg, "p_erster_berechtigter") <- stats::setNames(c(0, 0.1, rep(1 / 19, 17)), teams)
  attr(aufstieg, "verzichtet") <- "T1"
  env$Ergebnis_rl_bayern_aufstieg <- aufstieg
  env$Ergebnis_rl_bayern_abstieg <- data.frame(Relegation = rep(0.1, 19),
                                               Abstieg = rep(0.1, 19), row.names = teams)

  aus <- sa$liga_ausgaenge(hg_views("rl_bayern")$rl_bayern, env)

  expect_equal(unname(aus["T1", "Aufstiegsspiele"]), 0)
  # Das Meisterplus von T1 (1/19) fliesst ins Mittelfeld, nicht in Aufstiegsspiele.
  expect_equal(unname(aus["T1", "Mittelfeld"]), 0.8)
  # T2 spielt mit 10 %; ob es die Spiele gewinnt, zaehlt hier nicht.
  expect_equal(unname(aus["T2", "Aufstiegsspiele"]), 0.1)
  expect_equal(unname(rowSums(aus)), rep(1, 19))
})

test_that("Verzicht in einer Direktstaffel: Aufstieg ist P(erster Berechtigter), nicht P(Platz 1)", {
  teams <- paste0("T", 1:18)
  env <- new.env()
  env$Ergebnis_rl_west <- hg_gleichverteilt(18L)
  m <- unclass(env$Ergebnis_rl_west)
  m["T1", ] <- c(0.6, rep(0.4 / 17, 17))   # T1 haette gute Chancen auf Platz 1 ...
  env$Ergebnis_rl_west <- as.table(m)
  aufstieg <- data.frame(Aufstieg = c(0, 0.5, rep(0.5 / 16, 16)), row.names = teams)
  attr(aufstieg, "verzichtet") <- "T1"       # ... verzichtet aber
  env$Ergebnis_rl_west_aufstieg <- aufstieg
  env$Ergebnis_rl_west_abstieg <- data.frame(Abstieg = rep(0.1, 18), row.names = teams)

  aus <- sa$liga_ausgaenge(hg_views("rl_west")$rl_west, env)

  expect_equal(unname(aus["T1", "Aufstieg"]), 0)
  expect_equal(unname(aus["T2", "Aufstieg"]), 0.5)
  expect_equal(unname(rowSums(aus)), rep(1, 18))
})

test_that("liga_ausgaenge liefert NULL, wenn eine tragende Quelle fehlt", {
  env <- new.env()
  expect_null(sa$liga_ausgaenge(hg_views("bundesliga")$bundesliga, env))

  env$Ergebnis_rl_bayern <- hg_gleichverteilt(19L)  # Abstiegsobjekt fehlt
  expect_null(sa$liga_ausgaenge(hg_views("rl_bayern")$rl_bayern, env))
})

test_that("saisonausgaenge.R laeuft ohne hingucker.R", {
  allein <- source_module("saisonausgaenge")

  aus <- allein$liga_ausgaenge(hg_views("bundesliga")$bundesliga, hg_env_bundesliga())

  expect_equal(unname(rowSums(aus)), rep(1, 18))
  expect_false(exists("hingucker_kandidaten", envir = allein, inherits = FALSE))
})

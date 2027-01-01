# Die Daten der Chancen-Seite: der Vertrag mit Seite und Widget, soweit er im
# Modul entsteht. Das eingebettete JSON prueft test-render_chancen.R.

# Prognose, in der jeder Verein dieselben Platzwahrscheinlichkeiten hat.
cvd_prognose <- function(plaetze) {
  p <- numeric(18)
  p[as.integer(names(plaetze))] <- plaetze
  matrix(p, 18, 18, byrow = TRUE, dimnames = list(chancen_teams()$ShortText, as.character(1:18)))
}

cvd_top <- function(plaetze) {
  cv <- source_module("chancen_verlauf")
  speicher <- cv$chancen_speicher_neu()
  fx <- chancen_spiele(1)
  cv$chancen_hauptlauf_merken("bundesliga", fx, chancen_teams(), cvd_prognose(plaetze), 100, speicher = speicher)
  cv$chancen_daten("bundesliga", chancen_entry(fx), Sys.time(), speicher = speicher)$teams[[1]]$top
}

test_that("Kopfdaten: Version, Liga, Saison, Stand mit Berliner Zeitversatz", {
  u <- chancen_umgebung()
  u$lauf(chancen_spiele(2))
  d <- u$daten()
  expect_identical(names(d), c("version", "liga", "saison", "stand", "zonen", "stichtage", "vergleich",
                                 "teams"))
  expect_identical(d$version, 1L)
  expect_identical(d$liga, "Bundesliga")
  expect_identical(d$saison, "2026/27")
  expect_identical(d$stand, "2026-12-30T11:00:00+01:00")
  expect_identical(d$stichtage, c(NA, "2026-08-22", "2026-08-23", "2026-08-29", "2026-08-30"))
})

test_that("die Frauen-Bundesliga heisst nicht wie die der Herren", {
  # nav_label ist bei beiden "Bundesliga"; das Widget braucht den Unterschied.
  u <- chancen_umgebung("frauen_bundesliga", chancen_teams(82))
  u$lauf(chancen_spiele(1))
  expect_identical(u$daten()$liga, "Frauen-Bundesliga")
})

test_that("Zonen in Anzeigereihenfolge, ohne die Gesamtspalten mit Relegation", {
  u <- chancen_umgebung()
  u$lauf(chancen_spiele(1))
  expect_identical(u$daten()$zonen,
                   c("Meister", "Champions League", "Europa League", "Conference League Quali",
                     "Mittelfeld", "Relegation", "Abstieg"))
})

test_that("Vereine in Tabellenreihenfolge, mit TeamID, Kuerzel, Name und allen Zonen", {
  u <- chancen_umgebung()
  fx <- chancen_spiele(3)
  u$lauf(fx)
  d <- u$daten()
  tabelle <- chancen_entry(fx)$tabelle
  expect_equal(vapply(d$teams, function(t) t$id, numeric(1)), tabelle$team_id)
  expect_identical(vapply(d$teams, function(t) t$kuerzel, ""), tabelle$kuerzel)
  expect_identical(vapply(d$teams, function(t) t$name, ""), tabelle$name)
  for (t in d$teams) {
    expect_identical(names(t$verlauf), d$zonen)
    expect_identical(unname(lengths(t$verlauf)), rep(7L, length(d$zonen)))
  }
})

test_that("top: hoechstens drei Zonen nach heutiger Wahrscheinlichkeit", {
  expect_identical(cvd_top(c(`1` = .1, `10` = .3, `16` = .2, `17` = .4)),
                   c("Abstieg", "Mittelfeld", "Relegation"))
})

test_that("top: bei Gleichstand gilt die Anzeigereihenfolge", {
  expect_identical(cvd_top(c(`1` = .25, `5` = .25, `10` = .25, `17` = .25)),
                   c("Meister", "Europa League", "Mittelfeld"))
})

test_that("top: Zonen unter 0,5 Prozent entfallen, ab 0,5 Prozent bleiben sie", {
  expect_identical(cvd_top(c(`1` = 1)), "Meister")
  expect_identical(cvd_top(c(`1` = .996, `2` = .004)), "Meister")
  expect_identical(cvd_top(c(`1` = .99, `2` = .006, `5` = .004)), c("Meister", "Champions League"))
})

test_that("top folgt der heutigen Prognose, nicht der frueheren", {
  u <- chancen_umgebung()
  u$lauf(chancen_spiele(3))
  u$rechnen()
  d <- u$daten()
  for (t in d$teams) {
    heute <- vapply(t$verlauf, function(r) r[[7]], numeric(1))
    erwartet <- names(sort(-heute))[1:3]
    expect_identical(t$top, erwartet[heute[erwartet] >= .005], info = t$kuerzel)
  }
})

test_that("vor dem ersten Spiel gibt es nur den Startpunkt, die heutige Prognose", {
  u <- chancen_umgebung()
  prognose <- u$lauf(chancen_spiele(0))
  expect_length(u$rechnen(), 0L)
  d <- u$daten()
  expect_identical(d$stichtage, NA_character_)
  zonen <- u$cv$chancen_zonen("bundesliga", prognose)
  expect_identical(unlist(d$teams[[1]]$verlauf), zonen[d$teams[[1]]$kuerzel, ])
})

test_that("ohne Hauptlauf oder ohne Tabelle gibt es keine Daten", {
  u <- chancen_umgebung()
  jetzt <- Sys.time()
  expect_null(u$cv$chancen_daten("bundesliga", chancen_entry(chancen_spiele(1)), jetzt, speicher = u$speicher))
  u$lauf(chancen_spiele(1))
  expect_null(u$cv$chancen_daten("bundesliga", NULL, jetzt, speicher = u$speicher))
})

test_that("ein Verein der Tabelle ohne Prognose ist ein Fehler, keine leere Zeile", {
  u <- chancen_umgebung()
  fx <- chancen_spiele(1)
  u$lauf(fx)
  entry <- chancen_entry(fx)
  entry$tabelle$kuerzel[1] <- "XXX"
  expect_error(u$cv$chancen_daten("bundesliga", entry, Sys.time(), speicher = u$speicher), "XXX")
})

test_that("verglichen wird mit dem Stand vor dem zuletzt abgeschlossenen Spieltag", {
  vergleich <- function(fixtures) {
    u <- chancen_umgebung()
    u$lauf(fixtures)
    u$daten()$vergleich
  }
  # Spieltage am 22./23.08., 29./30.08., 05./06.09. mit je neun Spielen.
  expect_identical(vergleich(chancen_spiele(3)), "2026-08-30")
  # Angefangen ist nicht abgeschlossen: Der dritte Spieltag zaehlt erst, wenn er fertig ist.
  expect_identical(vergleich(chancen_ergebnis(chancen_spiele(2), 19, 1, 0)), "2026-08-23")
  # Ein verschobenes Spiel haelt den Spieltag nicht offen.
  expect_identical(vergleich(chancen_ergebnis(chancen_spiele(3), 27, NA, NA, "PST")), "2026-08-30")
  # Erster Spieltag, fertig oder nicht, und vor der Saison: die Prognose vor dem ersten Spiel.
  expect_identical(vergleich(chancen_spiele(1)), NA_character_)
  expect_identical(vergleich(chancen_ergebnis(chancen_spiele(0), 1, 1, 0)), NA_character_)
  expect_identical(vergleich(chancen_spiele(0)), NA_character_)
})

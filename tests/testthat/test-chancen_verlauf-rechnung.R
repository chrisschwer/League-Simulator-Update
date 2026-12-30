# Nachrechnen der Punkte: was gerechnet wird, was behalten wird und was eine
# Aenderung am Spielplan ausloest. Simulator-Attrappe aus helper-chancen.R: Ihre
# Prognose haengt am Seed und damit an allen Eingaben des Laufs.

cvr_reihen <- function(daten) lapply(daten$teams, function(t) t$verlauf)

# Die Punkte aller Vereine und Zonen je Stichtag, benannt nach dem Stichtag
# und in fester Vereinsreihenfolge (die Tabelle aendert sich mit jedem Ergebnis).
cvr_punkte <- function(daten) {
  teams <- daten$teams[order(vapply(daten$teams, function(t) t$kuerzel, ""))]
  tage <- ifelse(is.na(daten$stichtage), "Start", daten$stichtage)
  stats::setNames(lapply(seq_along(tage), function(i) {
    unlist(lapply(teams, function(t) vapply(t$verlauf, function(r) r[[i]], numeric(1))))
  }), tage)
}

test_that("nach dem Nachrechnen hat jeder Stichtag einen Punkt, der letzte ist der Hauptlauf", {
  u <- chancen_umgebung()
  prognose <- u$lauf(chancen_spiele(3))
  expect_identical(as.character(u$rechnen()), "bundesliga")
  d <- u$daten()

  expect_length(d$stichtage, 7L)
  expect_false(anyNA(unlist(cvr_reihen(d))))
  # Ein Lauf fuer den Hauptlauf und je einer fuer Start und fuenf Stichtage:
  # Der letzte Punkt braucht keinen eigenen.
  expect_length(u$aufrufe(), 7L)
  expect_identical(vapply(u$aufrufe(), function(a) a$ergebnisse, integer(1)),
                   c(27L, 26L, 18L, 17L, 9L, 8L, 0L))

  zonen <- u$cv$chancen_zonen("bundesliga", prognose)
  for (t in d$teams) {
    letzte <- vapply(t$verlauf, function(r) r[[7]], numeric(1))
    expect_identical(letzte, zonen[t$kuerzel, ], info = t$kuerzel)
  }
})

test_that("je Verein und Stichtag ergeben alle Zonen zusammen 1", {
  for (key in c("bundesliga", "zweite_frauen_bundesliga")) {
    liga <- if (key == "bundesliga") 78 else 1034
    u <- chancen_umgebung(key, chancen_teams(liga))
    u$lauf(chancen_spiele(2))
    u$rechnen()
    for (t in u$daten()$teams) {
      expect_equal(Reduce(`+`, t$verlauf), rep(1, 5), info = paste(key, t$kuerzel))
    }
  }
})

test_that("jeder Punkt rechnet mit Start-ELO, Tormodell, Masken und Iterationen des Hauptlaufs", {
  teams <- chancen_teams(1034)
  teams$Promotion[3] <- -50
  u <- chancen_umgebung("zweite_frauen_bundesliga", teams, n = 123)
  u$lauf(chancen_spiele(2))
  u$rechnen()

  aufrufe <- u$aufrufe()
  expect_length(aufrufe, 5L)
  tormodell <- source_module("league_registry")$goal_model_args("1034")
  for (a in aufrufe) {
    expect_identical(a$n, 123)
    expect_identical(a$slope, tormodell$tore_slope)
    expect_identical(a$intercept, tormodell$tore_intercept)
    expect_identical(a$masken, list(teams$Promotion == 0))
  }
  # Gesperrte Vereine steigen an keinem Stichtag auf.
  expect_identical(chancen_verein(u$daten(), "V03")$verlauf$Aufstieg, rep(0, 5))
})

test_that("ein geaendertes spaeteres Ergebnis veraendert keinen frueheren Punkt", {
  basis <- chancen_umgebung()
  basis$lauf(chancen_spiele(3))
  basis$rechnen()
  # Spiel 19: Samstag, 05.09. (dritter Spieltag).
  geaendert <- chancen_umgebung()
  geaendert$lauf(chancen_ergebnis(chancen_spiele(3), 19, 9, 0))
  geaendert$rechnen()

  a <- cvr_punkte(basis$daten())
  b <- cvr_punkte(geaendert$daten())
  expect_identical(names(a), names(b))
  gleich <- mapply(identical, a, b)
  expect_identical(unname(gleich), c(TRUE, TRUE, TRUE, TRUE, TRUE, FALSE, FALSE))
})

test_that("eine Korrektur rechnet genau die Tage ab diesem Spiel neu", {
  u <- chancen_umgebung()
  u$lauf(chancen_spiele(3))
  u$rechnen()
  vorher <- length(u$aufrufe())
  alt <- cvr_punkte(u$daten())

  # Spiel 10: Samstag, 29.08. Betroffen sind 29.08., 30.08., 05.09., 06.09.
  u$lauf(chancen_ergebnis(chancen_spiele(3), 10, 9, 0))
  u$rechnen()
  # Der 06.09. ist der Hauptlauf selbst, bleiben drei nachgerechnete.
  expect_length(u$aufrufe(), vorher + 1L + 3L)
  gleich <- mapply(identical, alt, cvr_punkte(u$daten()))
  expect_identical(names(which(!gleich)), c("2026-08-29", "2026-08-30", "2026-09-05", "2026-09-06"))
})

test_that("eine Wertung statt des Ergebnisses rechnet dieselben Tage neu, auch bei gleichen Toren", {
  fx <- chancen_spiele(2)
  u <- chancen_umgebung()
  u$lauf(fx)
  u$rechnen()
  vorher <- length(u$aufrufe())
  i <- which(fx$fixture$id == 10)
  u$lauf(chancen_ergebnis(fx, 10, fx$goals$home[i], fx$goals$away[i], status = "AWD"))
  u$rechnen()
  # Hauptlauf (30.08.) und der 29.08.
  expect_length(u$aufrufe(), vorher + 2L)
})

test_that("kommt ein Stichtag dazu, bleibt der bisher letzte Punkt unveraendert und kostet keinen Lauf", {
  u <- chancen_umgebung()
  u$lauf(chancen_spiele(2))
  u$rechnen()
  alt <- cvr_punkte(u$daten())
  vorher <- length(u$aufrufe())

  # Nur die acht Samstagsspiele des dritten Spieltags.
  u$lauf(chancen_ergebnis(chancen_spiele(3), 27, NA, NA, status = "NS"))
  expect_identical(as.character(u$rechnen()), character(0))
  expect_length(u$aufrufe(), vorher + 1L)
  neu <- cvr_punkte(u$daten())
  expect_identical(names(neu), c(names(alt), "2026-09-05"))
  expect_identical(neu[names(alt)], alt)
})

test_that("nach einem Neustart entstehen dieselben Werte", {
  fx <- chancen_spiele(3)
  erster <- chancen_umgebung()
  erster$lauf(fx)
  erster$rechnen()
  # Derselbe Stand, aber Tag fuer Tag gewachsen statt am Stueck gerechnet.
  gewachsen <- chancen_umgebung()
  for (gespielt in 1:3) {
    gewachsen$lauf(chancen_spiele(gespielt))
    gewachsen$rechnen()
  }
  expect_identical(gewachsen$daten(), erster$daten())
})

test_that("ein vollstaendiger Verlauf kostet in weiteren Runden keinen Lauf und keine Logzeile", {
  u <- chancen_umgebung()
  u$lauf(chancen_spiele(2))
  u$rechnen()
  vorher <- length(u$aufrufe())
  expect_silent(neu <- u$cv$chancen_nachrechnen(speicher = u$speicher))
  expect_length(neu, 0L)
  expect_length(u$aufrufe(), vorher)
})

test_that("das Zeitbudget begrenzt die Runde, gefuellt wird von neu nach alt", {
  u <- chancen_umgebung()
  u$lauf(chancen_spiele(3))
  luecken <- function() is.na(u$daten()$teams[[1]]$verlauf[[1]])
  expect_identical(luecken(), c(rep(TRUE, 6), FALSE))

  # Ohne Budget kein Punkt.
  expect_length(u$rechnen(budget_s = 0), 0L)
  expect_identical(luecken(), c(rep(TRUE, 6), FALSE))

  # Ein begrenztes Budget fuellt einen Teil, und zwar die neuesten Punkte ...
  u$rechnen(budget_s = 3, takt = 1)
  teil <- luecken()
  expect_true(any(!teil[1:6]) && any(teil[1:6]))
  expect_false(is.unsorted(rev(teil)))
  # ... und die naechsten Runden machen dort weiter, bis nichts mehr fehlt.
  u$rechnen()
  expect_false(any(luecken()))
  expect_length(u$aufrufe(), 7L)
})

test_that("bei knappem Budget bekommt jede Liga zuerst ihren juengsten fehlenden Punkt", {
  cv <- source_module("chancen_verlauf")
  cv$leagueSimulatorRust <- chancen_simulator()$sim
  speicher <- cv$chancen_speicher_neu()
  fx <- chancen_spiele(3)
  for (key in c("bundesliga", "zweite_bundesliga")) {
    liga <- if (key == "bundesliga") 78 else 79
    prognose <- chancen_hauptprognose(cv, fx, chancen_teams(liga), liga, 100)
    cv$chancen_hauptlauf_merken(key, fx, chancen_teams(liga), prognose, 100, speicher = speicher)
  }
  # Eine Uhr, die erst nach dem zweiten Punkt ueber das Budget springt.
  punkte <- 0L
  echt <- cv$leagueSimulatorRust
  cv$leagueSimulatorRust <- function(...) {
    punkte <<- punkte + 1L
    echt(...)
  }
  t0 <- as.POSIXct("2026-12-30 12:00:00", tz = "Europe/Berlin")
  suppressMessages(cv$chancen_nachrechnen(20, speicher = speicher,
                                          jetzt = function() t0 + if (punkte >= 2L) 21 else 0))
  for (key in c("bundesliga", "zweite_bundesliga")) {
    reihe <- cv$chancen_daten(key, chancen_entry(fx), t0, speicher = speicher)$teams[[1]]$verlauf[[1]]
    expect_identical(is.na(reihe), c(rep(TRUE, 5), FALSE, FALSE), info = key)
  }
})

test_that("scheitert eine Liga, rechnen die anderen weiter und die naechste Runde versucht es erneut", {
  cv <- source_module("chancen_verlauf")
  sim <- chancen_simulator()$sim
  cv$leagueSimulatorRust <- sim
  speicher <- cv$chancen_speicher_neu()
  fx <- chancen_spiele(2)
  frauen <- chancen_teams(82)
  cv$chancen_hauptlauf_merken("bundesliga", fx, chancen_teams(),
                              chancen_hauptprognose(cv, fx, chancen_teams(), 78, 100), 100, speicher = speicher)
  cv$chancen_hauptlauf_merken("frauen_bundesliga", fx, frauen,
                              chancen_hauptprognose(cv, fx, frauen, 82, 100), 100, speicher = speicher)

  # Nur die Frauen-Liga sendet ein eigenes Tormodell.
  cv$leagueSimulatorRust <- function(..., toreSlope = NULL) {
    if (is.null(toreSlope)) stop("Server weg")
    sim(..., toreSlope = toreSlope)
  }
  expect_message(neu <- cv$chancen_nachrechnen(Inf, speicher = speicher), "bundesliga.*Server weg")
  expect_identical(as.character(neu), "frauen_bundesliga")

  cv$leagueSimulatorRust <- sim
  expect_identical(as.character(suppressMessages(cv$chancen_nachrechnen(Inf, speicher = speicher))), "bundesliga")
})

test_that("eine Logzeile nennt gerechnete und fehlende Punkte, die Einzellaeufe schweigen", {
  u <- chancen_umgebung()
  u$lauf(chancen_spiele(3))
  sim <- u$cv$leagueSimulatorRust
  u$cv$leagueSimulatorRust <- function(...) {
    message("Simulating with Rust")
    sim(...)
  }
  meldungen <- capture_messages(u$cv$chancen_nachrechnen(Inf, speicher = u$speicher))
  expect_length(meldungen, 1L)
  expect_match(meldungen, "Chancen-Verlauf: 6 Punkte gerechnet, 0 fehlen noch", fixed = TRUE)
})

test_that("Punkte, die es nach einer Korrektur nicht mehr gibt, bleiben nicht im Speicher", {
  u <- chancen_umgebung()
  for (tore in 1:5) {
    u$lauf(chancen_ergebnis(chancen_spiele(2), 1, tore, 0))
    u$rechnen()
  }
  expect_length(u$speicher$punkte$bundesliga, length(u$daten()$stichtage))
})

test_that("erneutes Laden des Moduls leert den Speicher nicht", {
  # Der Loop sourct seine Module bei jedem Aufruf neu, und der Tageslauf soll
  # die Punkte des Fruehlaufs weiterverwenden.
  env <- source_module("chancen_verlauf")
  vorher <- env$.chancen_speicher
  expect_true(is.environment(vorher))
  source_module("chancen_verlauf", envir = env)
  expect_identical(env$.chancen_speicher, vorher)
})

test_that("scheitert das Festhalten eines neuen Hauptlaufs, gibt es keine Daten statt veralteter", {
  u <- chancen_umgebung()
  u$lauf(chancen_spiele(2))
  expect_false(is.null(u$daten()))
  expect_error(u$cv$chancen_hauptlauf_merken("bundesliga", chancen_spiele(3), chancen_teams(),
                                             "keine Prognose", 100, speicher = u$speicher))
  expect_null(u$daten())
})

test_that("mit dem echten Simulator: gleicher Stand, gleicher Verlauf, letzter Punkt gleich dem Hauptlauf", {
  skip_if_no_rust(source_module("rust_integration"))
  fx <- chancen_spiele(3)
  teams <- chancen_teams(1034)
  einmal <- function() {
    u <- chancen_umgebung("zweite_frauen_bundesliga", teams, n = 1000)
    u$cv$leagueSimulatorRust <- source_module("rust_integration")$leagueSimulatorRust
    prognose <- suppressMessages(u$lauf(fx))
    u$rechnen()
    list(daten = u$daten(), zonen = u$cv$chancen_zonen("zweite_frauen_bundesliga", prognose))
  }
  a <- einmal()
  b <- einmal()
  expect_identical(a$daten, b$daten)
  expect_false(anyNA(unlist(cvr_reihen(a$daten))))
  for (t in a$daten$teams) {
    expect_equal(Reduce(`+`, t$verlauf), rep(1, 7), info = t$kuerzel)
    expect_identical(vapply(t$verlauf, function(r) r[[7]], numeric(1)), a$zonen[t$kuerzel, ])
  }
})

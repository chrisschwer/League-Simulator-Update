# Chancen-Verlauf der Regionalligen: Jeder Punkt haengt am Stand der
# gekoppelten Ligen am selben Stichtag. Alle Tests brauchen den Rust-Server;
# Einheit: chancen_verlauf.R (geladen in helper-chancen-rl.R).

test_that("Einheit ladbar", {
  expect_true(is.function(source_module("chancen_verlauf")$chancen_nachrechnen))
})

cvrl_staffeln <- c("rl_nord", "rl_nordost", "rl_west", "rl_suedwest", "rl_bayern")

# Der unveraenderte Verlauf, von mehreren Tests nur gelesen.
cvrl_gemerkt <- new.env()
cvrl_basis <- function() {
  if (is.null(cvrl_gemerkt$basis)) {
    u <- chancen_rl_umgebung()
    u$lauf(chancen_rl_stand())
    u$rechnen()
    cvrl_gemerkt$basis <- u
  }
  cvrl_gemerkt$basis
}

# Welche Punkte zweier Verlaeufe uebereinstimmen, je Stichtag.
cvrl_gleich <- function(a, b) mapply(function(x, y) isTRUE(all.equal(x, y, tolerance = 1e-12)), a, b)

test_that("der letzte Punkt ist die Zahl der Ligaseite, und nachgerechnet kaeme dieselbe heraus", {
  u <- chancen_rl_umgebung()
  u$lauf(chancen_rl_stand())
  erg <- u$ergebnisse()
  for (key in cvrl_staffeln) {
    p <- u$punkte(key)
    zonen <- p[[length(p)]]
    abstieg <- erg[[paste0(key, "_abstieg")]]
    expect_equal(unname(zonen[rownames(abstieg), "Abstieg"]), abstieg$Abstieg, tolerance = 1e-9,
                 info = key)
    # Den Hauptlauf vergessen und als historischen Punkt rechnen.
    schluessel <- u$speicher$haupt[[key]]$schluessel
    u$speicher$punkte[[key]][[schluessel[length(schluessel)]]] <- NULL
  }
  u$rechnen()
  for (key in cvrl_staffeln) {
    p <- u$punkte(key)
    expect_equal(p[[length(p)]], u$speicher$haupt[[key]]$zonen, tolerance = 1e-12, info = key)
  }
})

test_that("jeder Stichtag jeder Staffel hat einen Punkt mit Zeilensumme 1", {
  u <- cvrl_basis()
  for (key in cvrl_staffeln) {
    p <- u$punkte(key)
    expect_length(p, 5L)
    for (m in p) expect_equal(unname(rowSums(m)), rep(1, 18), tolerance = 1e-9, info = key)
  }
  expect_identical(colnames(u$punkte("rl_nord")[[1]]), c("Aufstiegsspiele", "Mittelfeld", "Abstieg"))
  expect_identical(colnames(u$punkte("rl_west")[[1]]), c("Aufstieg", "Mittelfeld", "Abstieg"))
  expect_identical(colnames(u$punkte("rl_bayern")[[1]]),
                   c("Aufstiegsspiele", "Mittelfeld", "Relegation", "Abstieg"))
})

test_that("ein Ergebnis der 3. Liga veraendert nur Punkte ab seinem Tag", {
  basis <- cvrl_basis()
  # Spiel 11 der 3. Liga (zehn Spiele je Runde): Samstag, 29.08.; Stichtage: Start, 22., 23., 29., 30.08.
  stand <- chancen_rl_stand()
  stand$dritte_liga <- chancen_ergebnis(stand$dritte_liga, 11, 9, 0)
  geaendert <- chancen_rl_umgebung()
  geaendert$lauf(stand)
  geaendert$rechnen()
  # Nordost zaehlt jeden Drittliga-Absteiger der Region als eigenen Platz.
  expect_identical(unname(cvrl_gleich(basis$punkte("rl_nordost"), geaendert$punkte("rl_nordost"))),
                   c(TRUE, TRUE, TRUE, FALSE, FALSE))
})

test_that("an Bayern haengt Nord, aber keine andere Staffel; Bayern nicht an Nord", {
  basis <- cvrl_basis()
  vergleich <- function(geaendert_key) {
    stand <- chancen_rl_stand()
    stand[[geaendert_key]] <- chancen_ergebnis(stand[[geaendert_key]], 1, 9, 0)
    u <- chancen_rl_umgebung()
    u$lauf(stand)
    u$rechnen()
    names(Filter(isFALSE, vapply(stats::setNames(cvrl_staffeln, cvrl_staffeln), function(key) {
      all(cvrl_gleich(basis$punkte(key), u$punkte(key)))
    }, logical(1))))
  }
  expect_setequal(vergleich("rl_bayern"), c("rl_bayern", "rl_nord"))
  expect_identical(vergleich("rl_nord"), "rl_nord")
})

test_that("jeder Spielstand wird nur einmal simuliert, auch wenn ihn mehrere Staffeln brauchen", {
  u <- chancen_rl_umgebung()
  u$lauf(chancen_rl_stand())
  u$rechnen()
  # Je Liga Start und drei aeltere Stichtage; der letzte ist der Hauptlauf.
  expect_identical(as.integer(u$laeufe()), rep(4L, 7L))
  u$rechnen()
  expect_identical(sum(u$laeufe()), 28L)
})

test_that("ein neuer Spieltag raeumt ueberholte Zwischenergebnisse weg und behaelt die gueltigen", {
  u <- chancen_rl_umgebung()
  u$lauf(chancen_rl_stand())
  u$rechnen()
  stand <- chancen_rl_stand()
  for (key in names(stand)) stand[[key]] <- chancen_ergebnis(stand[[key]], 1, 9, 0)
  u$lauf(stand)
  u$rechnen()
  for (key in c("zweite_bundesliga", "dritte_liga", "rl_bayern")) {
    expect_true(all(names(u$speicher$laeufe[[key]]) %in% u$speicher$haupt[[key]]$eigen), info = key)
  }
  # Der Start ist unveraendert: Nur die drei aelteren Spieltage kosten Laeufe.
  expect_identical(as.integer(u$laeufe()), rep(3L, 7L))
  expect_lte(length(u$speicher$duelle), 5L)
})

test_that("spielt nur die 3. Liga weiter, kommen ihre Spieltage als Punkte dazu und die frueheren bleiben", {
  u <- chancen_rl_umgebung()
  u$lauf(chancen_rl_stand())
  u$rechnen()
  alt <- u$punkte("rl_nordost")
  stand <- chancen_rl_stand()
  stand$dritte_liga <- chancen_spiele(3, chancen_rl_ligateams(u$teams, "dritte_liga"))
  u$lauf(stand)
  neu <- u$punkte("rl_nordost")
  # Die Linie reicht bis zum letzten Spiel mit Einfluss, nicht nur bis zum
  # letzten eigenen; ihr Ende ist die Zahl der Ligaseite.
  expect_identical(names(neu), c(names(alt), "2026-09-05", "2026-09-06"))
  expect_true(all(cvrl_gleich(alt, neu[names(alt)])))
  abstieg <- u$ergebnisse()$rl_nordost_abstieg
  expect_equal(unname(neu[["2026-09-06"]][rownames(abstieg), "Abstieg"]), abstieg$Abstieg,
               tolerance = 1e-9)
  # Samstag fehlt noch. Er kostet nur den Lauf der 3. Liga; die Staffeln selbst
  # haben nicht gespielt.
  expect_null(neu[["2026-09-05"]])
  u$rechnen()
  expect_identical(names(u$laeufe()), "D")
  expect_identical(as.integer(u$laeufe()), 1L)
  expect_false(is.null(u$punkte("rl_nordost")[["2026-09-05"]]))
})

test_that("fehlt eine gekoppelte Liga, ruht nur der Verlauf der Regionalligen", {
  u <- chancen_rl_umgebung()
  u$lauf(chancen_rl_stand())
  u$speicher$haupt$dritte_liga <- NULL
  expect_message(neu <- u$cv$chancen_nachrechnen(Inf, speicher = u$speicher),
                 "rl_nord ruht: kein Hauptlauf von dritte_liga")
  expect_identical(as.character(neu), "zweite_bundesliga")
  p <- u$punkte("rl_nord")
  expect_false(is.null(p[[length(p)]]))
})

test_that("festgehalten wird jede Liga nach denen, an denen sie haengt", {
  cv <- source_module("chancen_verlauf")
  r <- cv$chancen_reihenfolge(c("rl_nord", "dritte_liga", "rl_bayern", "rl_west"), 2026)
  expect_setequal(r, c("rl_nord", "dritte_liga", "rl_bayern", "rl_west"))
  expect_identical(r[c(1, 4)], c("dritte_liga", "rl_nord"))
})

test_that("ein Nachholspieltag in Bayern erscheint bei Nord, bei den anderen Staffeln nicht", {
  u <- chancen_rl_umgebung()
  stand <- chancen_rl_stand()
  stand$rl_bayern <- chancen_spiele(3, chancen_rl_ligateams(u$teams, "rl_bayern"))
  u$lauf(stand)
  letzter <- vapply(stats::setNames(cvrl_staffeln, cvrl_staffeln),
                    function(key) utils::tail(names(u$punkte(key)), 1), character(1))
  expect_identical(unname(letzter[c("rl_nord", "rl_bayern")]), rep("2026-09-06", 2))
  expect_identical(unname(letzter[c("rl_nordost", "rl_west", "rl_suedwest")]), rep("2026-08-30", 3))
})

test_that("Tage vor dem ersten eigenen Spiel sind keine Punkte", {
  u <- chancen_rl_umgebung()
  stand <- chancen_rl_stand()
  stand$rl_west <- chancen_spiele(0, chancen_rl_ligateams(u$teams, "rl_west"))
  u$lauf(stand)
  expect_identical(names(u$punkte("rl_west")), "Start")
})

test_that("spielen nur noch andere Ligen, bleibt der Vergleich beim letzten eigenen Spieltag", {
  u <- chancen_rl_umgebung()
  stand <- chancen_rl_stand()
  stand$dritte_liga <- chancen_spiele(3, chancen_rl_ligateams(u$teams, "dritte_liga"))
  u$lauf(stand)
  entry <- chancen_entry(stand$rl_west, chancen_rl_ligateams(u$teams, "rl_west"))
  d <- u$cv$chancen_daten("rl_west", entry, Sys.time(), speicher = u$speicher)
  expect_identical(utils::tail(d$stichtage, 1), "2026-09-06")
  expect_identical(d$vergleich, "2026-08-23")
})

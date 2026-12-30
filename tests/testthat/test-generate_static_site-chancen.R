# Chancen-Seiten im Generator: Entstehung, Links und Dateibestand ueber Zyklen
# (dieselben Regeln wie beim ELO-Verlauf, Issue #289).

gsc_zyklus1 <- as.POSIXct("2026-10-09 12:00:00", tz = "Europe/Berlin")
gsc_zyklus2 <- as.POSIXct("2026-10-10 12:00:00", tz = "Europe/Berlin")

gsc_daten <- function(key = "bundesliga") {
  u <- chancen_umgebung(key)
  u$lauf(chancen_spiele(2))
  u$rechnen()
  u$daten()
}

gsc_zyklus <- function(out, chancen, now = gsc_zyklus1, gen = source_module("generate_static_site"),
                       ergebnisse = ergebnisse_aus_env(make_data_env())) {
  suppressMessages(gen$generate_static_site(
    ergebnisse = ergebnisse, output_dir = out, now = now, chancen = chancen
  ))
}
gsc_seite <- function(dir, name) html_lesen(file.path(dir, paste0(name, ".html")))
gsc_nav <- function(html) sub("(?s).*?(<nav aria-label=\"Ligen\">.*?</nav>).*", "\\1", html, perl = TRUE)
gsc_zeit <- function(html) sub('(?s).*<time id="generated" datetime="([^"]+)".*', "\\1", html, perl = TRUE)
gsc_beide <- function() list(bundesliga = gsc_daten(), zweite_bundesliga = gsc_daten("zweite_bundesliga"))

gsc_schreibfehler <- function(slug) {
  gen <- source_module("generate_static_site")
  original <- gen$render_chancen_page
  gen$render_chancen_page <- function(view, ...) {
    if (identical(view$slug, slug)) stop("Platte voll")
    original(view, ...)
  }
  gen
}

test_that("je Liga mit Daten entsteht eine Seite, verlinkt im Prognoseabschnitt der Ligaseite", {
  out <- withr::local_tempdir()
  pfade <- gsc_zyklus(out, gsc_beide())
  expect_true(all(c("bundesliga-chancen.html", "2-bundesliga-chancen.html") %in% basename(pfade)))
  expect_false(file.exists(file.path(out, "3-liga-chancen.html")))

  prognose <- sub('(?s).*(<section id="prognose">.*?</section>).*', "\\1", gsc_seite(out, "index"), perl = TRUE)
  expect_match(prognose, 'href="bundesliga-chancen.html"', fixed = TRUE)
  expect_match(gsc_seite(out, "2-bundesliga"), 'href="2-bundesliga-chancen.html"', fixed = TRUE)
  expect_false(grepl("-chancen.html", gsc_seite(out, "3-liga"), fixed = TRUE))
})

test_that("ohne Daten entsteht keine Seite und kein Link", {
  out <- withr::local_tempdir()
  gsc_zyklus(out, NULL)
  expect_length(list.files(out, pattern = "chancen"), 0L)
  expect_false(grepl("-chancen.html", gsc_seite(out, "index"), fixed = TRUE))
})

test_that("die Hauptnavigation waechst nicht; auf Chancen-Seiten fuehrt sie zu den Chancen-Seiten", {
  out <- withr::local_tempdir()
  gsc_zyklus(out, gsc_beide())
  expect_false(grepl("-chancen.html", gsc_nav(gsc_seite(out, "index")), fixed = TRUE))
  nav <- gsc_nav(gsc_seite(out, "bundesliga-chancen"))
  expect_match(nav, 'aria-current="page" href="bundesliga-chancen.html">Bundesliga</a>', fixed = TRUE)
  expect_match(nav, '<a href="2-bundesliga-chancen.html">2. Bundesliga</a>', fixed = TRUE)
  expect_match(nav, '<a href="3-liga.html">3. Liga</a>', fixed = TRUE)
})

test_that("fehlen einer Liga die Daten, bleibt ihre alte Seite stehen, verlinkt und mit altem Zeitstempel", {
  out <- withr::local_tempdir()
  gsc_zyklus(out, list(bundesliga = gsc_daten()))
  alt <- gsc_seite(out, "bundesliga-chancen")
  gsc_zyklus(out, list(zweite_bundesliga = gsc_daten("zweite_bundesliga")), now = gsc_zyklus2)

  neu <- gsc_seite(out, "bundesliga-chancen")
  expect_identical(gsc_zeit(neu), gsc_zeit(alt))
  expect_identical(chancen_json_lesen(neu), chancen_json_lesen(alt))
  expect_match(gsc_seite(out, "index"), 'href="bundesliga-chancen.html"', fixed = TRUE)
  # Nur die Navigation ist aktuell und kennt die spaeter entstandene Seite.
  expect_match(gsc_nav(neu), 'href="2-bundesliga-chancen.html"', fixed = TRUE)
})

test_that("scheitert eine Seite, entsteht die uebrige Site; ohne alte Datei gibt es keinen Link", {
  out <- withr::local_tempdir()
  expect_warning(gsc_zyklus(out, gsc_beide(), gen = gsc_schreibfehler("index")),
                 "Chancen-Seite bundesliga nicht geschrieben: Platte voll")
  expect_false(file.exists(file.path(out, "bundesliga-chancen.html")))
  expect_true(file.exists(file.path(out, "methodik.html")))
  for (s in c("index", "2-bundesliga-chancen")) {
    expect_false(grepl('href="bundesliga-chancen.html"', gsc_seite(out, s), fixed = TRUE), info = s)
  }
})

test_that("scheitert eine Seite bei vorhandener Datei, bleibt die alte stehen und verlinkt", {
  out <- withr::local_tempdir()
  gsc_zyklus(out, gsc_beide())
  alt <- gsc_seite(out, "bundesliga-chancen")
  expect_warning(gsc_zyklus(out, gsc_beide(), now = gsc_zyklus2, gen = gsc_schreibfehler("index")),
                 "Chancen-Seite bundesliga nicht geschrieben")
  expect_identical(gsc_seite(out, "bundesliga-chancen"), alt)
  expect_match(gsc_seite(out, "index"), 'href="bundesliga-chancen.html"', fixed = TRUE)
})

test_that("Chancen-Seiten von Ligen ausserhalb der Registry werden geloescht, fremde Dateien nicht", {
  out <- withr::local_tempdir()
  gsc_zyklus(out, gsc_beide())
  file.copy(file.path(out, "bundesliga-chancen.html"), file.path(out, "alte-liga-chancen.html"))
  writeLines("<p>Handgeschrieben</p>", file.path(out, "notizen-chancen.html"))

  gen <- source_module("generate_static_site")
  expect_identical(gen$.generierte_seitenart(file.path(out, "bundesliga-chancen.html")), "chancen")
  expect_message(gen$.registryfremde_seiten_loeschen(out), "alte-liga-chancen.html")
  expect_false(file.exists(file.path(out, "alte-liga-chancen.html")))
  expect_true(all(file.exists(file.path(out, c("bundesliga-chancen.html", "2-bundesliga-chancen.html",
                                                "notizen-chancen.html")))))
})

test_that("chancen_seiten_schreiben erneuert nur Chancen-Seiten", {
  out <- withr::local_tempdir()
  gsc_zyklus(out, gsc_beide())
  andere <- setdiff(list.files(out, pattern = "\\.html$"), "bundesliga-chancen.html")
  vorher <- lapply(file.path(out, andere), html_lesen)

  gen <- source_module("generate_static_site")
  daten <- gsc_daten()
  daten$teams[[1]]$name <- "Neuer Name"
  pfade <- suppressMessages(gen$chancen_seiten_schreiben(list(bundesliga = daten), out, now = gsc_zyklus1))
  expect_identical(basename(pfade), "bundesliga-chancen.html")
  expect_match(gsc_seite(out, "bundesliga-chancen"), "Neuer Name", fixed = TRUE)
  expect_identical(lapply(file.path(out, andere), html_lesen), vorher)
})

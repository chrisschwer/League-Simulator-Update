# Client-JS der Chancen-Seiten: assets/chancen.js schaltet nur Klassen und den
# Dialog; gezeichnet ist alles schon. Runner-Szenario "chancen" (js-runner.mjs).

cjs_seite <- function(envir = parent.frame()) {
  gen <- source_module("generate_static_site")
  zonen <- c("Meister", "Mittelfeld", "Abstieg")
  verein <- function(id, top) {
    list(id = id, kuerzel = paste0("V", id), name = paste("Verein", id), top = top,
         verlauf = list(Meister = c(.1, .1, .1), Mittelfeld = c(.6, .6, .6), Abstieg = c(.3, .3, .3)))
  }
  daten <- list(version = 1L, liga = "Bundesliga", saison = "2026/27", stand = "2026-12-30T11:00:00+01:00",
                zonen = zonen, stichtage = c(NA, "2026-08-22", "2026-08-29"),
                vergleich = "2026-08-22",
                teams = list(verein(101, c("Mittelfeld", "Abstieg")), verein(102, "Meister")))
  dir <- withr::local_tempdir(.local_envir = envir)
  pfad <- gen$render_chancen_page(unclass(gen$league_views())$bundesliga, daten, dir)
  js_assets_einbetten(html_lesen(pfad), dir)
}
cjs_schritt <- function(art, ...) list(art = art, ...)
cjs_lauf <- function(...) js_szenario(cjs_seite(), "chancen", list(schritte = list(...)))
cjs_klein <- function(s) vapply(s$klein, function(z) paste(unlist(z), collapse = ","), "")

test_that("das Skript besteht die Syntaxpruefung und schaltet die Bedienung frei", {
  skip_ohne_js()
  html <- gsub('(?s)<script type="application/json".*?</script>', "", cjs_seite(), perl = TRUE)
  expect_true(all(js_syntax_status(js_skripte_aus_html(html)) == 0L))
  r <- cjs_lauf()
  expect_length(r$fehler, 0)
  expect_true(all(unlist(r$bedienbar)))
  expect_identical(unname(cjs_klein(r$vorher)), c("", ""))
})

test_that("Klick in der Legende stellt eine Zone bei allen Vereinen fest, wechselt und loest", {
  skip_ohne_js()
  s <- cjs_lauf(cjs_schritt("legende", zone = "Abstieg"), cjs_schritt("legende", zone = "Meister"),
                cjs_schritt("legende", zone = "Meister"))$schritte
  expect_identical(unname(cjs_klein(s[[1]])), c("Abstieg", "Abstieg"))   # bei 102 nur Nebenlinie
  expect_identical(unlist(s[[1]]$gedrueckt), "Abstieg")
  expect_identical(unname(cjs_klein(s[[2]])), c("Meister", "Meister"))
  expect_identical(unlist(s[[2]]$gedrueckt), "Meister")
  expect_identical(unname(cjs_klein(s[[3]])), c("", ""))
  expect_length(s[[3]]$gedrueckt, 0)
})

test_that("Ueberfahren der Legende wirkt voruebergehend und loest die Feststellung nicht", {
  skip_ohne_js()
  s <- cjs_lauf(cjs_schritt("legende", zone = "Abstieg"), cjs_schritt("legende_rein", zone = "Meister"),
                cjs_schritt("legende_raus", zone = "Meister"))$schritte
  expect_identical(unname(cjs_klein(s[[2]])), c("Meister", "Meister"))
  expect_identical(unlist(s[[2]]$gedrueckt), "Abstieg")
  expect_identical(unname(cjs_klein(s[[3]])), c("Abstieg", "Abstieg"))
})

test_that("nach dem Loesen per Klick bleibt nichts haengen, obwohl der Zeiger noch auf dem Knopf steht", {
  skip_ohne_js()
  s <- cjs_lauf(cjs_schritt("legende_rein", zone = "Abstieg"), cjs_schritt("legende", zone = "Abstieg"),
                cjs_schritt("legende", zone = "Abstieg"))$schritte
  expect_identical(unname(cjs_klein(s[[2]])), c("Abstieg", "Abstieg"))
  expect_identical(unname(cjs_klein(s[[3]])), c("", ""))
})

test_that("Ueberfahren einer Zeile wirkt nur im eigenen Verein und faellt auf die Feststellung zurueck", {
  skip_ohne_js()
  s <- cjs_lauf(cjs_schritt("zeile_rein", id = 101, zone = "Mittelfeld"), cjs_schritt("verein_raus", id = 101),
                cjs_schritt("legende", zone = "Abstieg"), cjs_schritt("zeile_rein", id = 101, zone = "Mittelfeld"),
                cjs_schritt("verein_raus", id = 101))$schritte
  expect_identical(unname(cjs_klein(s[[1]])), c("Mittelfeld", ""))
  expect_identical(unname(cjs_klein(s[[2]])), c("", ""))
  expect_identical(unname(cjs_klein(s[[4]])), c("Mittelfeld", "Abstieg"))
  expect_identical(unname(cjs_klein(s[[5]])), c("Abstieg", "Abstieg"))
})

test_that("Knopf, Grafik und Vereinsname oeffnen die Grossansicht; Schliessen gibt den Fokus zurueck", {
  skip_ohne_js()
  s <- cjs_lauf(cjs_schritt("oeffnen", id = 101), cjs_schritt("schliessen", id = 101),
                cjs_schritt("grafik", id = 102), cjs_schritt("daneben", id = 102),
                cjs_schritt("name", id = 101))$schritte
  expect_identical(lapply(s, function(x) unlist(x$offen)), list("101", NULL, "102", NULL, "101"))
  expect_identical(s[[2]]$fokus, "cgross")
  expect_identical(s[[4]]$fokus, "cgross")
})

test_that("in der Grossansicht hebt eine Zeile ihre Linie hervor, unabhaengig von der Liste", {
  skip_ohne_js()
  s <- cjs_lauf(cjs_schritt("oeffnen", id = 101), cjs_schritt("dialogzeile_rein", id = 101, zone = "Meister"))$schritte
  expect_identical(unlist(s[[2]]$dialog[["101"]]), "Meister")
  expect_identical(unname(cjs_klein(s[[2]])), c("", ""))
})

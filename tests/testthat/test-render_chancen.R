# Die Chancen-Seite einer Liga: Inline-SVG aus R, ohne JavaScript nutzbar, und
# der eingebettete Datenblock, den ein iPhone-Widget liest.

rc_zonen <- c("Meister", "Mittelfeld", "Relegation", "Abstieg")

# Zwei Vereine, drei Stichtage in ungleichem Abstand, eine Luecke.
rc_daten <- function(name = "Verein A") {
  list(
    version = 1L, liga = "Bundesliga", saison = "2026/27", stand = "2026-12-30T11:00:00+01:00",
    zonen = rc_zonen, stichtage = c(NA, "2026-08-22", "2026-08-29", "2026-09-12"),
    teams = list(
      list(id = 101, kuerzel = "AAA", name = name, top = c("Abstieg", "Mittelfeld", "Relegation"),
           verlauf = list(Meister = c(0, 0, 0, 0), Mittelfeld = c(.5, .5, .5, .3),
                          Relegation = c(.2, .25, .3, .2), Abstieg = c(.3, .25, .2, .5))),
      list(id = 102, kuerzel = "BBB", name = "Verein B", top = "Meister",
           verlauf = list(Meister = c(NA, .9, NA, .996), Mittelfeld = c(NA, .1, NA, .004),
                          Relegation = c(NA, 0, NA, 0), Abstieg = c(NA, 0, NA, 0)))
    )
  )
}

rc_vor_saison <- function() {
  d <- rc_daten()
  d$stichtage <- NA_character_
  d$teams <- lapply(d$teams, function(t) {
    t$verlauf <- lapply(t$verlauf, function(r) r[[2]])
    t
  })
  d
}

rc_seite <- function(daten, key = "bundesliga") {
  gen <- source_module("generate_static_site")
  out <- withr::local_tempdir()
  pfad <- gen$render_chancen_page(unclass(gen$league_views())[[key]], daten, out,
                                  now = as.POSIXct("2026-12-30 11:00:00", tz = "Europe/Berlin"))
  expect_identical(basename(pfad), paste0(unclass(gen$league_views())[[key]]$chancen_slug, ".html"))
  html_lesen(pfad)
}

# Der Block eines Vereins und darin die Zeile einer Zone.
rc_verein <- function(html, id) {
  teile <- strsplit(html, '<div class="chancen-verein" data-id="', fixed = TRUE)[[1]][-1]
  teil <- teile[startsWith(teile, paste0(id, '"'))]
  expect_length(teil, 1L)
  sub("(?s)</section>.*", "", teil, perl = TRUE)
}
rc_zeile <- function(block, zone) {
  treffer <- regmatches(block, gregexpr(paste0('(?s)<li data-zone="', zone, '">.*?</li>'), block, perl = TRUE))[[1]]
  expect_length(treffer, 1L)
  treffer
}
rc_pfad <- function(zeile) sub('(?s).*<path class="spark-linie" d="([^"]*)".*', "\\1", zeile, perl = TRUE)
rc_x <- function(pfad) as.numeric(sub(" .*", "", strsplit(sub("^M", "", pfad), "[ML]")[[1]]))
rc_y <- function(pfad) as.numeric(sub("h0$", "", sub("^[^ ]* ", "", strsplit(sub("^M", "", pfad), "[ML]")[[1]])))

test_that("je Verein ein Block in Tabellenreihenfolge, oben die Spitzenzonen, der Rest ausklappbar", {
  html <- rc_seite(rc_daten())
  expect_lt(regexpr('data-id="101"', html, fixed = TRUE), regexpr('data-id="102"', html, fixed = TRUE))
  block <- rc_verein(html, 101)
  expect_match(block, "<h3>Verein A</h3>", fixed = TRUE)
  teile <- strsplit(block, "<details>", fixed = TRUE)[[1]]
  expect_length(teile, 2L)
  zonen <- function(x) {
    gsub('data-zone="|"', "", regmatches(x, gregexpr('data-zone="[^"]*"', x))[[1]])
  }
  expect_identical(zonen(teile[1]), c("Abstieg", "Mittelfeld", "Relegation"))
  expect_identical(zonen(teile[2]), "Meister")
  # Verein B: nur eine Zone ueber der Schwelle, der Rest in Anzeigereihenfolge.
  teile <- strsplit(rc_verein(html, 102), "<details>", fixed = TRUE)[[1]]
  expect_identical(zonen(teile[1]), "Meister")
  expect_identical(zonen(teile[2]), c("Mittelfeld", "Relegation", "Abstieg"))
})

test_that("eine Zeile nennt Zone, heutigen Wert, Veraenderung und Spanne", {
  zeile <- rc_zeile(rc_verein(rc_seite(rc_daten()), 101), "Abstieg")
  expect_match(zeile, '<span class="zname">Abstieg</span>', fixed = TRUE)
  expect_match(zeile, '<span class="zwert">50 %</span>', fixed = TRUE)
  expect_match(zeile, '<span class="zdelta">+30,0</span>', fixed = TRUE)
  expect_match(zeile, '<span class="zspanne">20 % bis 50 %</span>', fixed = TRUE)
})

test_that("fehlt der vorletzte Punkt noch, steht keine erfundene Veraenderung da", {
  zeile <- rc_zeile(rc_verein(rc_seite(rc_daten()), 102), "Meister")
  expect_match(zeile, '<span class="zdelta">–</span>', fixed = TRUE)
  # Fast sicher ist nicht sicher.
  expect_match(zeile, '<span class="zwert">&gt;99 %</span>', fixed = TRUE)
  expect_match(rc_zeile(rc_verein(rc_seite(rc_daten()), 102), "Mittelfeld"),
               '<span class="zwert">&lt;1 %</span>', fixed = TRUE)
})

test_that("alle Sparklines teilen die Skala 0 bis 100 Prozent und die Datumsachse", {
  d <- rc_daten()
  d$teams[[1]]$verlauf$Meister <- c(0, 0, 1, .5)
  block <- rc_verein(rc_seite(d), 101)
  y <- rc_y(rc_pfad(rc_zeile(block, "Meister")))
  expect_identical(y[1], y[2])
  expect_gt(y[2], y[3])                          # 100 % liegt oben
  expect_equal(y[4], (y[2] + y[3]) / 2, tolerance = .02)
  # Dieselbe Hoehe fuer denselben Wert in einer anderen Zeile.
  expect_equal(rc_y(rc_pfad(rc_zeile(block, "Mittelfeld")))[1], y[4])

  x <- rc_x(rc_pfad(rc_zeile(block, "Meister")))
  expect_identical(x, rc_x(rc_pfad(rc_zeile(block, "Abstieg"))))
  expect_false(is.unsorted(x, strictly = TRUE))  # der Startpunkt liegt vor dem ersten Stichtag
  expect_equal((x[4] - x[3]) / (x[3] - x[2]), 2, tolerance = .05)   # 14 gegen 7 Tage
})

test_that("fehlende Punkte unterbrechen die Linie und werden nicht ueberbrueckt", {
  html <- rc_seite(rc_daten())
  expect_identical(lengths(gregexpr("M", rc_pfad(rc_zeile(rc_verein(html, 101), "Abstieg")))), 1L)
  luecke <- rc_pfad(rc_zeile(rc_verein(html, 102), "Meister"))
  expect_identical(lengths(gregexpr("M", luecke)), 2L)
  expect_false(grepl("L", luecke))
  expect_false(grepl("NA|NaN|Inf", luecke))
})

test_that("jedes SVG hat Endpunkt und Textalternative, keine Farbe und keine Flaeche im Markup", {
  html <- rc_seite(rc_daten())
  svgs <- regmatches(html, gregexpr("(?s)<svg.*?</svg>", html, perl = TRUE))[[1]]
  expect_length(svgs, 8L)
  expect_true(all(grepl('role="img"', svgs, fixed = TRUE)))
  expect_true(all(grepl('<circle class="spark-ende"', svgs, fixed = TRUE)))
  expect_false(any(grepl("fill=|stroke=|style=", svgs)))
  expect_match(rc_zeile(rc_verein(html, 101), "Abstieg"),
               'aria-label="Abstieg: Verlauf von 30 % auf 50 %, Minimum 20 %, Maximum 50 %"', fixed = TRUE)
})

test_that("Linie in --ink, Endpunkt in --akzent", {
  css <- paste(readLines(test_path("..", "..", "RCode", "site_assets", "site.css"), encoding = "UTF-8"),
               collapse = "\n")
  regel <- function(klasse) {
    treffer <- regmatches(css, regexpr(paste0("\\.", klasse, "\\{[^}]*\\}"), css))
    if (length(treffer)) treffer else ""
  }
  expect_match(regel("spark-linie"), "stroke:var(--ink)", fixed = TRUE)
  expect_match(regel("spark-linie"), "fill:none", fixed = TRUE)
  expect_match(regel("spark-ende"), "fill:var(--akzent)", fixed = TRUE)
})

test_that("Titel, Ueberschrift, Rueckweg und der Hinweis auf das heutige Modell", {
  html <- rc_seite(rc_daten())
  expect_match(html, "<title>30 Punkte · Saisonausgänge im Verlauf Bundesliga</title>", fixed = TRUE)
  expect_match(html, "Bundesliga 2026/27</h2>", fixed = TRUE)
  expect_match(html, '<p class="zurueck"><a href="index.html">← Prognose Bundesliga</a></p>', fixed = TRUE)
  expect_match(html, "Prognose des heutigen Modells zum damaligen Ergebnisstand", fixed = TRUE)
  expect_match(html, '<time id="generated" datetime="2026-12-30T10:00:00Z"', fixed = TRUE)
})

test_that("#chancen-daten steht vollstaendig im HTML und erfuellt das Schema", {
  j <- chancen_json_lesen(rc_seite(rc_daten()))
  expect_identical(names(j), c("version", "liga", "saison", "stand", "zonen", "stichtage", "teams"))
  expect_identical(j$version, 1L)
  expect_identical(j$stand, "2026-12-30T11:00:00+01:00")
  expect_identical(j$zonen, as.list(rc_zonen))
  expect_identical(j$stichtage, list(NULL, "2026-08-22", "2026-08-29", "2026-09-12"))
  expect_length(j$teams, 2L)
  a <- j$teams[[1]]
  expect_identical(names(a), c("id", "kuerzel", "name", "top", "verlauf"))
  expect_identical(a$id, 101L)
  expect_identical(names(a$verlauf), rc_zonen)
  expect_equal(a$verlauf$Abstieg, list(.3, .25, .2, .5))
  expect_equal(j$teams[[2]]$verlauf$Meister, list(NULL, .9, NULL, .996))
})

test_that("Wahrscheinlichkeiten stehen mit hoechstens vier Nachkommastellen im JSON", {
  d <- rc_daten()
  d$teams[[1]]$verlauf$Abstieg[4] <- 0.123456789
  expect_identical(chancen_json_lesen(rc_seite(d))$teams[[1]]$verlauf$Abstieg[[4]], 0.1235)
})

test_that("Arrays bleiben Arrays, auch mit nur einer Zone in top und nur einem Stichtag", {
  j <- chancen_json_lesen(rc_seite(rc_daten()))
  expect_identical(j$teams[[2]]$top, list("Meister"))

  j <- chancen_json_lesen(rc_seite(rc_vor_saison()))
  expect_identical(j$stichtage, list(NULL))
  expect_equal(j$teams[[1]]$verlauf$Abstieg, list(.25))
})

test_that("Sonderzeichen im Vereinsnamen zerbrechen weder JSON noch Seite", {
  boese <- 'A&B "</script><b>x'
  html <- rc_seite(rc_daten(name = boese))
  expect_identical(chancen_json_lesen(html)$teams[[1]]$name, boese)
  expect_false(grepl("</script><b>x", html, fixed = TRUE))
  expect_match(html, "<h3>A&amp;B", fixed = TRUE)
})

test_that("vor dem ersten Spiel steht ein Hinweis statt leerer Sparklines", {
  html <- rc_seite(rc_vor_saison())
  expect_match(html, "Die Saison hat noch nicht begonnen", fixed = TRUE)
  expect_false(grepl("<svg", html, fixed = TRUE))
  expect_false(grepl("Die Saison hat noch nicht begonnen", rc_seite(rc_daten()), fixed = TRUE))
})

test_that("die Seite braucht kein JavaScript und laedt nichts nach", {
  html <- rc_seite(rc_daten())
  expect_false(grepl("<script src=", html, fixed = TRUE))
  expect_false(grepl("fetch\\(|XMLHttpRequest", html))
})

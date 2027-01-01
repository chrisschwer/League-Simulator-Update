# Die Chancen-Seite einer Liga: Inline-SVG aus R, ohne JavaScript nutzbar, und
# der eingebettete Datenblock, den ein iPhone-Widget liest.

rc_zonen <- c("Meister", "Mittelfeld", "Relegation", "Abstieg")

# Zwei Vereine, drei Stichtage in ungleichem Abstand, eine Luecke.
rc_daten <- function(name = "Verein A") {
  list(
    version = 1L, liga = "Bundesliga", saison = "2026/27", stand = "2026-12-30T11:00:00+01:00",
    zonen = rc_zonen, stichtage = c(NA, "2026-08-22", "2026-08-29", "2026-09-12"),
    vergleich = "2026-08-29",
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
  d$stichtage <- d$vergleich <- NA_character_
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

# Der Block eines Vereins: ohne SVG und Grossansicht (rc_verein) oder nur eine
# seiner Grafiken (rc_grafik: klein, gross, hoch).
rc_block <- function(html, id) {
  teile <- strsplit(html, '<div class="chancen-verein" data-id="', fixed = TRUE)[[1]][-1]
  teil <- teile[startsWith(teile, paste0(id, '"'))]
  expect_length(teil, 1L)
  sub("(?s)</section>.*", "", teil, perl = TRUE)
}
rc_verein <- function(html, id) {
  gsub("(?s)<svg.*?</svg>|<dialog.*?</dialog>", "", rc_block(html, id), perl = TRUE)
}
rc_grafik <- function(html, id, mass = "klein") {
  block <- rc_block(html, id)
  svgs <- regmatches(block, gregexpr("(?s)<svg.*?</svg>", block, perl = TRUE))[[1]]
  treffer <- svgs[grepl(paste0('<svg class="cgrafik ', mass, '"'), svgs, fixed = TRUE)]
  expect_length(treffer, 1L)
  treffer
}
rc_zeile <- function(block, zone) {
  treffer <- regmatches(block, gregexpr(paste0('(?s)<li data-zone="', zone, '">.*?</li>'), block, perl = TRUE))[[1]]
  expect_length(treffer, 1L)
  treffer
}
# Die Gruppe einer Zone in einer Grafik und ihr Linienpfad.
rc_linie <- function(svg, zone) {
  treffer <- regmatches(svg, gregexpr(paste0('(?s)<g class="[^"]*" data-zone="', zone, '">.*?</g>'),
                                      svg, perl = TRUE))[[1]]
  expect_length(treffer, 1L)
  treffer
}
rc_pfad <- function(svg, zone) sub('(?s).*<path id="[^"]*" d="([^"]*)".*', "\\1", rc_linie(svg, zone), perl = TRUE)
rc_x <- function(pfad) as.numeric(sub(" .*", "", strsplit(sub("^M", "", pfad), "[ML]")[[1]]))
rc_y <- function(pfad) as.numeric(sub("h0$", "", sub("^[^ ]* ", "", strsplit(sub("^M", "", pfad), "[ML]")[[1]])))
rc_texte <- function(svg, klasse) {
  t <- regmatches(svg, gregexpr(paste0('<text class="', klasse, '"[^>]*>[^<]*</text>'), svg))[[1]]
  data.frame(text = sub(".*>([^<]*)</text>", "\\1", t),
             y = as.numeric(sub('.* y="([^"]*)".*', "\\1", t)), stringsAsFactors = FALSE)
}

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

test_that("alle Linien teilen die Skala 0 bis 100 Prozent und die Datumsachse", {
  d <- rc_daten()
  d$teams[[1]]$verlauf$Meister <- c(0, 0, 1, .5)
  html <- rc_seite(d)
  for (mass in c("klein", "gross", "hoch")) {
    svg <- rc_grafik(html, 101, mass)
    y <- rc_y(rc_pfad(svg, "Meister"))
    expect_identical(y[1], y[2])
    expect_gt(y[2], y[3])                          # 100 % liegt oben
    expect_equal(y[4], (y[2] + y[3]) / 2, tolerance = .02)
    expect_equal(rc_y(rc_pfad(svg, "Mittelfeld"))[1], y[4])

    x <- rc_x(rc_pfad(svg, "Meister"))
    expect_identical(x, rc_x(rc_pfad(svg, "Abstieg")))
    expect_false(is.unsorted(x, strictly = TRUE))  # der Startpunkt liegt vor dem ersten Stichtag
    expect_equal((x[4] - x[3]) / (x[3] - x[2]), 2, tolerance = .05)   # 14 gegen 7 Tage
  }
})

test_that("fehlende Punkte unterbrechen die Linie und werden nicht ueberbrueckt", {
  html <- rc_seite(rc_daten())
  expect_identical(lengths(gregexpr("M", rc_pfad(rc_grafik(html, 101), "Abstieg"))), 1L)
  luecke <- rc_pfad(rc_grafik(html, 102), "Meister")
  expect_identical(lengths(gregexpr("M", luecke)), 2L)
  expect_false(grepl("L", luecke))
  expect_false(grepl("NA|NaN|Inf", luecke))
})

test_that("drei Grafiken je Verein mit Textalternative, keine Farbe im Markup, eindeutige ids", {
  html <- rc_seite(rc_daten())
  svgs <- regmatches(html, gregexpr("(?s)<svg.*?</svg>", html, perl = TRUE))[[1]]
  expect_length(svgs, 6L)
  expect_true(all(grepl('role="img"', svgs, fixed = TRUE)))
  expect_false(any(grepl("fill=|stroke=|style=", svgs)))
  expect_match(rc_grafik(html, 101), 'aria-label="Verein A, Saisonstart bis 12.9.: Abstieg von 30 % auf 50 %',
               fixed = TRUE)
  expect_match(rc_grafik(html, 101), "Mittelfeld von 50 % auf 30 %", fixed = TRUE)
  ids <- regmatches(html, gregexpr(' id="[^"]*"', html))[[1]]
  expect_identical(anyDuplicated(ids), 0L)
})

test_that("klein: die Spitzenzonen farbig mit Kurznamen, der Rest als Nebenlinie ohne Namen", {
  svg <- rc_grafik(rc_seite(rc_daten()), 101)
  for (z in c("Abstieg", "Mittelfeld", "Relegation")) {
    expect_false(grepl("neben", rc_linie(svg, z), fixed = TRUE), info = z)
    expect_match(rc_linie(svg, z), 'class="ename"', fixed = TRUE)
  }
  expect_match(rc_linie(svg, "Meister"), '<g class="zone neben', fixed = TRUE)
  expect_false(grepl('class="ename"', rc_linie(svg, "Meister"), fixed = TRUE))
  # Der heutige Wert steht an jeder Linie bereit, auch an der Nebenlinie.
  expect_identical(rc_texte(rc_linie(svg, "Meister"), "ewert")$text, "0 %")
  # Nebenlinien zuerst: Sie liegen unter den farbigen.
  expect_lt(regexpr('data-zone="Meister"', svg), regexpr('data-zone="Abstieg"', svg))
})

test_that("Grossansicht: farbig ist, was je ein Prozent erreicht hat; alle Werte darunter", {
  html <- rc_seite(rc_daten())
  svg <- rc_grafik(html, 101, "gross")
  expect_match(rc_linie(svg, "Meister"), "neben", fixed = TRUE)
  b <- rc_grafik(html, 102, "gross")
  expect_false(grepl("neben", rc_linie(b, "Mittelfeld"), fixed = TRUE))
  expect_match(rc_linie(b, "Abstieg"), "neben", fixed = TRUE)
  dialog <- regmatches(rc_block(html, 101), regexpr("(?s)<dialog.*</dialog>", rc_block(html, 101), perl = TRUE))
  for (z in rc_zonen) expect_match(rc_zeile(dialog, z), '<span class="zwert">', fixed = TRUE)
  expect_identical(rc_texte(svg, "achse y")$text, paste(seq(0, 100, 10), "%"))
  expect_identical(rc_texte(rc_grafik(html, 101), "achse y")$text, c("0 %", "50 %", "100 %"))
})

test_that("die Zeitachse nennt Saisonstart, Monate und den letzten Stichtag", {
  d <- rc_daten()
  d$stichtage <- c(NA, "2026-08-22", "2026-10-10", "2026-12-20")
  svg <- rc_grafik(rc_seite(d), 101)
  expect_identical(rc_texte(svg, "achse x")$text, c("Saisonstart", "Okt", "Nov", "Dez", "20.12."))
  # Marken auch fuer Monate, deren Name keinen Platz hat (September).
  expect_identical(lengths(gregexpr('class="marke"', svg)), 4L)
})

test_that("Monatsnamen folgen nicht der Locale und gehen ueber den Jahreswechsel", {
  gen <- source_module("generate_static_site")
  m <- gen$.chancen_monate(c(NA, "2026-11-28", "2027-03-02"))
  expect_identical(m$name, c("Dez", "Jan", "Feb", "Mär"))
  expect_identical(format(m$tag), c("2026-12-01", "2027-01-01", "2027-02-01", "2027-03-01"))
})

test_that("mit nur einem gespielten Stichtag steht schon eine gueltige Grafik", {
  d <- rc_daten()
  d$stichtage <- d$stichtage[1:2]
  d$teams <- lapply(d$teams, function(t) {
    t$verlauf <- lapply(t$verlauf, function(r) c(.2, .4))
    t
  })
  svg <- rc_grafik(rc_seite(d), 101)
  expect_false(grepl("NA|NaN|Inf", svg))
  expect_length(rc_x(rc_pfad(svg, "Abstieg")), 2L)
  expect_identical(rc_texte(svg, "achse x")$text, c("Saisonstart", "22.8."))
})

test_that("dicht liegende Endnamen ueberlappen nicht und behalten ihre Reihenfolge", {
  d <- rc_daten()
  d$teams[[1]]$verlauf <- list(Meister = c(0, 0, 0, .97), Mittelfeld = c(.5, .5, .5, .004),
                               Relegation = c(.2, .2, .2, .012), Abstieg = c(.3, .3, .3, .014))
  html <- rc_seite(d)
  namen <- rc_texte(rc_grafik(html, 101), "ename")
  namen <- namen[order(namen$y), ]
  expect_identical(namen$text, c("Abstieg", "Relegation", "Mittelfeld"))
  expect_true(all(diff(namen$y) >= 10.9))
  gross <- rc_texte(rc_grafik(html, 101, "gross"), "ename")
  expect_true(all(diff(sort(gross$y)) >= 13.9))
})

test_that("jede Zone der zehn Ligen hat eine eigene Darstellung", {
  gen <- source_module("generate_static_site")
  views <- Filter(function(v) !is.null(v$chancen_slug), unclass(gen$league_views()))
  expect_length(views, 10L)
  for (key in names(views)) {
    v <- views[[key]]
    zonen <- function(p) setdiff(p$labels, c("Aufstieg gesamt", "Abstieg gesamt"))
    oben <- zonen(v$top)
    # Nord und Bayern: liga_ausgaenge() fasst beide Spalten zusammen.
    if (identical(oben, c("Meister", "Aufstieg"))) oben <- "Aufstiegsspiele"
    alle <- c(oben, "Mittelfeld", zonen(v$bottom))
    stile <- lapply(alle, gen$.chancen_stil, zonen = alle)
    expect_identical(anyDuplicated(vapply(stile, `[[`, "", "klasse")), 0L, info = key)
    expect_identical(anyDuplicated(vapply(stile, `[[`, "", "kurz")), 0L, info = key)
  }
  expect_error(gen$.chancen_stil("Kirmes", c("Kirmes", "Mittelfeld")), "Kirmes")
})

test_that("Relegation nach oben und nach unten sehen verschieden aus, beide gestrichelt", {
  gen <- source_module("generate_static_site")
  oben <- gen$.chancen_stil("Relegation", c("Aufstieg", "Relegation", "Mittelfeld", "Abstieg"))
  unten <- gen$.chancen_stil("Relegation", rc_zonen)
  expect_false(identical(oben$klasse, unten$klasse))
  expect_match(oben$klasse, "strich", fixed = TRUE)
  expect_match(unten$klasse, "strich", fixed = TRUE)
  expect_false(grepl("strich", gen$.chancen_stil("Abstieg", rc_zonen)$klasse))
})

test_that("jede Farbklasse ist im Stylesheet hell und dunkel belegt", {
  css <- paste(readLines(test_path("..", "..", "RCode", "site_assets", "site.css"), encoding = "UTF-8"),
               collapse = "\n")
  gen <- source_module("generate_static_site")
  farben <- unique(c(vapply(gen$.CHANCEN_STIL, `[[`, "", "farbe"), "relauf", "kontur", "neben"))
  for (f in farben) {
    expect_identical(lengths(regmatches(css, gregexpr(paste0("--z-", f, ":#"), css, fixed = TRUE))), 2L, info = f)
  }
  for (f in setdiff(farben, c("kontur", "neben"))) {
    expect_match(css, paste0(".z-", f, "{--z:var(--z-", f, ")}"), fixed = TRUE)
  }
})

test_that("die Legende nennt alle Zonen in Anzeigereihenfolge, ohne Skript wirkungslos", {
  html <- rc_seite(rc_daten())
  leg <- regmatches(html, regexpr('(?s)<div class="chancen-legende".*?</div>', html, perl = TRUE))
  knoepfe <- regmatches(leg, gregexpr("<button[^>]*>", leg))[[1]]
  expect_identical(sub('.*data-zone="([^"]*)".*', "\\1", knoepfe), rc_zonen)
  expect_true(all(grepl('aria-pressed="false" disabled', knoepfe, fixed = TRUE)))
  expect_false(grepl("chancen-legende", rc_seite(rc_vor_saison()), fixed = TRUE))
})

test_that("Titel, Ueberschrift, Rueckweg und der Hinweis auf das heutige Modell", {
  html <- rc_seite(rc_daten())
  expect_match(html, "<title>30 Punkte · Saisonausgänge im Verlauf Bundesliga</title>", fixed = TRUE)
  expect_match(html, "Bundesliga 2026/27</h2>", fixed = TRUE)
  expect_match(html, '<p class="zurueck"><a href="index.html">← Prognose Bundesliga</a></p>', fixed = TRUE)
  expect_match(html, "mit dem heutigen Modell nachgerechnet", fixed = TRUE)
  expect_match(html, '<time id="generated" datetime="2026-12-30T10:00:00Z"', fixed = TRUE)
})

test_that("#chancen-daten steht vollstaendig im HTML und erfuellt das Schema", {
  j <- chancen_json_lesen(rc_seite(rc_daten()))
  expect_identical(names(j), c("version", "liga", "saison", "stand", "zonen", "stichtage", "vergleich",
                                 "teams"))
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

test_that("Grafik und Werte stehen ohne Skript da, die Bedienung bleibt dann verborgen", {
  html <- rc_seite(rc_daten())
  expect_identical(regmatches(html, gregexpr('<script src="[^"]*"', html))[[1]], '<script src="assets/chancen.js"')
  expect_false(grepl("fetch\\(|XMLHttpRequest", html))
  expect_match(html, '<p class="sectionlead" id="chancen-hinweis" hidden>', fixed = TRUE)
  expect_identical(lengths(gregexpr('<button type="button" class="cgross" hidden', html, fixed = TRUE)), 2L)
  expect_false(grepl("<dialog[^>]* open", html))
  expect_false(grepl("chancen.js", rc_seite(rc_vor_saison()), fixed = TRUE))
})

test_that("die Aufstiegsspiele sind gestrichelt, denn sie fuehren in weitere Spiele", {
  gen <- source_module("generate_static_site")
  stil <- gen$.chancen_stil("Aufstiegsspiele", c("Aufstiegsspiele", "Mittelfeld", "Abstieg"))
  expect_match(stil$klasse, "strich", fixed = TRUE)
})

test_that("nur Regionalligen erklaeren, dass die Abstiegsgefahr an der 3. Liga haengt", {
  gen <- source_module("generate_static_site")
  u <- chancen_umgebung()
  u$lauf(chancen_spiele(2))
  out <- withr::local_tempdir()
  for (key in c("bundesliga", "rl_west")) {
    pfad <- gen$render_chancen_page(unclass(gen$league_views())[[key]], u$daten(), out)
    expect_identical(grepl("wie viele Drittligisten", html_lesen(pfad), fixed = TRUE), key == "rl_west", info = key)
  }
})

test_that("die Veraenderung rechnet gegen den Vergleichstag, nicht gegen den vorigen Punkt", {
  d <- rc_daten()
  d$vergleich <- "2026-08-22"
  html <- rc_seite(d)
  expect_match(rc_zeile(rc_verein(html, 101), "Abstieg"), '<span class="zdelta">+25,0</span>', fixed = TRUE)
  expect_match(html, "dem Stand vom 22.08., vor dem letzten abgeschlossenen Spieltag.", fixed = TRUE)
  # Am ersten Spieltag: gegen die Prognose vor der Saison.
  d$vergleich <- NA_character_
  html <- rc_seite(d)
  expect_match(rc_zeile(rc_verein(html, 101), "Abstieg"), '<span class="zdelta">+20,0</span>', fixed = TRUE)
  expect_match(html, "gegenüber der Prognose vor dem ersten Spiel.", fixed = TRUE)
})

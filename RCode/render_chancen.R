# Chancen-Seite je Liga: Saisonausgaenge im Verlauf, je Verein eine Grafik mit
# einer Linie je Zone. Gezeichnet wird alles hier; assets/chancen.js schaltet nur
# Klassen (Hervorheben) und die Grossansicht. Daten: chancen_daten()
# (chancen_verlauf.R). Wird von generate_static_site.R geladen und nutzt dessen
# Seitengeruest.

.CHANCEN_LEAD <- paste0(
  "Wie sich die Aussichten jedes Vereins seit Saisonstart entwickelt haben. Ganz links ",
  "steht die Prognose vor dem ersten Spiel, ganz rechts die aktuelle. Farbig sind die bis ",
  "zu drei derzeit wahrscheinlichsten Saisonausgänge; gestrichelte Linien führen in ",
  "weitere Spiele, also Relegation, Qualifikation oder Aufstiegsspiele. Frühere Werte sind mit dem heutigen ",
  "Modell nachgerechnet und können von dem abweichen, was damals hier stand."
)
# Wogegen die Spalte "zuletzt" rechnet.
.chancen_lead_vergleich <- function(vergleich) {
  paste0(" Die Veränderung („zuletzt“) gilt in Prozentpunkten gegenüber ", if (is.na(vergleich)) {
    "der Prognose vor dem ersten Spiel."
  } else {
    paste0("dem Stand vom ", format(as.Date(vergleich), "%d.%m."),
           ", vor dem letzten abgeschlossenen Spieltag.")
  })
}
# Nur auf den Seiten der Regionalligen.
.CHANCEN_LEAD_RL <- paste0(
  " Die Abstiegsgefahr hängt auch davon ab, wie viele Drittligisten in diese Staffel ",
  "absteigen; sie kann sich deshalb ohne eigenes Spiel ändern. Die Linien laufen daher ",
  "bis zum letzten Spieltag aller Ligen, die Einfluss haben."
)
.CHANCEN_HINWEIS <- paste0(
  "Ein Klick auf einen Ausgang in der Legende hebt ihn bei allen Vereinen hervor, ein ",
  "Klick auf einen Verein öffnet die große Ansicht."
)

# Masse der drei Groessen in Einheiten der viewBox: Breite, Hoehe, Raender,
# Schriftgroesse (wie in site.css), Zeilenabstand der Endnamen, Hilfslinien.
.CHANCEN_MASSE <- list(
  klein = list(b = 380, h = 130, l = 32, r = 70, o = 8, u = 18, schrift = 9.5, abstand = 11,
               raster = c(0, .5, 1)),
  gross = list(b = 800, h = 440, l = 44, r = 92, o = 10, u = 26, schrift = 12, abstand = 14,
               raster = seq(0, 1, .1)),
  hoch = list(b = 360, h = 500, l = 34, r = 72, o = 10, u = 22, schrift = 10.5, abstand = 12,
              raster = seq(0, 1, .1))
)

# Farbe (Token --z-<farbe> in site.css), Strichelung und Kurzname je Zone.
# Gestrichelt: Der Platz fuehrt in weitere Spiele.
.CHANCEN_STIL <- list(
  "Meister" = list(farbe = "silber", strich = FALSE, kurz = "Meister"),
  "Champions League" = list(farbe = "blau", strich = FALSE, kurz = "CL"),
  "Champions League Quali" = list(farbe = "blau", strich = TRUE, kurz = "CL-Quali"),
  "Europa League" = list(farbe = "orange", strich = FALSE, kurz = "EL"),
  "Conference League Quali" = list(farbe = "conf", strich = TRUE, kurz = "Conf.-Quali"),
  "Aufstieg" = list(farbe = "aufstieg", strich = FALSE, kurz = "Aufstieg"),
  "Aufstiegsspiele" = list(farbe = "relauf", strich = TRUE, kurz = "Aufst.-Spiele"),
  "Relegation Bundesliga" = list(farbe = "relauf", strich = TRUE, kurz = "Releg. BL"),
  "DFB-Pokal" = list(farbe = "gold", strich = FALSE, kurz = "Pokal"),
  "Mittelfeld" = list(farbe = "grau", strich = FALSE, kurz = "Mittelfeld"),
  "Relegation" = list(farbe = "gold", strich = TRUE, kurz = "Relegation"),
  "Relegation 3. Liga" = list(farbe = "gold", strich = TRUE, kurz = "Releg. 3. Liga"),
  "Abstieg" = list(farbe = "abstieg", strich = FALSE, kurz = "Abstieg")
)

# `zonen`: alle Zonen der Liga in Anzeigereihenfolge. Die Relegation fuehrt je
# nach Liga nach oben oder nach unten; massgeblich ist die Lage zum Mittelfeld.
.chancen_stil <- function(zone, zonen) {
  stil <- .CHANCEN_STIL[[zone]]
  if (is.null(stil)) stop(sprintf("Chancen-Seite: keine Darstellung fuer die Zone '%s'", zone))
  if (startsWith(zone, "Relegation") && match(zone, zonen) < match("Mittelfeld", zonen)) {
    stil$farbe <- "relauf"
  }
  stil$klasse <- paste0("z-", stil$farbe, if (stil$strich) " strich" else "")
  stil
}

.chancen_prozent <- function(x) {
  if (x > 0 && x < 0.01) return("<1 %")
  if (x > 0.99 && x < 1) return(">99 %")
  paste0(round(100 * x), " %")
}

# Kalendertage der Stichtage; der Startpunkt liegt eine Woche vor dem ersten.
.chancen_tage <- function(stichtage) {
  tage <- as.Date(stichtage)
  tage[1] <- tage[2] - 7
  tage
}

# Waagerechte Lage von `tag` auf der Achse von tage[1] bis zum letzten Stichtag.
.chancen_x <- function(tag, tage, mass) {
  t <- as.numeric(tage)
  anteil <- (as.numeric(tag) - t[1]) / (t[length(t)] - t[1])
  round(mass$l + anteil * (mass$b - mass$l - mass$r), 1)
}

.chancen_y <- function(wert, mass) round(mass$o + (1 - wert) * (mass$h - mass$o - mass$u), 1)

.chancen_tag_kurz <- function(tag) {
  paste0(as.integer(format(tag, "%d")), ".", as.integer(format(tag, "%m")), ".")
}

# Die Monatsersten zwischen Saisonstart und letztem Stichtag. Die Namen stehen
# hier, weil format(..., "%b") der Locale folgt.
.chancen_monate <- function(stichtage) {
  tage <- .chancen_tage(stichtage)
  erster <- as.Date(format(tage[1], "%Y-%m-01"))
  tag <- seq(erster, tage[length(tage)], by = "month")
  tag <- tag[tag > tage[1] & tag < tage[length(tage)]]
  namen <- c("Jan", "Feb", "Mär", "Apr", "Mai", "Jun", "Jul", "Aug", "Sep", "Okt", "Nov", "Dez")
  list(tag = tag, name = namen[as.integer(format(tag, "%m"))])
}

.chancen_achsen <- function(stichtage, mass) {
  tage <- .chancen_tage(stichtage)
  rechts <- mass$b - mass$r
  boden <- mass$h - mass$u
  y <- .chancen_y(mass$raster, mass)
  quer <- paste0(
    "<line class=\"raster\" x1=\"", mass$l, "\" x2=\"", rechts, "\" y1=\"", y, "\" y2=\"", y, "\"/>",
    "<text class=\"achse y\" x=\"", mass$l - 5, "\" y=\"", y + 3, "\">", round(100 * mass$raster), " %</text>"
  )

  monate <- .chancen_monate(stichtage)
  x <- .chancen_x(monate$tag, tage, mass)
  marken <- if (length(x)) paste0(
    "<line class=\"marke\" x1=\"", x, "\" x2=\"", x, "\" y1=\"", boden, "\" y2=\"", boden + 4, "\"/>"
  )
  # Ein Monatsname faellt weg, wenn er an die Randbeschriftung oder den vorigen
  # Namen stiesse. Breiten geschaetzt: 0,56 em je Zeichen.
  ende <- .chancen_tag_kurz(tage[length(tage)])
  breite <- function(text) 0.56 * mass$schrift * nchar(text)
  frei_ab <- mass$l + breite("Saisonstart")
  frei_bis <- rechts - breite(ende) / 2
  passt <- logical(length(x))
  for (i in seq_along(x)) {
    halb <- breite(monate$name[i]) / 2
    passt[i] <- x[i] - halb > frei_ab + 4 && x[i] + halb < frei_bis - 4
    if (passt[i]) frei_ab <- x[i] + halb
  }
  text <- function(x, klasse, inhalt) {
    paste0("<text class=\"achse x\"", klasse, " x=\"", x, "\" y=\"", mass$h - 4, "\">", inhalt, "</text>")
  }
  paste(c(quer, marken,
          text(mass$l, " text-anchor=\"start\"", "Saisonstart"),
          if (any(passt)) text(x[passt], "", monate$name[passt]),
          text(rechts, "", ende)), collapse = "")
}

# Schiebt Beschriftungen auf mindestens `abstand` auseinander, ohne ihre
# Reihenfolge zu aendern und ohne unter `boden` zu rutschen.
.chancen_entzerren <- function(y, abstand, boden) {
  folge <- order(y)
  z <- y[folge]
  for (i in seq_along(z)[-1]) z[i] <- max(z[i], z[i - 1] + abstand)
  for (i in rev(seq_along(z))) {
    grenze <- if (i == length(z)) boden else z[i + 1] - abstand
    z[i] <- min(z[i], grenze)
  }
  y[folge] <- z
  round(y, 1)
}

# Der Linienpfad einer Zone. Nach einer Luecke beginnt die Linie neu. Ein
# einzelner Punkt zwischen zwei Luecken wird mit "h0" und runder Linienkappe
# sichtbar.
.chancen_pfad <- function(werte, x, y) {
  da <- !is.na(werte)
  neu <- da & !c(FALSE, da[-length(da)])
  allein <- neu & !c(da[-1], FALSE)
  paste(paste0(ifelse(neu, "M", "L"), x, " ", y, ifelse(allein, "h0", ""))[da], collapse = "")
}

# Eine Grafik je Verein und Groesse. Die Zonen in `farbig` tragen Farbe, Endpunkt
# und Kurznamen; die uebrigen sind Nebenlinien darunter. Der heutige Wert steht
# an jeder Linie und erscheint erst beim Hervorheben.
.chancen_grafik <- function(team, daten, groesse, farbig) {
  mass <- .CHANCEN_MASSE[[groesse]]
  tage <- .chancen_tage(daten$stichtage)
  x <- .chancen_x(tage, tage, mass)
  n <- length(x)
  heute <- vapply(farbig, function(z) .chancen_y(team$verlauf[[z]][n], mass), numeric(1))
  name_y <- .chancen_entzerren(heute, mass$abstand, mass$h - mass$u + 2)
  esc <- function(t) htmltools::htmlEscape(t, attribute = TRUE)

  gruppe <- function(zone) {
    werte <- team$verlauf[[zone]]
    y <- .chancen_y(werte, mass)
    stil <- .chancen_stil(zone, daten$zonen)
    id <- paste("p", team$id, groesse, match(zone, daten$zonen), sep = "-")
    linie <- function(klasse) paste0("<use class=\"", klasse, "\" href=\"#", id, "\"/>")
    i <- match(zone, farbig)
    paste0(
      "<g class=\"zone ", if (is.na(i)) "neben ", stil$klasse, "\" data-zone=\"", esc(zone), "\">",
      "<defs><path id=\"", id, "\" d=\"", .chancen_pfad(werte, x, y), "\"/></defs>",
      if (stil$farbe == "silber") linie("kontur"), linie("linie"), linie("griff"),
      "<circle class=\"ende\" cx=\"", x[n], "\" cy=\"", y[n], "\" r=\"3\"/>",
      if (!is.na(i)) paste0("<text class=\"ename\" x=\"", x[n] + 7, "\" y=\"", name_y[i] + 3.5, "\">",
                            esc(stil$kurz), "</text>"),
      "<text class=\"ewert\" x=\"", x[n] + 7, "\" y=\"", y[n] + 3.5, "\">",
      esc(.chancen_prozent(werte[n])), "</text></g>"
    )
  }
  # Die wahrscheinlichste Zone zuletzt, also obenauf.
  folge <- c(setdiff(daten$zonen, farbig), rev(farbig))

  verlauf <- vapply(farbig, function(z) {
    w <- team$verlauf[[z]]
    sprintf("%s von %s auf %s", z, .chancen_prozent(w[!is.na(w)][1]), .chancen_prozent(w[n]))
  }, character(1))
  label <- sprintf("%s, Saisonstart bis %s: %s", team$name, .chancen_tag_kurz(tage[n]),
                   paste(verlauf, collapse = ", "))
  paste0(
    "<svg class=\"cgrafik ", groesse, "\" role=\"img\" viewBox=\"0 0 ", mass$b, " ", mass$h,
    "\" aria-label=\"", esc(label), "\">", .chancen_achsen(daten$stichtage, mass),
    paste(vapply(folge, gruppe, character(1)), collapse = ""), "</svg>"
  )
}

.chancen_muster <- function(zone, zonen) {
  paste0("<span class=\"zmuster ", .chancen_stil(zone, zonen)$klasse, "\"></span>")
}

.chancen_zeile <- function(zone, werte, daten) {
  n <- length(werte)
  begonnen <- n > 1L
  vorher <- werte[match(daten$vergleich, daten$stichtage)]
  delta <- if (is.na(vorher)) "–" else .vorzeichen(100 * (werte[n] - vorher), 1)
  esc <- function(x) htmltools::htmlEscape(x)
  paste0(
    "<li data-zone=\"", htmltools::htmlEscape(zone, attribute = TRUE), "\">",
    if (begonnen) .chancen_muster(zone, daten$zonen),
    "<span class=\"zname\">", esc(zone), "</span>",
    "<span class=\"zwert\">", esc(.chancen_prozent(werte[n])), "</span>",
    if (begonnen) paste0(
      "<span class=\"zdelta\">", delta, "</span>",
      "<span class=\"zspanne\">", esc(.chancen_prozent(min(werte, na.rm = TRUE))), " bis ",
      esc(.chancen_prozent(max(werte, na.rm = TRUE))), "</span>"
    ),
    "</li>"
  )
}

.chancen_zeilen <- function(zonen, team, daten) {
  paste0("<ul class=\"zonen\">\n", paste(vapply(zonen, function(z) {
    .chancen_zeile(z, team$verlauf[[z]], daten)
  }, character(1)), collapse = "\n"), "\n</ul>\n")
}

.CHANCEN_ZEILENKOPF <- paste0(
  "<p class=\"zkopf\" aria-hidden=\"true\"><span></span><span>Ausgang</span><span>aktuell</span>",
  "<span>zuletzt</span><span>Spanne</span></p>\n"
)

# Grossansicht: farbig ist jede Zone, die in der Saison je ein Prozent erreicht
# hat. Quer- und Hochformat liegen beide bereit, site.css zeigt eines davon.
.chancen_dialog <- function(team, daten) {
  n <- length(daten$stichtage)
  erreicht <- vapply(daten$zonen, function(z) max(team$verlauf[[z]], na.rm = TRUE) >= .01, logical(1))
  farbig <- daten$zonen[erreicht]
  farbig <- farbig[order(-vapply(farbig, function(z) team$verlauf[[z]][n], numeric(1)))]
  titel <- paste0("gross-", team$id)
  paste0(
    "<dialog aria-labelledby=\"", titel, "\">\n<div class=\"cfenster\">\n",
    "<div class=\"ckopf\"><p class=\"dtitel\" id=\"", titel, "\">", htmltools::htmlEscape(team$name), "</p>",
    "<button type=\"button\" class=\"czu\">Schließen</button></div>\n",
    .chancen_grafik(team, daten, "gross", farbig), "\n",
    .chancen_grafik(team, daten, "hoch", farbig), "\n",
    .CHANCEN_ZEILENKOPF, .chancen_zeilen(daten$zonen, team, daten),
    "</div>\n</dialog>\n"
  )
}

.chancen_verein_html <- function(team, daten) {
  begonnen <- length(daten$stichtage) > 1L
  name <- htmltools::htmlEscape(team$name)
  rest <- setdiff(daten$zonen, team$top)
  paste0(
    "<div class=\"chancen-verein\" data-id=\"", team$id, "\">\n",
    "<div class=\"ckopf\"><h3>", name, "</h3>",
    if (begonnen) paste0(
      "<button type=\"button\" class=\"cgross\" hidden aria-haspopup=\"dialog\" aria-label=\"",
      htmltools::htmlEscape(paste("Große Ansicht", team$name), attribute = TRUE), "\">Größer</button>"
    ),
    "</div>\n<div class=\"chancen-werte\">\n",
    if (begonnen) paste0(.chancen_grafik(team, daten, "klein", team$top), "\n"),
    "<div class=\"ctabelle\">\n", if (begonnen) .CHANCEN_ZEILENKOPF,
    .chancen_zeilen(team$top, team, daten),
    if (length(rest) > 0L) paste0(
      "<details><summary>Weitere Saisonausgänge</summary>\n", .chancen_zeilen(rest, team, daten),
      "</details>\n"
    ),
    "</div>\n</div>\n",
    if (begonnen) .chancen_dialog(team, daten),
    "</div>"
  )
}

# Alle Zonen der Liga. Ohne Skript nur Legende, deshalb `disabled`.
.chancen_legende_html <- function(daten) {
  paste0(
    "<div class=\"chancen-legende\" role=\"group\" aria-label=\"Saisonausgang hervorheben\">\n",
    paste(vapply(daten$zonen, function(z) {
      paste0("<button type=\"button\" data-zone=\"", htmltools::htmlEscape(z, attribute = TRUE),
             "\" aria-pressed=\"false\" disabled>", .chancen_muster(z, daten$zonen),
             htmltools::htmlEscape(z), "</button>")
    }, character(1)), collapse = "\n"), "\n</div>\n"
  )
}

# auto_unbox macht aus einer Reihe der Laenge 1 eine blosse Zahl; I() haelt
# alle Reihen als Arrays, wie es der Vertrag verlangt.
.chancen_json <- function(daten) {
  daten$zonen <- I(daten$zonen)
  daten$stichtage <- I(daten$stichtage)
  daten$teams <- lapply(daten$teams, function(t) {
    t$top <- I(t$top)
    t$verlauf <- lapply(t$verlauf, I)
    t
  })
  .verlauf_json(daten)
}

render_chancen_page <- function(view, daten, output_dir, now = Sys.time(), mtime = now,
                                chancen_ziele = NULL) {
  .copy_assets(output_dir)
  liga <- htmltools::htmlEscape(daten$liga)
  begonnen <- length(daten$stichtage) > 1L
  html <- paste0(
    "<!doctype html>\n<html lang=\"de\">\n<head>\n",
    .head_html(paste("Saisonausgänge im Verlauf", daten$liga)),
    "</head>\n<body>\n<div class=\"wrap\">\n",
    .masthead_html(view$slug, chancen_ziele), "\n",
    .stale_banner_html(), "\n",
    "<p class=\"zurueck\"><a href=\"", view$slug, ".html\">← Prognose ", liga, "</a></p>\n",
    "<section id=\"chancen\">\n",
    "<p class=\"eyebrow\">Saisonausgänge im Verlauf</p>\n",
    "<h2>", trimws(paste("Chancen", liga, daten$saison)), "</h2>\n",
    if (begonnen) paste0(
      "<p class=\"sectionlead\">", .CHANCEN_LEAD, .chancen_lead_vergleich(daten$vergleich),
      if (startsWith(view$slug, "rl-")) .CHANCEN_LEAD_RL, "</p>\n",
      "<p class=\"sectionlead\" id=\"chancen-hinweis\" hidden>", .CHANCEN_HINWEIS, "</p>\n",
      .chancen_legende_html(daten)
    ) else paste0(
      "<p class=\"sectionlead\" id=\"chancen-leer\">Die Saison hat noch nicht begonnen. ",
      "Hier steht vorerst nur die Prognose vor dem ersten Spiel.</p>\n"
    ),
    paste(vapply(daten$teams, .chancen_verein_html, character(1), daten = daten), collapse = "\n"),
    "\n</section>\n",
    .footer_html(mtime), "\n",
    "<script type=\"application/json\" id=\"chancen-daten\">", .chancen_json(daten), "</script>\n",
    if (begonnen) "<script src=\"assets/chancen.js\"></script>\n",
    .stale_script, "\n</div>\n</body>\n</html>\n"
  )
  out_path <- file.path(output_dir, paste0(view$chancen_slug, ".html"))
  .write_atomically(html, out_path)
  invisible(out_path)
}

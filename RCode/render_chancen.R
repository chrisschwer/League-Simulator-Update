# Chancen-Seite je Liga: Saisonausgaenge im Verlauf, als Sparklines ohne
# JavaScript. Daten: chancen_daten() (chancen_verlauf.R). Wird von
# generate_static_site.R geladen und nutzt dessen Seitengeruest.

.CHANCEN_LEAD <- paste0(
  "Wie sich die Aussichten jedes Vereins über die Saison entwickelt haben. Jeder ",
  "Punkt ist die Prognose des heutigen Modells zum damaligen Ergebnisstand, nicht ",
  "die Zahl, die an dem Tag hier stand. Alle Linien laufen von 0 bis 100 Prozent; ",
  "daneben stehen der heutige Wert, die Veränderung in Prozentpunkten seit dem ",
  "letzten Stichtag und die Spanne aus kleinstem und größtem Wert."
)

.CHANCEN_BREITE <- 180
.CHANCEN_HOEHE <- 36
.CHANCEN_RAND <- 3

.chancen_prozent <- function(x) {
  if (x > 0 && x < 0.01) return("<1 %")
  if (x > 0.99 && x < 1) return(">99 %")
  paste0(round(100 * x), " %")
}

# Waagerechte Lage je Stichtag nach Kalendertag; der Startpunkt liegt eine
# Woche vor dem ersten.
.chancen_x <- function(stichtage) {
  tage <- as.numeric(as.Date(stichtage))
  if (length(tage) == 1L) return(.CHANCEN_BREITE - .CHANCEN_RAND)
  tage[1] <- tage[2] - 7
  anteil <- (tage - tage[1]) / (tage[length(tage)] - tage[1])
  round(.CHANCEN_RAND + anteil * (.CHANCEN_BREITE - 2 * .CHANCEN_RAND), 1)
}

.chancen_sparkline <- function(werte, stichtage, zone) {
  x <- .chancen_x(stichtage)
  y <- round(.CHANCEN_RAND + (1 - werte) * (.CHANCEN_HOEHE - 2 * .CHANCEN_RAND), 1)
  da <- !is.na(werte)
  # Nach einer Luecke beginnt die Linie neu. Ein einzelner Punkt zwischen zwei
  # Luecken wird mit "h0" und runder Linienkappe sichtbar.
  neu <- da & !c(FALSE, da[-length(da)])
  allein <- neu & !c(da[-1], FALSE)
  pfad <- paste0(ifelse(neu, "M", "L"), x, " ", y, ifelse(allein, "h0", ""))[da]
  n <- length(werte)
  beginn <- werte[da][1]
  label <- sprintf("%s: Verlauf von %s auf %s, Minimum %s, Maximum %s", zone,
                   .chancen_prozent(beginn), .chancen_prozent(werte[n]),
                   .chancen_prozent(min(werte, na.rm = TRUE)),
                   .chancen_prozent(max(werte, na.rm = TRUE)))
  paste0(
    "<svg class=\"spark\" role=\"img\" preserveAspectRatio=\"xMinYMid meet\" ",
    "viewBox=\"0 0 ", .CHANCEN_BREITE, " ", .CHANCEN_HOEHE,
    "\" aria-label=\"", htmltools::htmlEscape(label, attribute = TRUE), "\">",
    "<path class=\"spark-linie\" d=\"", paste(pfad, collapse = ""), "\"/>",
    "<circle class=\"spark-ende\" cx=\"", x[n], "\" cy=\"", y[n], "\" r=\"2.4\"/></svg>"
  )
}

.chancen_zeile <- function(zone, werte, stichtage) {
  n <- length(werte)
  begonnen <- n > 1L
  vorher <- if (begonnen) werte[n - 1L] else NA_real_
  delta <- if (is.na(vorher)) "–" else .vorzeichen(100 * (werte[n] - vorher), 1)
  esc <- function(x) htmltools::htmlEscape(x)
  paste0(
    "<li data-zone=\"", htmltools::htmlEscape(zone, attribute = TRUE), "\">",
    "<span class=\"zname\">", esc(zone), "</span>",
    if (begonnen) .chancen_sparkline(werte, stichtage, zone) else "",
    "<span class=\"zwert\">", esc(.chancen_prozent(werte[n])), "</span>",
    if (begonnen) paste0(
      "<span class=\"zdelta\">", delta, "</span>",
      "<span class=\"zspanne\">", esc(.chancen_prozent(min(werte, na.rm = TRUE))), " bis ",
      esc(.chancen_prozent(max(werte, na.rm = TRUE))), "</span>"
    ) else "",
    "</li>"
  )
}

.chancen_verein_html <- function(team, daten) {
  zeilen <- function(zonen) {
    paste0("<ul class=\"zonen\">\n", paste(vapply(zonen, function(z) {
      .chancen_zeile(z, team$verlauf[[z]], daten$stichtage)
    }, character(1)), collapse = "\n"), "\n</ul>\n")
  }
  rest <- setdiff(daten$zonen, team$top)
  paste0(
    "<div class=\"chancen-verein\" data-id=\"", team$id, "\">\n",
    "<h3>", htmltools::htmlEscape(team$name), "</h3>\n",
    "<div class=\"chancen-werte\">\n", zeilen(team$top),
    if (length(rest) > 0L) paste0(
      "<details><summary>Weitere Saisonausgänge</summary>\n", zeilen(rest), "</details>\n"
    ) else "",
    "</div>\n</div>"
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
    "<p class=\"sectionlead\">", .CHANCEN_LEAD, "</p>\n",
    if (begonnen) "" else paste0(
      "<p class=\"sectionlead\" id=\"chancen-leer\">Die Saison hat noch nicht begonnen. ",
      "Hier steht vorerst nur die Prognose vor dem ersten Spiel.</p>\n"
    ),
    paste(vapply(daten$teams, .chancen_verein_html, character(1), daten = daten), collapse = "\n"),
    "\n</section>\n",
    .footer_html(mtime), "\n",
    "<script type=\"application/json\" id=\"chancen-daten\">", .chancen_json(daten), "</script>\n",
    .stale_script, "\n</div>\n</body>\n</html>\n"
  )
  out_path <- file.path(output_dir, paste0(view$chancen_slug, ".html"))
  .write_atomically(html, out_path)
  invisible(out_path)
}

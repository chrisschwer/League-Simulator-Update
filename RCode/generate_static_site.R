# Static site generation — 30-Punkte-Design (Relaunch, Phase 3).
#
# Renders the three league views plus a Methodik page to self-contained HTML
# pages with an HTML prognosis heatmap (no PNGs). Replaces the shinyapps.io
# deployment: the simulator writes these files after each cycle and any web
# server serves the directory.

suppressPackageStartupMessages({
  library(htmltools)
})

# Resolve sibling modules relative to this file so the generator works from any
# working directory. source() records the file being sourced as `ofile` in its
# own frame; walk the call stack from the innermost frame outwards to find it.
.gss_dir <- local({
  d <- NULL
  for (f in rev(sys.frames())) {
    if (!is.null(f$ofile)) {
      d <- dirname(f$ofile)
      break
    }
  }
  if (is.null(d) || is.na(d) || !nzchar(d)) "RCode" else d
})

source(file.path(.gss_dir, "render_helpers.R"), local = TRUE)
source(file.path(.gss_dir, "league_views.R"), local = TRUE)
source(file.path(.gss_dir, "league_registry.R"), local = TRUE)
# Die Sektionsrenderer (Ligatabelle, Zonen, Rueckblick, Live, Ausblick)
# liegen seit #211 in render_sections.R.
source(file.path(.gss_dir, "render_sections.R"), local = TRUE)
# Verlaufsdaten je Liga (Issue #184).
source(file.path(.gss_dir, "elo_verlauf.R"), local = TRUE)
# Hingucker der Woche: Index und Auswahl der Spiele.
source(file.path(.gss_dir, "hingucker.R"), local = TRUE)
# Chancen-Seite: Saisonausgaenge im Verlauf.
source(file.path(.gss_dir, "render_chancen.R"), local = TRUE)

BLOG_URL <- "http://30punkte.wordpress.com"
SITE_WORDMARK <- "30 Punkte"
SITE_TAGLINE <- paste0(
  "Prognosen von der Bundesliga bis zur Regionalliga ",
  "— nach jedem Spiel neu gerechnet."
)
STALE_THRESHOLD_HOURS <- 24

# Die Hingucker-Seite ist keine Liga und steht wie Methodik neben der Ligaliste.
.HINGUCKER_SLUG <- "hingucker"

# The four nav destinations, in display order. Methodik has no league_views()
# entry of its own (it carries no panels/heatmap), so it is appended as a
# fixed entry after the league slugs/labels derived from league_views().
.nav_items <- function() {
  league_items <- lapply(league_views(), function(v) {
    list(slug = v$slug, nav_label = v$nav_label)
  })
  names(league_items) <- NULL
  c(league_items, list(list(slug = "methodik", nav_label = "Methodik")))
}

# Die Reihenfolge der Gruppenzeilen im Menue.
#
# Eigene Angabe, NICHT die Registry-Reihenfolge (Issue #178): Die
# Regionalligen standen als dritte Gruppe unter den Frauen-Ligen und lasen
# sich dadurch, als stuenden sie quer zu den beiden Geschlechter-Gruppen.
# Es sind Herren-Ligen derselben Wechselgemeinschaft (ADR 0004) -- ein
# Regionalliga-Meister steigt in die 3. Liga auf. Zwischen Herren und
# Frauen gestellt, sagt die Nachbarschaft das, ohne dass das Label es
# buchstabieren muss.
#
# Die Registry behaelt ihre Reihenfolge: Sie bestimmt ueber league_ids(),
# in welcher Folge der Loop die API abruft. Anzeige und Abruf haben nichts
# miteinander zu tun und duerfen sich unabhaengig bewegen -- die
# Abstiegskopplung der Regionalligen laeuft nach der Simulationsschleife
# und mit einer Zaehlung, die Loops ueberlebt (update_all_leagues_loop.R:110).
NAV_GRUPPEN_REIHENFOLGE <- c("Herren", "Regionalliga", "Frauen")

#' Gruppennamen in Anzeigereihenfolge.
#'
#' Unbekannte Gruppen haengen HINTEN an, statt herauszufallen: Traegt eine
#' kuenftige Liga eine nav_group, die oben nicht steht, waere sie sonst
#' lautlos aus dem Menue verschwunden -- eine ganze Liga, ohne dass etwas
#' fehlschlaegt. Hinten und sichtbar ist der bessere Fehlerfall.
#'
#' @param gruppen Vorgefundene Gruppennamen.
#' @return Dieselben Namen, sortiert.
.nav_gruppen_sortiert <- function(gruppen) {
  rang <- match(gruppen, NAV_GRUPPEN_REIHENFOLGE)
  # Unbekannte hinten, untereinander in der Reihenfolge ihres Auftretens.
  rang[is.na(rang)] <- length(NAV_GRUPPEN_REIHENFOLGE) + seq_len(sum(is.na(rang)))
  gruppen[order(rang)]
}

# Die Ligen nach nav_group gebuendelt, in NAV_GRUPPEN_REIHENFOLGE.
#
# Zehn Ligen sprengen die flache "·"-Zeile. Die Gruppe steht als Label vor
# ihrer Zeile ("Herren  Bundesliga · 2. Bundesliga · 3. Liga"), Methodik
# bleibt eigenstaendig -- sie ist keine Liga.
.nav_groups <- function() {
  reg <- league_registry()
  views <- league_views()

  gruppen <- list()
  hinzu <- function(gruppen, grp, eintrag) {
    if (is.null(grp)) grp <- ""
    if (is.null(gruppen[[grp]])) {
      gruppen[[grp]] <- list(group = grp, items = list(eintrag))
    } else {
      gruppen[[grp]]$items <- c(gruppen[[grp]]$items, list(eintrag))
    }
    gruppen
  }

  for (key in names(views)) {
    gruppen <- hinzu(gruppen, reg[[key]]$nav_group,
                     list(slug = views[[key]]$slug,
                          nav_label = views[[key]]$nav_label))
  }

  # Die Aufstiegsseite ist keine Liga und steht deshalb nicht in der Registry;
  # ihre Gruppe traegt sie selbst. Sie kommt NACH den Staffeln: Sie fasst sie
  # zusammen, sie leitet sie nicht ein.
  aufstieg <- .aufstiegsseite_view()
  gruppen <- hinzu(gruppen, aufstieg$nav_group,
                   list(slug = aufstieg$slug, nav_label = aufstieg$nav_label))

  # Erst hier sortiert, nicht beim Einsammeln: Die Zugehoerigkeit der
  # Aufstiegsseite entsteht ueber den Gruppennamen, sie muss also schon
  # eingemischt sein.
  unname(gruppen[.nav_gruppen_sortiert(names(gruppen))])
}

# Die Ansicht der Aufstiegsseite. Ueber league_views() nachgeschlagen, damit
# es nur eine Quelle gibt -- sie steht dort neben der Ligaliste, nicht darin.
.AUFSTIEGSSEITE_SLUG <- "rl-aufstieg"

.aufstiegsseite_view <- function() {
  league_views()[[.AUFSTIEGSSEITE_SLUG]]
}

# Der Takt, den der Seitenfuss nennt, wenn er vom Normalfall abweicht.
# Modulweite Variable statt eines weiteren Arguments durch vier
# Render-Funktionen: `.footer_html()` wird an drei Stellen gerufen, die
# Seitenrenderer an weiteren -- ein durchgereichtes Argument haette den
# halben Generator angefasst und sich mit PR #220 (atomares Schreiben in
# denselben Funktionen) gebissen. generate_static_site() setzt sie, der
# Fussbauer liest sie; beide stehen in dieser Datei.
.aktueller_takt <- NULL

# Ab wann ein Takt "eingeschraenkt" ist: mehr als das Anderthalbfache des
# Normaltakts. Darunter ist die Abweichung Rundung, kein Ausfall -- und ein
# Hinweis, der immer dasteht, ist nach einer Woche unsichtbar.
.TAKT_NORMAL_SEKUNDEN <- 120
.TAKT_HINWEIS_FAKTOR <- 1.5

footer_timestamp <- function(mtime, waittime = NULL) {
  lt <- as.POSIXlt(mtime, tz = "Europe/Berlin")
  # isdst: >0 = DST (MESZ), 0 = standard (MEZ), <0 = unknown -> falls through to MEZ
  tzlabel <- if (lt$isdst > 0) "MESZ" else "MEZ"
  zeile <- paste0("Letztes Update: ", format(lt, "%d.%m.%Y %H:%M"), " ", tzlabel)

  # Der Hinweis auf eingeschraenkten Service (Issue #224). Am 14.09.2026
  # lief der Scheduler im 83-Minuten-Takt, ohne dass die Seite das verriet:
  # Sie zeigte "Letztes Update 18:51" und sah aus wie eine, die gleich
  # wieder aktualisiert wird. Ein Spiel um 18:00 fiel in die Luecke bis
  # 20:15. Der Stale-Banner greift erst nach 24 Stunden und haette hier nie
  # angeschlagen.
  if (length(waittime) == 1L && !is.na(waittime) &&
        waittime > .TAKT_NORMAL_SEKUNDEN * .TAKT_HINWEIS_FAKTOR) {
    zeile <- paste0(
      zeile, " — Eingeschränkter Service, Update etwa alle ",
      round(waittime / 60), " Minuten"
    )
  }

  zeile
}

iso_utc <- function(t) {
  format(as.POSIXct(t), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
}

# One heatmap <td> for probability p, in team-row order (columns = places).
.heatmap_cell <- function(p) {
  if (p <= 0) {
    return(paste0("<td style=\"", .heat_style(0), "\"></td>"))
  }
  label <- prozent(p)
  cell_html <- if (identical(label, "<1")) {
    "<span class=\"lt1\">&lt;1</span>"
  } else {
    htmltools::htmlEscape(as.character(label))
  }
  paste0("<td style=\"", .heat_style(p), "\">", cell_html, "</td>")
}

# Ein Team-Kuerzel als Zeilenkopf, mit dem vollen Namen als Tooltip.
# `namen` ist ein benannter Vektor Kuerzel -> Name EINER Liga (.teamnamen());
# Kuerzel sind nur innerhalb einer Liga eindeutig.
.kuerzel_html <- function(kuerzel, namen = NULL) {
  .tooltip_html(kuerzel, if (is.null(namen)) NULL else unname(namen[kuerzel]))
}

# Kuerzel -> Name aus der Ligatabelle einer Seite, NULL ohne Tabelle (die
# Seite degradiert dann auf schlichte Kuerzel).
.teamnamen <- function(league_entry) {
  tab <- league_entry$tabelle
  if (is.null(tab) || is.null(tab$kuerzel) || is.null(tab$name)) {
    return(NULL)
  }
  stats::setNames(as.character(tab$name), as.character(tab$kuerzel))
}

render_heatmap <- function(result, namen = NULL) {
  n <- ncol(result)
  header <- paste0(
    "<thead><tr><th scope=\"col\">Team</th>",
    paste0("<th scope=\"col\">", seq_len(n), "</th>", collapse = ""),
    "</tr></thead>"
  )

  rows <- vapply(seq_len(nrow(result)), function(i) {
    cells <- paste0(vapply(seq_len(n), function(j) .heatmap_cell(result[i, j]),
                           character(1)), collapse = "")
    paste0("<tr><th scope=\"row\">",
           .kuerzel_html(rownames(result)[i], namen), "</th>", cells, "</tr>")
  }, character(1))

  paste0(
    "<table class=\"heatmap\" aria-label=\"Wahrscheinlichkeit je Endplatz\">\n",
    "<colgroup><col class=\"teamcol\"><col span=\"", n, "\"></colgroup>\n",
    header, "\n<tbody>", paste0(rows, collapse = ""), "</tbody></table>"
  )
}

# Loest Panel-Grenzen gegen die tatsaechliche Ligagroesse auf.
#
# Positive Werte sind absolute Plaetze und bleiben, wie sie sind. NEGATIVE
# zaehlen von unten: -1 ist der letzte Platz, -2 der vorletzte. Damit
# beschreibt ein Abstiegspanel "die letzten beiden" unabhaengig davon, ob die
# Liga 12, 14 oder 20 Teams hat -- die Frauen-Bundesliga ist 2025 von 12 auf
# 14 gewachsen, feste Indizes waeren stillschweigend falsch geworden.
#
# ACHTUNG: Die Aufloesung MUSS vor jeder Indizierung passieren. R liest
# negative Indizes als AUSSCHLUSS -- `data[, c(-2, -1)]` liefert alle Spalten
# AUSSER den ersten beiden. Das Panel rendert dann klaglos und zeigt die
# Summe der falschen Spalten (86 % statt 14 % bei 14 gleichverteilten
# Plaetzen).
.resolve_bounds <- function(bounds, n) {
  ifelse(bounds < 0, n + 1 + bounds, bounds)
}

# `computed` je Spalte, aufgefuellt auf die Zahl der Labels.
#
# Fehlt das Feld, ist nichts berechnet -- das ist der Zustand aller Ligen vor
# Phase 5 und bleibt der Default. Ein einzelnes TRUE gilt fuer alle Spalten
# (so schreibt sich das ganz berechnete Abstiegspanel der Regionalligen),
# ein Vektor traegt einen Eintrag je Label.
.panel_computed <- function(panel) {
  if (is.null(panel$computed)) {
    return(rep(FALSE, length(panel$labels)))
  }
  rep_len(as.logical(panel$computed), length(panel$labels))
}

# Die berechneten Spalten eines Panels als Matrix, Zeilen = Teams.
#
# Sie werden UNVERAENDERT durchgereicht: Es sind fertige Wahrscheinlichkeiten
# je Team (rl_abstiegsprognose(), rl_aufstiegsprognose()), keine Platzspalten,
# die sich summieren liessen. Wer sie ueber ein Platzband ausrechnen wollte,
# muesste eine Zahl von Abstiegsplaetzen behaupten, die das Modell nicht kennt.
#
# Zugeordnet wird ueber die SPALTENNAMEN, nicht ueber die Position: Die Spalten
# heissen wie die Labels ("Abstieg", "Relegation", "Aufstieg"). Eine
# Positionszuordnung stellte bei Bayern Relegation und Abstieg lautlos um.
.computed_spalten <- function(obj, labels, wo) {
  df <- as.data.frame(obj)
  fehlend <- setdiff(labels, colnames(df))
  if (length(fehlend)) {
    stop(sprintf(
      paste0(
        "%s: die berechnete Spalte(n) %s fehlt/fehlen im Objekt (vorhanden: ",
        "%s). Ohne sie stuende die falsche Zahl unter der Ueberschrift."
      ),
      wo, paste(fehlend, collapse = ", "),
      paste(colnames(df), collapse = ", ")
    ), call. = FALSE)
  }
  m <- as.matrix(df[, labels, drop = FALSE])
  rownames(m) <- rownames(df)
  m
}

# TRUE, wenn das Objekt der berechneten Spalten existiert UND alle Labels
# des Panels, die als berechnet gelten, als Spalte darin stehen.
.berechnete_spalten_da <- function(panel, data_env) {
  if (!exists(panel$computed_source, envir = data_env, inherits = FALSE)) {
    return(FALSE)
  }
  obj <- get(panel$computed_source, envir = data_env)
  all(panel$labels[.panel_computed(panel)] %in%
        colnames(as.data.frame(obj)))
}

# Das Panel ohne seine berechneten Spalten -- fuer `computed_optional`, wenn
# das Objekt fehlt. `groups` traegt ohnehin nur die Platzspalten, es muss also
# nichts umgerechnet werden.
.ohne_berechnete_spalten <- function(panel) {
  behalten <- !.panel_computed(panel)
  panel$labels <- panel$labels[behalten]
  panel$computed <- NULL
  panel$computed_source <- NULL
  panel$computed_optional <- NULL
  panel
}

#' Rendert ein Panel als Tabelle.
#'
#' @param data_obj Prognosematrix (Teams x Plaetze) fuer die Platzgruppen des
#'   Panels; bei einem ganz berechneten Panel das fertige Objekt.
#' @param panel Der `top`/`bottom`-Eintrag aus league_views().
#' @param computed_obj Objekt fuer die berechneten Spalten eines GEMISCHTEN
#'   Panels (`computed_source`). Bei einem ganz berechneten Panel unnoetig --
#'   dort ist `data_obj` bereits das fertige Objekt.
render_panel_table <- function(data_obj, panel, computed_obj = NULL,
                               namen = NULL) {
  computed <- .panel_computed(panel)

  # Ganz berechnetes Panel: keine Platzaufloesung -- es GIBT keine
  # Platzspalten. Die Spalten gehen so hinaus, wie sie hereinkamen. Der
  # Zeilenfilter gilt trotzdem, mit demselben 1-%-Kriterium wie unten, nur
  # ueber die berechneten Spalten statt ueber `filter_cols` (Issue #229).
  if (all(computed)) {
    grouped <- as.data.frame(
      .computed_spalten(data_obj, panel$labels, "render_panel_table")
    )
    grouped <- grouped[rowSums(grouped) >= 0.01, , drop = FALSE]
    if (nrow(grouped) == 0) {
      return("")
    }
    return(.panel_html(grouped, panel$labels, namen))
  }

  n <- ncol(data_obj)
  filter_cols <- .resolve_bounds(panel$filter_cols, n)
  groups <- .resolve_bounds(panel$groups, n)

  keep <- rowSums(data_obj[, filter_cols, drop = FALSE]) >= 0.01
  subset_obj <- data_obj[keep, , drop = FALSE]

  if (nrow(subset_obj) == 0) {
    return("")
  }

  # `groups` traegt nur die Platzspalten; die Labels dazu sind die, deren
  # `computed` FALSE ist.
  grouped <- groupResultsDF(subset_obj,
                            labels = panel$labels[!computed],
                            groups = groups)

  # Gemischtes Panel: die berechneten Spalten kommen aus dem zweiten Objekt
  # und werden in die Reihenfolge der Labels eingesetzt. Die Zeilen werden
  # ueber die TEAMNAMEN gezogen, nicht ueber die Position -- das Objekt kommt
  # aus einer anderen Rechnung und muss die Filterung von oben mitmachen.
  if (any(computed)) {
    if (is.null(computed_obj)) {
      stop(sprintf(
        paste0(
          "render_panel_table: das Panel weist %s als berechnet aus, aber es ",
          "wurde kein Objekt dafuer uebergeben (computed_source)."
        ),
        paste(panel$labels[computed], collapse = ", ")
      ), call. = FALSE)
    }
    berechnet <- .computed_spalten(computed_obj, panel$labels[computed],
                                   "render_panel_table")
    fehlend <- setdiff(rownames(grouped), rownames(berechnet))
    if (length(fehlend)) {
      stop(sprintf(
        "render_panel_table: keine berechnete Zeile fuer: %s.",
        paste(fehlend, collapse = ", ")
      ), call. = FALSE)
    }

    voll <- data.frame(matrix(NA_real_, nrow = nrow(grouped),
                              ncol = length(panel$labels)))
    colnames(voll) <- panel$labels
    rownames(voll) <- rownames(grouped)
    voll[, panel$labels[!computed]] <- grouped
    voll[, panel$labels[computed]] <-
      berechnet[rownames(grouped), , drop = FALSE]
    grouped <- voll
  }

  .panel_html(grouped, panel$labels, namen)
}

# Der gemeinsame Ausgabeteil: Prozentformatierung und Markup. Getrennt vom
# Rechenteil, damit der berechnete und der Platzgruppen-Pfad garantiert
# dieselbe Tabelle erzeugen.
.panel_html <- function(grouped, labels, namen = NULL) {
  if (nrow(grouped) == 0) {
    return("")
  }

  formatted <- apply(grouped, c(1, 2), prozent)

  # apply() drops to a vector when there is a single label column; restore shape.
  if (is.null(dim(formatted))) {
    formatted <- matrix(formatted, ncol = length(labels),
                        dimnames = list(rownames(grouped), labels))
  }

  cells <- apply(formatted, 1, function(row) {
    paste0("<td>", htmltools::htmlEscape(as.character(row)), "</td>",
           collapse = "")
  })

  rows <- paste0(
    "<tr><th scope=\"row\">",
    .kuerzel_html(rownames(formatted), namen), "</th>",
    cells, "</tr>",
    collapse = "\n"
  )

  paste0(
    "<table class=\"panel\">\n<thead><tr><th scope=\"col\"></th>",
    paste0("<th scope=\"col\">", htmltools::htmlEscape(labels), "</th>",
           collapse = ""),
    "</tr></thead>\n<tbody>\n", rows, "\n</tbody>\n</table>"
  )
}

# `verlauf_ziele`: NULL auf Liga-, Aufstiegs- und Methodikseite. Auf einer
# Verlaufsseite ein benannter Vektor Liga-Slug -> verlauf_slug: Wer in den
# Verlaeufen blaettert und oben eine Liga waehlt, will deren Verlauf sehen
# (Issue #184). Ligen ohne Verlaufsseite fuehren auf ihre Ligaseite.
.nav_html <- function(current_slug, verlauf_ziele = NULL) {
  link <- function(v) {
    label <- htmltools::htmlEscape(v$nav_label)
    ziel <- if (!is.null(verlauf_ziele) && v$slug %in% names(verlauf_ziele)) {
      verlauf_ziele[[v$slug]]
    } else {
      v$slug
    }
    href <- paste0(ziel, ".html")
    if (identical(v$slug, current_slug)) {
      paste0("<a class=\"nav-current\" aria-current=\"page\" href=\"", href,
             "\">", label, "</a>")
    } else {
      paste0("<a href=\"", href, "\">", label, "</a>")
    }
  }

  zeilen <- vapply(.nav_groups(), function(g) {
    links <- vapply(g$items, link, character(1))
    paste0(
      "<div class=\"nav-row\"><span class=\"nav-group\">",
      htmltools::htmlEscape(g$group), "</span>",
      paste(links, collapse = "<span class=\"sep\">·</span>"),
      "</div>"
    )
  }, character(1))

  # Hingucker und Methodik sind keine Ligen: eine gruppenlose Zeile.
  methodik <- paste0(
    "<div class=\"nav-row\"><span class=\"nav-group\"></span>",
    link(list(slug = .HINGUCKER_SLUG, nav_label = "Hingucker")),
    "<span class=\"sep\">·</span>",
    link(list(slug = "methodik", nav_label = "Methodik")),
    "</div>"
  )

  paste0("<nav aria-label=\"Ligen\">", paste(zeilen, collapse = ""),
         methodik, "</nav>")
}

# The stale banner is decided in the browser, not at render time: a static page
# goes stale precisely when the scheduler has stopped re-rendering it, so a
# server-side check would never fire. The page ships the banner hidden, with
# the generation time in <time datetime>, and a few lines of inline JS reveal
# it once the page is older than STALE_THRESHOLD_HOURS.
.stale_banner_html <- function() {
  # Reuse the wording from app_helpers.R; the hour count is filled in by JS.
  template <- htmltools::htmlEscape(stale_warning_text(STALE_THRESHOLD_HOURS + 1))
  template <- sub(as.character(STALE_THRESHOLD_HOURS + 1),
                  "<span id=\"stale-hours\">?</span>", template, fixed = TRUE)
  paste0("<div class=\"stale\" id=\"stale\" hidden>", template, "</div>")
}

.stale_script <- paste0(
  "<script>\n(function () {\n",
  "  var t = document.getElementById(\"generated\");\n",
  "  if (!t) return;\n",
  "  var age = (Date.now() - Date.parse(t.getAttribute(\"datetime\"))) / 36e5;\n",
  "  if (!(age > ", STALE_THRESHOLD_HOURS, ")) return;\n",
  "  var h = document.getElementById(\"stale-hours\");\n",
  "  if (h) h.textContent = Math.round(age);\n",
  "  var s = document.getElementById(\"stale\");\n",
  "  if (s) s.hidden = false;\n",
  "})();\n</script>"
)

# Kurzer Hash des Dateiinhalts fuer den Link auf eine Asset-Datei. Browser
# behalten assets/* fuenf Minuten; mit neuem Inhalt aendert sich die Adresse,
# und nach einem Deploy trifft neues HTML nicht mehr auf altes CSS.
.asset_version <- function(datei) {
  substr(unname(tools::md5sum(file.path(.gss_dir, "site_assets", datei))), 1L, 8L)
}

.head_html <- function(title_suffix) {
  title <- paste0("30 Punkte · ", title_suffix)
  paste0(
    "<meta charset=\"utf-8\">\n",
    "<meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">\n",
    "<title>", htmltools::htmlEscape(title), "</title>\n",
    "<meta name=\"description\" content=\"", htmltools::htmlEscape(SITE_TAGLINE),
    "\">\n",
    "<meta property=\"og:title\" content=\"", htmltools::htmlEscape(title),
    "\">\n",
    "<link rel=\"icon\" href=\"assets/favicon.svg\" type=\"image/svg+xml\">\n",
    "<link rel=\"stylesheet\" href=\"assets/site.css?v=", .asset_version("site.css"), "\">\n"
  )
}

.masthead_html <- function(current_slug, verlauf_ziele = NULL) {
  paste0(
    "<header class=\"mast\">\n",
    "<div class=\"masthead-row\"><div>\n",
    "<h1 class=\"wordmark\">", htmltools::htmlEscape(SITE_WORDMARK), "</h1>\n",
    "<div class=\"mastrule\"></div>\n",
    "<p class=\"tagline\">", htmltools::htmlEscape(SITE_TAGLINE), "</p>\n",
    "</div></div>\n",
    .nav_html(current_slug, verlauf_ziele), "\n",
    "</header>\n"
  )
}

# WORTWAHL: "Mehr dazu unter", nicht "Naehere Infos unter". Die
# Aufstiegsseite darf die Zeichenfolge "Inf" nirgends tragen -- dort steht
# eine Siegquote, deren Nenner null werden kann, und ein durchgerutschtes
# Inf waere auf der Seite ununterscheidbar von diesem Wort. Ein Test prueft
# das maschinell. Eine Ausnahme nur fuer eine Seite haette zwei Fusszeilen
# ergeben, die auseinanderlaufen koennen.
.footer_html <- function(mtime) {
  paste0(
    "<footer>\n",
    "<span>", htmltools::htmlEscape(footer_timestamp(mtime, .aktueller_takt)),
    " <time id=\"generated\" datetime=\"", iso_utc(mtime), "\"></time></span>\n",
    "<span>Mehr dazu unter <a href=\"", BLOG_URL,
    "\" target=\"_blank\" rel=\"noopener\">30punkte.wordpress.com</a></span>\n",
    "</footer>\n"
  )
}

render_league_page <- function(view, data_env, output_dir,
                               now = Sys.time(), mtime = now,
                               league_entry = NULL,
                               view_key = NULL,
                               verlauf_slug = NULL,
                               chancen_slug = NULL) {
  .copy_assets(output_dir)

  result <- get(view$plot_source, envir = data_env)
  namen <- .teamnamen(league_entry)
  heatmap_html <- render_heatmap(result, namen)

  # Ein gemischtes Panel liest aus ZWEI Objekten: die Platzgruppe aus
  # `source`, die berechnete Spalte aus `computed_source`. Fehlt letzteres,
  # bleibt es NULL -- render_panel_table() bricht dann mit dem Namen der
  # Spalte ab, statt eine leere Spalte zu rendern.
  panel_html <- function(panel) {
    # Optionale berechnete Spalte (Relegationen der Profiligen): Fehlt das
    # Objekt, entfaellt nur die Spalte, nicht die Seite.
    # Fehlt nur EINE der Spalten im Objekt (Teilausfall der Duellrechnung:
    # relegation_spalten() liefert dann ein Objekt mit weniger Spalten),
    # entfaellt das berechnete Panel-Stueck ebenso -- die Pruefung gilt den
    # Spalten, nicht nur dem Objekt.
    # Direktstaffel mit Aufstiegsverzicht (#320): Existiert das Objekt der
    # Aufstiegsspalte, ersetzt es die Platzgruppe -- die Spalte heisst
    # weiter "Aufstieg", gezaehlt wird aber der erste Berechtigte.
    if (!is.null(panel$aufstieg_source) &&
          exists(panel$aufstieg_source, envir = data_env, inherits = FALSE)) {
      panel <- list(source = panel$aufstieg_source, computed = TRUE,
                    labels = panel$labels)
    }
    if (isTRUE(panel$computed_optional) && !is.null(panel$computed_source) &&
          !.berechnete_spalten_da(panel, data_env)) {
      panel <- .ohne_berechnete_spalten(panel)
    }
    computed_obj <- if (!is.null(panel$computed_source)) {
      get(panel$computed_source, envir = data_env)
    } else {
      NULL
    }
    render_panel_table(get(panel$source, envir = data_env), panel,
                       computed_obj = computed_obj, namen = namen)
  }

  top_html <- panel_html(view$top)
  bottom_html <- panel_html(view$bottom)

  # Auf-/Abstiegszonen (Issue #185): nur die Regionalligen tragen welche.
  # rl_zonen() liefert fuer alle anderen NULL, und ohne zonen rendert die
  # Tabelle zeichengleich wie vorher.
  zonen <- if (!is.null(view_key)) rl_zonen(view_key, data_env) else NULL
  zonen_fussnote <- if (!is.null(zonen)) {
    regel <- league_registry()[[view_key]]$relegation_regel
    if (is.null(regel)) "" else render_zonen_fussnote(zonen, regel, namen = namen)
  } else {
    ""
  }

  # Link zur Verlaufsseite (Issue #184) -- nur, wenn es sie gibt. Der
  # Generator entscheidet das vorab fuer alle Ligen, nach dem Dateibestand
  # (Issue #289): Auch eine aus einem frueheren Zyklus behaltene Seite wird
  # verlinkt. Fehlt in diesem Zyklus die Tabelle, steht der Link am Ende der
  # Prognose.
  verlauf_link <- if (!is.null(verlauf_slug)) {
    paste0("<p class=\"verlauf-link\"><a href=\"", verlauf_slug,
           ".html\">ELO-Verlauf der Saison ansehen →</a></p>\n")
  } else {
    ""
  }

  # Link zur Chancen-Seite, ebenfalls nach dem Dateibestand.
  chancen_link <- if (!is.null(chancen_slug)) {
    paste0("<p class=\"verlauf-link\"><a href=\"", chancen_slug,
           ".html\">Saisonausgänge im Verlauf ansehen →</a></p>\n")
  } else {
    ""
  }

  tabelle_html <- if (!is.null(league_entry)) {
    paste0(
      "<section id=\"tabelle\">\n",
      "<p class=\"eyebrow\">Tabelle</p>\n",
      "<h2>Ligatabelle und ELO</h2>\n",
      "<p class=\"sectionlead\">Die aktuelle Tabelle, daneben die ELO-Stärkeschätzung ",
      "des Modells und ihre Veränderung seit Saisonbeginn.</p>\n",
      "<div class=\"scroll\">", render_liga_tabelle(league_entry$tabelle, zonen = zonen),
      "</div>\n", zonen_fussnote, "\n", verlauf_link, "</section>\n"
    )
  } else {
    ""
  }
  sort_script <- if (!is.null(league_entry)) .LIGA_SORT_SCRIPT else ""
  kuerzel_script <- if (!is.null(namen)) .KUERZEL_SCRIPT else ""

  rueckblick_html <- if (
    !is.null(league_entry) &&
      !is.null(league_entry$rueckblick) &&
      nrow(league_entry$rueckblick) > 0
  ) {
    render_rueckblick(league_entry$rueckblick, league_entry$spieltag$rueckblick)
  } else {
    ""
  }
  live_html <- if (
    !is.null(league_entry) &&
      !is.null(league_entry$live) &&
      nrow(league_entry$live) > 0
  ) {
    render_live(league_entry$live)
  } else {
    ""
  }
  ausblick_html <- if (
    !is.null(league_entry) &&
      !is.null(league_entry$ausblick) &&
      nrow(league_entry$ausblick) > 0
  ) {
    render_ausblick(league_entry$ausblick, league_entry$spieltag$ausblick)
  } else {
    ""
  }

  html <- paste0(
    "<!doctype html>\n<html lang=\"de\">\n<head>\n",
    .head_html(view$nav_label),
    "</head>\n<body>\n<div class=\"wrap\">\n",
    .masthead_html(view$slug), "\n",
    .stale_banner_html(), "\n",
    "<section id=\"prognose\">\n",
    "<p class=\"eyebrow\">Prognose</p>\n",
    "<h2>", htmltools::htmlEscape(view$plot_title), "</h2>\n",
    "<p class=\"sectionlead\">10 000 Monte-Carlo-Simulationen des ",
    "Saisonrests. Jede Zeile zeigt, mit welcher Wahrscheinlichkeit ein Team ",
    "auf welchem Platz landet.</p>\n",
    "<div class=\"scroll\">", heatmap_html, "</div>\n",
    "<p class=\"legend\">Angaben in Prozent. Leer = in keiner Simulation ",
    "eingetreten, &lt;1 = unter einem Prozent.",
    "<span class=\"legend-mobile\"> Auf schmalen Bildschirmen stehen Werte ",
    "unter einem Prozent nur als Färbung.</span></p>\n",
    "<div class=\"panels\">\n",
    "<div class=\"scroll\">", top_html, "</div>\n",
    "<div class=\"scroll\">", bottom_html, "</div>\n",
    "</div>\n", chancen_link, if (is.null(league_entry)) verlauf_link else "", "</section>\n",
    tabelle_html,
    rueckblick_html,
    live_html,
    ausblick_html,
    .footer_html(mtime), "\n",
    .stale_script, "\n",
    sort_script, "\n", kuerzel_script, "\n</div>\n</body>\n</html>\n"
  )

  out_path <- file.path(output_dir, paste0(view$slug, ".html"))
  .write_atomically(html, out_path)
  invisible(out_path)
}

# --- ELO-Verlauf je Liga (Issue #184) ---------------------------------------

.VERLAUF_LEAD <- paste0(
  "Jede Linie ist ein Verein, jeder Knick ein Spiel. Die Höhe ist die ",
  "Stärkeschätzung des Modells; sie steigt, wenn ein Verein besser abschneidet, ",
  "als das Modell erwartet hat — und fällt, wenn schlechter. Die Zahl am Ende ",
  "jeder Linie ist der heutige Stand."
)

# Die Verlaufsdaten aller Ligen, VOR dem Rendern: Die Menge entscheidet, fuer
# welche Ligen in diesem Zyklus eine Verlaufsseite geschrieben wird. Link und
# Navigationsziele folgen danach dem Dateibestand (Issue #289, siehe
# .verlauf_ziele_aus_bestand). Ohne `matches` (Alt-Fixtures, Tests mit nur einer Tabelle)
# gibt es keinen Verlauf -- still, ohne Warnung. Scheitert die Aufbereitung,
# fehlt nur diese eine Seite; die uebrige Site entsteht.
.verlauf_je_liga <- function(views, league_data) {
  daten <- list()
  for (key in names(views)) {
    entry <- league_data[[key]]
    if (is.null(entry) || is.null(entry$matches)) {
      next
    }
    ergebnis <- tryCatch(elo_verlauf_daten(entry), error = function(e) {
      warning(sprintf("generate_static_site: kein ELO-Verlauf fuer %s: %s",
                      key, conditionMessage(e)), call. = FALSE)
      NULL
    })
    if (!is.null(ergebnis)) {
      daten[[key]] <- ergebnis
    }
  }
  daten
}

# --- Dateibestand ueber Zyklen (Issue #289) ---------------------------------
#
# Das Ausgabeverzeichnis ueberdauert die Zyklen. Fehlen einer Liga in einem
# Zyklus die Verlaufsdaten oder scheitert das Schreiben, bleibt ihre
# Verlaufsseite aus dem letzten guten Zyklus stehen: ein veralteter Stand,
# den das Stale-Banner ueber den eingebetteten Zeitstempel kennzeichnet, ist
# besser als ein 404 nach einem einmaligen Fehler. Die Navigation richtet
# sich deshalb nach dem DATEIBESTAND, nicht nach den Daten des Zyklus --
# sonst zeigte ein Link ins Leere oder liesse eine vorhandene Seite aus.

# Ein Dateiname, wie ihn der Generator fuer Liga- und Verlaufsseiten vergibt.
.SEITENNAME_MUSTER <- "^[a-z0-9][a-z0-9-]*\\.html$"
.NAV_MUSTER <- "(?s)<nav aria-label=\"Ligen\">.*?</nav>"

.seite_lesen <- function(pfad) {
  paste(readLines(pfad, warn = FALSE, encoding = "UTF-8"), collapse = "\n")
}

# Die Seitenart einer generierten Liga- oder Verlaufsseite, sonst NA. Erkannt
# am Aufbau, den nur der Generator so schreibt: Navigation und Zeitstempel,
# dazu der Prognose-Abschnitt (Ligaseite) bzw. die eingebetteten
# Verlaufsdaten (Verlaufsseite). Methodik und Aufstiegsseite tragen keins
# von beiden, die Fallback-Seite keine Navigation.
.generierte_seitenart <- function(pfad) {
  html <- tryCatch(.seite_lesen(pfad), error = function(e) "")
  if (!grepl("<nav aria-label=\"Ligen\">", html, fixed = TRUE) ||
        !grepl("<time id=\"generated\"", html, fixed = TRUE)) {
    return(NA_character_)
  }
  if (grepl("<script type=\"application/json\" id=\"verlauf-daten\">", html, fixed = TRUE)) {
    return("verlauf")
  }
  if (grepl("<script type=\"application/json\" id=\"chancen-daten\">", html, fixed = TRUE)) {
    return("chancen")
  }
  if (grepl("<section id=\"prognose\">", html, fixed = TRUE)) {
    return("liga")
  }
  NA_character_
}

# Loescht Liga- und Verlaufsseiten von Ligen, die nicht mehr in
# league_views() stehen (Registry-Wechsel). Nur Dateien direkt im
# Ausgabeverzeichnis, nur mit dem Namensmuster des Generators und nur, wenn
# der Inhalt sie als generierte Liga- oder Verlaufsseite ausweist. Assets,
# Methodik, Aufstiegsseite, Fallback und fremde Dateien bleiben.
.registryfremde_seiten_loeschen <- function(output_dir) {
  views <- league_views()
  bekannt <- paste0(c(
    vapply(views, function(v) v$slug, character(1)),
    unlist(lapply(views, function(v) c(v$verlauf_slug, v$chancen_slug))),
    "methodik", .HINGUCKER_SLUG, "index"
  ), ".html")
  kandidaten <- setdiff(list.files(output_dir, pattern = .SEITENNAME_MUSTER), bekannt)
  geloescht <- character(0)
  for (name in kandidaten) {
    pfad <- file.path(output_dir, name)
    if (!dir.exists(pfad) && !is.na(.generierte_seitenart(pfad)) && file.remove(pfad)) {
      geloescht <- c(geloescht, name)
    }
  }
  if (length(geloescht) > 0) {
    message(sprintf("generate_static_site: Seiten ausserhalb der Registry geloescht: %s",
                    paste(geloescht, collapse = ", ")))
  }
  invisible(geloescht)
}

# Navigationsziele aus dem Dateibestand: Liga-Slug -> verlauf_slug fuer jede
# Liga der Registry, deren Verlaufsseite im Ausgabeverzeichnis liegt -- auch
# fuer Ligen, die in diesem Zyklus keine Ergebnisse hatten.
.verlauf_ziele_aus_bestand <- function(output_dir, feld = "verlauf_slug") {
  views <- Filter(function(v) {
    !is.null(v[[feld]]) &&
      file.exists(file.path(output_dir, paste0(v[[feld]], ".html")))
  }, league_views())
  ziele <- vapply(views, function(v) v[[feld]], character(1))
  names(ziele) <- vapply(views, function(v) v$slug, character(1))
  ziele
}

# Ersetzt in einer behaltenen Seite nur die Navigation durch die aktuelle.
# Alles andere -- Daten und eingebetteter Zeitstempel -- bleibt alt, damit
# das Stale-Banner die Seite weiter als veraltet kennzeichnet. Scheitert das,
# bleibt die Seite, wie sie ist (Warnung).
.navigation_auffrischen <- function(pfad, current_slug, verlauf_ziele = NULL) {
  tryCatch({
    html <- .seite_lesen(pfad)
    treffer <- gregexpr(.NAV_MUSTER, html, perl = TRUE)
    if (length(treffer[[1]]) != 1L || treffer[[1]][1] == -1L) {
      return(invisible(FALSE))
    }
    neu <- html
    regmatches(neu, treffer) <- list(.nav_html(current_slug, verlauf_ziele))
    if (!identical(neu, html)) {
      .write_atomically(neu, pfad)
    }
    invisible(TRUE)
  }, error = function(e) {
    warning(sprintf("generate_static_site: Navigation in %s nicht aufgefrischt: %s",
                    basename(pfad), conditionMessage(e)), call. = FALSE)
    invisible(FALSE)
  })
}

# JSON fuer <script type="application/json">: jedes "<" als \u003c (gueltiges
# JSON), damit weder "</script>" noch "<!--" im Namen das Element stoeren.
.verlauf_json <- function(daten) {
  json <- jsonlite::toJSON(daten, auto_unbox = TRUE, digits = 4, na = "null",
                           null = "null")
  gsub("<", "\\u003c", as.character(json), fixed = TRUE)
}

render_verlauf_tabelle <- function(daten) {
  zeilen <- vapply(seq_along(daten$teams), function(i) {
    t <- daten$teams[[i]]
    veraenderung <- round(t$aktuell - t$start, 1)
    klasse <- if (veraenderung > 0) "num dpos" else if (veraenderung < 0) "num dneg" else "num"
    paste0(
      "<tr data-i=\"", i - 1L, "\"><th scope=\"row\">", htmltools::htmlEscape(t$name), "</th>",
      "<td class=\"num\">", .komma(t$start, 1), "</td>",
      "<td class=\"num\">", .komma(t$aktuell, 1), "</td>",
      "<td class=\"", klasse, "\">", .vorzeichen(t$aktuell - t$start, 1), "</td></tr>"
    )
  }, character(1))
  paste0(
    "<table class=\"verlauf-tab\" id=\"verlauf-tab\">\n",
    "<thead><tr><th scope=\"col\">Verein</th>",
    "<th scope=\"col\" class=\"num\">ELO Saisonbeginn</th>",
    "<th scope=\"col\" class=\"num\">ELO heute</th>",
    "<th scope=\"col\" class=\"num\">Veränderung</th></tr></thead>\n",
    "<tbody>\n", paste(zeilen, collapse = "\n"), "\n</tbody>\n</table>"
  )
}

render_verlauf_page <- function(view, daten, output_dir, now = Sys.time(),
                                mtime = now, verlauf_ziele = NULL) {
  .copy_assets(output_dir)
  daten$liga <- view$nav_label
  label <- htmltools::htmlEscape(view$nav_label)
  titel <- trimws(paste("ELO-Verlauf", view$nav_label, daten$saison))
  gespielt <- any(vapply(daten$teams, function(t) length(t$punkte) > 1L, logical(1)))

  diagramm <- if (gespielt) {
    paste0(
      "<div class=\"chartcard\">\n",
      "<div class=\"chartbar\">\n",
      "<div class=\"modes\" role=\"group\" aria-label=\"Darstellung der Zeitachse\">",
      "<button type=\"button\" data-mode=\"spiel\" aria-pressed=\"true\">Nach Spielen</button>",
      "<button type=\"button\" data-mode=\"datum\" aria-pressed=\"false\">Nach Datum</button>",
      "</div>\n",
      "<p class=\"legend\">Auf eine Linie zeigen oder tippen, um einen Verein zu verfolgen. ",
      "Gewählt wird das zuletzt gespielte Spiel links vom Zeiger.</p>\n",
      "</div>\n",
      "<div class=\"chartbox\" id=\"verlauf-box\">",
      "<div class=\"tip\" id=\"verlauf-tip\" role=\"status\" aria-live=\"polite\"></div>",
      "<noscript><p class=\"legend\">Das Diagramm braucht JavaScript; die Tabelle unten ",
      "zeigt die Zahlen.</p></noscript></div>\n",
      "</div>\n"
    )
  } else {
    "<p class=\"sectionlead\" id=\"verlauf-leer\">Die Saison hat noch nicht begonnen.</p>\n"
  }

  html <- paste0(
    "<!doctype html>\n<html lang=\"de\">\n<head>\n",
    .head_html(paste("ELO-Verlauf", view$nav_label)),
    "</head>\n<body>\n<div class=\"wrap\">\n",
    .masthead_html(view$slug, verlauf_ziele), "\n",
    .stale_banner_html(), "\n",
    "<p class=\"zurueck\"><a href=\"", view$slug, ".html\">← Prognose ", label, "</a></p>\n",
    "<section id=\"verlauf\">\n",
    "<p class=\"eyebrow\">ELO-Verlauf</p>\n",
    "<h2>", htmltools::htmlEscape(titel), "</h2>\n",
    "<p class=\"sectionlead\">", .VERLAUF_LEAD, "</p>\n",
    diagramm,
    "<p class=\"hinweis\">Die Kurven entstehen aus denselben Spielen und demselben Modell ",
    "wie die Prognose. Wie das Modell aus einem Ergebnis eine neue Stärkeschätzung macht, ",
    "steht unter <a href=\"methodik.html\">Methodik</a>.</p>\n",
    "</section>\n",
    "<section id=\"verlauf-tabelle\">\n",
    "<p class=\"eyebrow\">Tabelle</p>\n",
    "<h2>Stärkeschätzung heute</h2>\n",
    "<p class=\"sectionlead\">Sortiert nach der heutigen Stärkeschätzung, nicht nach ",
    "Punkten. Eine Zeile anzuwählen hebt die Linie im Diagramm hervor.</p>\n",
    "<div class=\"scroll\">", render_verlauf_tabelle(daten), "</div>\n",
    "</section>\n",
    .footer_html(mtime), "\n",
    "<script type=\"application/json\" id=\"verlauf-daten\">", .verlauf_json(daten), "</script>\n",
    .stale_script, "\n",
    "<script src=\"assets/verlauf.js\"></script>\n",
    "</div>\n</body>\n</html>\n"
  )

  out_path <- file.path(output_dir, paste0(view$verlauf_slug, ".html"))
  .write_atomically(html, out_path)
  invisible(out_path)
}

# --- Phase 5: die Seite "Aufstieg in die 3. Liga" ---------------------------

#' Die Siegquote einer Zeile als Prozenttext.
#'
#' Siegquote = P(Aufstieg) / P(erster Berechtigter) -- die ueber den Gegner
#' ausintegrierte Zweikampfquote. Ohne Verzicht ist der erste Berechtigte der
#' Meister; mit Verzicht erbt ihn der naechste Berechtigte (ADR 0009). Der
#' Aufrufer uebergibt den passenden Nenner im Argument `meister`.
#'
#' WO ES KEINE MEISTERCHANCE GIBT, BLEIBT DIE ZELLE LEER. Der Quotient ist
#' dort 0/0, also undefiniert. Eine 0 waere eine Aussage ueber die
#' Spielstaerke ("verliert das Aufstiegsspiel sicher"), die aus den Daten
#' nicht folgt -- das Team erreicht das Spiel ja gar nicht. NaN oder Inf
#' waeren ein sichtbarer Rechenfehler auf einer veroeffentlichten Seite.
#' Dieselbe Konvention wie in der Heatmap, wo eine Null-Zelle leer bleibt.
#'
#' Der Grenzfall P(Aufstieg) > 0 bei Nenner = 0 ist rechnerisch unmoeglich
#' und deshalb ein Datenfehler -- auch er bleibt leer, statt eine
#' Unendlichkeit auf die Seite zu bringen. (P(Aufstieg) > 0 bei P(Meister) = 0
#' ist dagegen regulaer: ein Nachruecker.)
#' Der Rueckgabewert ist der von prozent() -- also die Zahl, das Haekchen
#' oder "<1" --, nur der undefinierte Fall wird zu "". So bleibt die
#' Formatierung an EINER Stelle; eine eigene Umwandlung in Text hier haette
#' die Sonderfaelle von prozent() ein zweites Mal nachbauen muessen.
.siegquote <- function(aufstieg, meister) {
  if (!is.finite(meister) || !is.finite(aufstieg) || meister <= 0) {
    return("")
  }
  prozent(aufstieg / meister)
}

#' Eine Zeile der Aufstiegstabelle.
#'
#' `quote_zeigen` steuert, ob die Siegquote ueberhaupt eine Groesse ist: Bei
#' den Direktaufsteigern gibt es kein Spiel, das noch zu gewinnen waere --
#' der Quotient ist dann trivial 1 und sagt nichts. Die Zelle bleibt leer,
#' wie ueberall sonst, wo das Modell zu einer Frage nichts weiss.
.aufstiegs_zeile <- function(team, meister, aufstieg, quote_zeigen,
                             namen = NULL, erster = meister,
                             verzichtet = FALSE) {
  # Ein Team, das auf den Aufstieg verzichtet, hat nicht "0 %" Chance,
  # sondern keine: Die Zelle sagt es (#320). Auch die Siegquote entfaellt.
  quote <- if (quote_zeigen && !verzichtet) .siegquote(aufstieg, erster) else ""
  aufstieg_zelle <- if (verzichtet) {
    "verzichtet"
  } else {
    as.character(prozent(aufstieg))
  }
  paste0(
    "<tr><th scope=\"row\">", .kuerzel_html(team, namen), "</th>",
    "<td>", htmltools::htmlEscape(as.character(prozent(meister))), "</td>",
    "<td>", htmltools::htmlEscape(aufstieg_zelle), "</td>",
    "<td>", htmltools::htmlEscape(quote), "</td></tr>"
  )
}

#' Die Tabelle einer Staffel auf der Aufstiegsseite.
#'
#' `aufstieg` ist der data.frame aus rl_aufstiegsprognose() (rownames = Teams,
#' Spalte "Aufstieg"); `meister` die Meisterspalte der Prognose. Zugeordnet
#' wird ueber die Teamnamen, nicht ueber die Position: beide kommen aus
#' verschiedenen Rechnungen.
#'
#' Nur Teams mit einer Meister- ODER Aufstiegschance stehen in der Tabelle.
#' Achtzehn Zeilen, von denen fuenfzehn "0 0" zeigen, beantworten keine Frage.
.aufstiegs_tabelle <- function(staffel, titel, meister, aufstieg,
                               quote_zeigen, namen = NULL,
                               erster = meister, verzichtet = character(0)) {
  teams <- names(meister)
  zeigen <- meister > 0 | aufstieg[teams] > 0
  teams <- teams[zeigen]

  if (length(teams) == 0) {
    return("")
  }

  zeilen <- vapply(teams, function(team) {
    .aufstiegs_zeile(team, meister[[team]], aufstieg[[team]], quote_zeigen,
                     namen, erster = erster[[team]],
                     verzichtet = team %in% verzichtet)
  }, character(1))

  paste0(
    "<h3>", htmltools::htmlEscape(titel), "</h3>\n",
    "<div class=\"scroll\"><table class=\"panel\">\n",
    "<thead><tr><th scope=\"col\"></th>",
    "<th scope=\"col\">Meister</th><th scope=\"col\">Aufstieg</th>",
    "<th scope=\"col\">Siegquote</th></tr></thead>\n<tbody>\n",
    paste0(zeilen, collapse = "\n"),
    "\n</tbody>\n</table></div>\n"
  )
}

# Fussnote zur dynamischen Aufstiegssperre (#322): je betroffener Reserve die
# Wahrscheinlichkeit, dass ihre Erstmannschaft in der 3. Liga spielt und sie
# deshalb nicht aufsteigen darf. Leer, wenn keine Reserve ein Risiko traegt.
.sperr_fussnote <- function(aufstiegsdaten) {
  teile <- character(0)
  for (daten in aufstiegsdaten) {
    risiko <- daten$sperr_risiko
    risiko <- risiko[!is.na(risiko) & risiko > 0]
    for (team in names(risiko)) {
      name <- if (!is.null(daten$namen[[team]])) daten$namen[[team]] else team
      p <- round(100 * risiko[[team]])
      teile <- c(teile, sprintf(
        "%s %s", htmltools::htmlEscape(name),
        if (p < 1) "&lt;1&nbsp;%" else paste0(p, "&nbsp;%")
      ))
    }
  }
  if (length(teile) == 0L) {
    return("")
  }
  paste0(
    "<p class=\"legend\">Aufstiegssperre: Eine Reserve darf nicht in die ",
    "3. Liga aufsteigen, wenn ihre Erstmannschaft dort spielt. Die ",
    "Aufstiegswerte oben berücksichtigen, dass die Erstmannschaft noch aus der ",
    "2. Bundesliga absteigen kann (auch über die Relegation). ",
    "Wahrscheinlichkeit, dass die Reserve gesperrt ist: ",
    paste(teile, collapse = ", "), ".</p>\n"
  )
}

#' Rendert die Seite "Aufstieg in die 3. Liga".
#'
#' @param view Die Ansicht aus league_views()[["rl-aufstieg"]].
#' @param aufstiegsdaten Benannte Liste je Staffel mit den Elementen
#'   `meister` (benannter Vektor P(Meister)), `aufstieg` (benannter Vektor
#'   P(Aufstieg)) und `playoff` (TRUE, wenn die Staffel die Aufstiegsspiele
#'   bestreitet). Die Zuordnung, WELCHE Staffel das ist, faellt in
#'   aufstiegsmodus() und wird hier nur mitgefuehrt -- der Renderer darf
#'   keine Staffel als Playoff-Staffel verdrahten, sonst waere die Seite ab
#'   der naechsten Rotation lautlos falsch.
.render_aufstiegsseite <- function(view, aufstiegsdaten, output_dir,
                                   now = Sys.time(), mtime = now) {
  .copy_assets(output_dir)

  tabellen <- vapply(view$staffeln, function(staffel) {
    daten <- aufstiegsdaten[[staffel]]
    if (is.null(daten)) {
      return("")
    }
    .aufstiegs_tabelle(staffel, daten$titel, daten$meister, daten$aufstieg,
                       quote_zeigen = isTRUE(daten$playoff),
                       namen = daten$namen,
                       erster = daten$erster_berechtigter,
                       verzichtet = daten$verzichtet)
  }, character(1))
  hat_namen <- any(vapply(aufstiegsdaten, function(d) !is.null(d$namen),
                          logical(1)))

  html <- paste0(
    "<!doctype html>\n<html lang=\"de\">\n<head>\n",
    .head_html(view$plot_title),
    "</head>\n<body>\n<div class=\"wrap\">\n",
    .masthead_html(view$slug), "\n",
    .stale_banner_html(), "\n",
    "<section id=\"aufstieg\">\n",
    "<p class=\"eyebrow\">Regionalliga</p>\n",
    "<h2>", htmltools::htmlEscape(view$plot_title), "</h2>\n",
    "<p class=\"sectionlead\">Vier Mannschaften steigen in die 3. Liga auf. ",
    "Drei Staffeln stellen ihren Aufsteiger direkt, die beiden übrigen ",
    "ermitteln den vierten in zwei Aufstiegsspielen gegeneinander. ",
    "<em>Meister</em> ist die Wahrscheinlichkeit, die Staffel zu gewinnen, ",
    "<em>Aufstieg</em> die, danach auch in der 3. Liga zu stehen. Beides ",
    "kann auseinanderfallen: Verzichtet ein Meister oder darf er nicht ",
    "aufsteigen, rückt der nächste berechtigte Verein nach, und dessen ",
    "<em>Aufstieg</em> kann höher sein als sein <em>Meister</em>. Die ",
    "<em>Siegquote</em> ist der Anteil davon, also die Chance in den ",
    "Aufstiegsspielen; wo direkt aufgestiegen wird, gibt es sie nicht.</p>\n",
    paste0(tabellen, collapse = ""),
    "<p class=\"legend\">Angaben in Prozent. Leer = in keiner Simulation ",
    "eingetreten, &lt;1 = unter einem Prozent.</p>\n",
    .sperr_fussnote(aufstiegsdaten),
    "</section>\n",
    .footer_html(mtime), "\n",
    .stale_script, "\n",
    if (hat_namen) .KUERZEL_SCRIPT else "", "\n</div>\n</body>\n</html>\n"
  )

  out_path <- file.path(output_dir, paste0(view$slug, ".html"))
  .write_atomically(html, out_path)
  invisible(out_path)
}

.render_methodik_page <- function(output_dir, now = Sys.time(), mtime = now) {
  .copy_assets(output_dir)

  content_path <- file.path(.gss_dir, "site_assets", "methodik_content.html")
  content_lines <- readLines(content_path, warn = FALSE, encoding = "UTF-8")
  # Drop the editorial comment header (the leading <!-- ... --> block) but
  # keep the content untouched otherwise.
  content <- paste(content_lines, collapse = "\n")
  content <- sub("^\\s*<!--.*?-->\\s*", "", content)

  html <- paste0(
    "<!doctype html>\n<html lang=\"de\">\n<head>\n",
    .head_html("Methodik"),
    "</head>\n<body>\n<div class=\"wrap\">\n",
    .masthead_html("methodik"), "\n",
    .stale_banner_html(), "\n",
    "<section id=\"methodik\">\n",
    "<p class=\"eyebrow\">Methodik</p>\n",
    "<div class=\"prose\">\n", content, "\n</div>\n",
    "</section>\n",
    .footer_html(mtime), "\n",
    .stale_script, "\n</div>\n</body>\n</html>\n"
  )

  out_path <- file.path(output_dir, "methodik.html")
  .write_atomically(html, out_path)
  invisible(out_path)
}

# Die Seite "Hingucker der Woche": die fuenf interessantesten Spiele
# der naechsten sieben Tage (offene und laufende) ueber alle gerenderten Ligen (siehe hingucker.R).
# Sie entsteht in jedem Zyklus, auch ohne Spiele oder ohne league_data -- die
# Navigation verlinkt sie immer, und eine Leermeldung ist besser als ein 404.
.render_hingucker_page <- function(output_dir, views, data_env, league_data,
                                   now = Sys.time(), mtime = now) {
  .copy_assets(output_dir)

  # Die Navigation verlinkt die Seite immer. Scheitert die Auswahl als Ganzes,
  # entsteht sie deshalb mit einem Hinweis statt gar nicht (404).
  kandidaten <- tryCatch(
    hingucker_kandidaten(views, data_env, league_data, now = now),
    error = function(e) {
      warning(sprintf("generate_static_site: Hingucker-Auswahl gescheitert: %s",
                      conditionMessage(e)), call. = FALSE)
      structure(list(), fehler = TRUE)
    }
  )
  fehler <- isTRUE(attr(kandidaten, "fehler"))
  if (fehler) kandidaten <- NULL
  message("generate_static_site: ", hingucker_logzeile(kandidaten))
  erweitert <- isTRUE(attr(kandidaten, "erweitert"))
  fenster <- hingucker_fenster_text(now, ende = if (erweitert) attr(kandidaten, "fenster_ende"))
  inhalt <- render_hingucker(kandidaten, fenster, anzahl = HINGUCKER_ANZAHL,
                             fehler = fehler, erweitert = erweitert)

  html <- paste0(
    "<!doctype html>\n<html lang=\"de\">\n<head>\n",
    .head_html("Hingucker der Woche"),
    "</head>\n<body>\n<div class=\"wrap\">\n",
    .masthead_html(.HINGUCKER_SLUG), "\n",
    .stale_banner_html(), "\n",
    inhalt,
    .footer_html(mtime), "\n",
    .stale_script, "\n</div>\n</body>\n</html>\n"
  )

  out_path <- file.path(output_dir, paste0(.HINGUCKER_SLUG, ".html"))
  .write_atomically(html, out_path)
  invisible(out_path)
}

.render_fallback_page <- function(output_dir) {
  html <- paste0(
    "<!doctype html>\n<html lang=\"de\">\n<head>\n",
    .head_html("Bundesliga"),
    "</head>\n<body>\n<div class=\"wrap\">\n",
    "<header class=\"mast\">\n<div class=\"masthead-row\"><div>\n",
    "<h1 class=\"wordmark\">", htmltools::htmlEscape(SITE_WORDMARK), "</h1>\n",
    "<div class=\"mastrule\"></div>\n",
    "<p class=\"tagline\">", htmltools::htmlEscape(SITE_TAGLINE), "</p>\n",
    "</div></div>\n</header>\n",
    "<section id=\"prognose\">\n",
    "<h2>Noch keine Prognosedaten verfügbar</h2>\n",
    "<p>Die Simulationsergebnisse wurden noch nicht erzeugt oder konnten ",
    "nicht geladen werden. Bitte versuchen Sie es später erneut.</p>\n",
    "</section>\n",
    "<footer><span>Mehr dazu unter <a href=\"", BLOG_URL,
    "\" target=\"_blank\" rel=\"noopener\">30punkte.wordpress.com</a></span></footer>\n",
    "</div>\n</body>\n</html>\n"
  )
  .copy_assets(output_dir)
  out_path <- file.path(output_dir, "index.html")
  .write_atomically(html, out_path)
  invisible(out_path)
}

# Schreibt `text` atomar nach `path` (Issue #208, Punkt 4): erst in eine
# Temp-Datei IM SELBEN Verzeichnis -- damit file.rename() ein guenstiger
# Rename innerhalb eines Dateisystems bleibt statt eines Kopiervorgangs --
# dann per file.rename() an den Zielnamen. writeLines() direkt auf out_path
# hinterlaesst bei einem Absturz mittendrin eine halb geschriebene Datei,
# die Caddy waehrenddessen ausliefern kann; ein Rename ist auf demselben
# Dateisystem atomar, Leser sehen entweder die alte oder die vollstaendige
# neue Datei, nie etwas dazwischen.
#
# Schlaegt das Rename fehl (Platte voll, Rechteproblem, ...), bleibt die
# ALTE Datei unangetastet -- die Temp-Datei wird aufgeraeumt und ein Fehler
# geworfen, statt die Zieldatei in einem undefinierten Zustand zu lassen.
.write_atomically <- function(text, path) {
  tmp_path <- paste0(path, ".tmp")
  writeLines(text, tmp_path, useBytes = TRUE)
  if (!file.rename(tmp_path, path)) {
    unlink(tmp_path)
    stop(sprintf(".write_atomically: file.rename nach %s fehlgeschlagen", path))
  }
  invisible(path)
}

# Copies site.css, verlauf.js, chancen.js, fonts/*.woff2 and favicon.svg from RCode/site_assets into
# <output_dir>/assets. Idempotent: safe to call on every page render.
.copy_assets <- function(output_dir) {
  assets_dir <- file.path(output_dir, "assets")
  fonts_dir <- file.path(assets_dir, "fonts")
  dir.create(fonts_dir, recursive = TRUE, showWarnings = FALSE)

  src_dir <- file.path(.gss_dir, "site_assets")
  file.copy(file.path(src_dir, "site.css"), file.path(assets_dir, "site.css"),
            overwrite = TRUE)
  file.copy(file.path(src_dir, "favicon.svg"),
            file.path(assets_dir, "favicon.svg"), overwrite = TRUE)
  for (skript in c("verlauf.js", "chancen.js")) {
    file.copy(file.path(src_dir, skript), file.path(assets_dir, skript), overwrite = TRUE)
  }

  font_files <- list.files(file.path(src_dir, "fonts"), pattern = "\\.woff2$",
                           full.names = TRUE)
  file.copy(font_files, fonts_dir, overwrite = TRUE)

  invisible(NULL)
}

#' Rendert die statische Seite.
#'
#' `ergebnisse`: benannte Liste, Schluessel = Registry-/league_views()-Schluessel
#' plus `dritte_liga_aufstieg` fuer den zweiten Lauf der 3. Liga. Traegt
#' beliebig viele Ligen. Die fruehere Vier-Argument-Form (Ergebnis, Ergebnis2,
#' Ergebnis3, Ergebnis3_Aufstieg) fiel im September 2026 (#211, Stufe 3.7);
#' ihr letzter Produktivaufrufer war seit der n-Ligen-Entflechtung verschwunden.
#' Die Zahlen der Aufstiegsseite, je Staffel.
#'
#' Sammelt aus den gerenderten Ligen alles ein, was die Seite braucht: die
#' Meisterspalte der Prognose und die Aufstiegsspalte. Welche Staffel welche
#' hat, ergibt sich aus der VIEW, nicht aus einer Liste von Staffelnamen:
#'
#'   Staffel mit `computed_source` im oberen Panel  -> Aufstiegsspiele, die
#'       Aufstiegsspalte kommt aus dem eigenen Objekt (rl_aufstiegsprognose()).
#'   Staffel ohne                                   -> Direktaufstieg,
#'       P(Aufstieg) = P(Meister), und eine Siegquote gibt es nicht.
#'
#' Damit folgt die Seite der Rotation aus aufstiegsmodus(): Wechselt der
#' dritte Direktplatz die Staffel, aendert sich die View, und die Seite geht
#' mit. Stuenden hier Staffelnamen als Bedingung, waere sie ab der naechsten
#' Rotation lautlos falsch.
#'
#' @param keys Die Registry-Schluessel der gerenderten Ligen.
#' @param data_env Umgebung mit den Ergebnisobjekten.
#' @return Benannte Liste Staffel -> list(titel, meister, aufstieg, playoff).
#'   Leer, wenn keine Regionalliga dabei ist.
.aufstiegsdaten <- function(keys, data_env, league_data = NULL) {
  reg <- league_registry()
  views <- league_views()

  daten <- list()
  for (key in keys) {
    staffel <- reg[[key]]$staffel
    # Nur die Regionalligen tragen eine Staffel -- die uebrigen Ligen fuehren
    # keinen Aufstieg in die 3. Liga.
    if (is.null(staffel)) {
      next
    }

    view <- views[[key]]
    prognose <- as.matrix(get(view$plot_source, envir = data_env))
    meister <- prognose[, 1L]
    names(meister) <- rownames(prognose)

    quelle <- view$top$computed_source
    # Die Aufstiegsspalte einer Direktstaffel mit Verzicht (#320) steht unter
    # `aufstieg_source`; ohne Verzicht gibt es sie nicht.
    direkt_quelle <- view$top$aufstieg_source
    spalten_objekt <- NULL
    if (is.null(quelle)) {
      if (!is.null(direkt_quelle) &&
            exists(direkt_quelle, envir = data_env, inherits = FALSE)) {
        # Direktaufstieg mit Verzicht: P(Aufstieg) = P(erster Berechtigter),
        # die Meisterchance bleibt die der Tabelle.
        spalten_objekt <- get(direkt_quelle, envir = data_env)
        spalte <- .computed_spalten(spalten_objekt, "Aufstieg", ".aufstiegsdaten")
        aufstieg <- spalte[, "Aufstieg"]
        names(aufstieg) <- rownames(spalte)
      } else {
        # Direktaufstieg: beide Groessen fallen zusammen. Kein Umweg ueber ein
        # eigenes Objekt -- er lieferte exakt dieselbe Zahl.
        aufstieg <- meister
      }
      playoff <- FALSE
    } else {
      spalten_objekt <- get(quelle, envir = data_env)
      spalte <- .computed_spalten(spalten_objekt, "Aufstieg", ".aufstiegsdaten")
      aufstieg <- spalte[, "Aufstieg"]
      names(aufstieg) <- rownames(spalte)
      playoff <- TRUE
    }
    # Nenner der Siegquote: P(erster Berechtigter). Ohne Verzicht ist das
    # P(Meister).
    erster <- attr(spalten_objekt, "p_erster_berechtigter")
    if (is.null(erster)) {
      erster <- meister
    }
    verzichtet <- attr(spalten_objekt, "verzichtet")

    fehlend <- setdiff(names(meister), names(aufstieg))
    if (length(fehlend)) {
      stop(sprintf(
        paste0(
          ".aufstiegsdaten: keine Aufstiegswahrscheinlichkeit fuer: %s. Ohne ",
          "sie stuende die Zeile mit einer Meisterchance und ohne Aufstieg da."
        ),
        paste(fehlend, collapse = ", ")
      ), call. = FALSE)
    }

    daten[[staffel]] <- list(
      titel = reg[[key]]$display_name,
      meister = meister,
      aufstieg = aufstieg[names(meister)],
      erster_berechtigter = erster[names(meister)],
      verzichtet = if (is.null(verzichtet)) character(0) else verzichtet,
      # P(gesperrt) je Reserve, wenn ihre Erstmannschaft in der 2. Bundesliga
      # spielt und erst der Abstieg die Sperre entscheidet (#322).
      sperr_risiko = attr(spalten_objekt, "sperr_risiko"),
      playoff = playoff,
      # Kuerzel -> Name aus der Ligatabelle DIESER Staffel (Tooltips).
      namen = .teamnamen(league_data[[key]])
    )
  }
  daten
}

# Schreibt die Chancen-Seiten der Ligen in `chancen` (benannte Liste aus
# chancen_daten()). Eigene Funktion, weil der Loop nach dem Nachrechnen nur
# diese Seiten neu schreibt. Scheitert eine, bleibt ihre alte Datei stehen;
# Navigation und Links folgen wie beim ELO-Verlauf dem Dateibestand (#289).
chancen_seiten_schreiben <- function(chancen, output_dir, now = Sys.time(), waittime = NULL) {
  alter_takt <- .aktueller_takt
  .aktueller_takt <<- waittime # nolint: assignment_linter. Modulvariable, s. o.
  on.exit(.aktueller_takt <<- alter_takt, add = TRUE) # nolint: assignment_linter.

  views <- Filter(function(v) !is.null(v$chancen_slug), unclass(league_views()))
  keys <- intersect(names(views), names(Filter(Negate(is.null), chancen)))
  pfade <- vapply(keys, function(key) {
    message(sprintf("generate_static_site: rendering %s", views[[key]]$chancen_slug))
    tryCatch(
      render_chancen_page(views[[key]], chancen[[key]], output_dir, now = now, mtime = now),
      error = function(e) {
        warning(sprintf("generate_static_site: Chancen-Seite %s nicht geschrieben: %s",
                        key, conditionMessage(e)), call. = FALSE)
        NA_character_
      }
    )
  }, character(1))
  # Die Ziele stehen erst nach dem Schreiben fest -- auch fuer behaltene Seiten.
  ziele <- .verlauf_ziele_aus_bestand(output_dir, "chancen_slug")
  for (v in views) {
    if (v$slug %in% names(ziele)) {
      .navigation_auffrischen(file.path(output_dir, paste0(v$chancen_slug, ".html")), v$slug, ziele)
    }
  }
  unname(pfade[!is.na(pfade)])
}

generate_static_site <- function(ergebnisse = NULL,
                                 output_dir = Sys.getenv("STATIC_SITE_DIR",
                                                         "ShinyApp/public"),
                                 now = Sys.time(),
                                 league_data = NULL,
                                 waittime = NULL,
                                 chancen = NULL) {
  # Der aktuelle Update-Takt fuer den Seitenfuss (Issue #224). NULL = keine
  # Angabe = Fuss unveraendert, damit scripts/preview_site.R nichts davon
  # merkt. Gesetzt wird eine modulweite Variable, weil der Fussbauer tief in
  # den Render-Funktionen sitzt -- siehe Kommentar bei `.aktueller_takt`.
  #
  # on.exit: Der Wert gehoert zu DIESEM Aufruf. Bliebe er stehen, truege
  # ein spaeterer Aufruf ohne Taktangabe den Hinweis des vorigen weiter --
  # in den Tests derselben Sitzung sofort sichtbar, in Produktion nach dem
  # ersten gedrosselten Zyklus dauerhaft.
  alter_takt <- .aktueller_takt
  .aktueller_takt <<- waittime # nolint: assignment_linter. Modulvariable, s. o.
  on.exit(.aktueller_takt <<- alter_takt, add = TRUE) # nolint: assignment_linter.

  # Keine Prognose vorhanden -> Fallback-Seite. Frueher pruefte der Guard drei
  # feste Objekte; jetzt zaehlt, ob ueberhaupt Ergebnisse vorliegen.
  vorhanden <- Filter(Negate(is.null), ergebnisse)
  if (length(vorhanden) == 0) {
    message("generate_static_site: no simulation data, writing fallback page")
    return(invisible(.render_fallback_page(output_dir)))
  }

  views <- league_views()

  # Nur Ligen rendern, fuer die Ergebnisse vorliegen. Alte Fixtures ueber
  # scripts/preview_site.R kennen nur die drei Altligen -- die Vorschau soll
  # trotzdem entstehen, nicht abbrechen.
  #
  # Ein Abbruch bliebe falsch: Faellt im Betrieb die Simulation einer Liga
  # aus, ist eine Seite ohne sie besser als gar keine Seite.
  #
  # `computed_source` zaehlt mit: Bei Nord und Bayern steht die
  # Aufstiegsspalte in einem eigenen Objekt. Fehlte es, riefe
  # render_panel_table() get() auf einen Namen, den data_env nicht kennt --
  # die ganze Seite bliebe aus, statt uebersprungen zu werden.
  vorhandene_objekte <- vapply(names(vorhanden), .ergebnis_objektname,
                               character(1))
  renderbar <- names(views)[vapply(names(views), function(key) {
    # Optionale berechnete Spalten (computed_optional) zaehlen nicht mit:
    # Ohne sie bleibt die Seite richtig, nur schmaler.
    quelle_berechnet <- function(panel) {
      if (isTRUE(panel$computed_optional)) NULL else panel$computed_source
    }
    quellen <- unique(c(views[[key]]$plot_source,
                        views[[key]]$top$source,
                        quelle_berechnet(views[[key]]$top),
                        views[[key]]$bottom$source,
                        quelle_berechnet(views[[key]]$bottom)))
    all(quellen %in% vorhandene_objekte)
  }, logical(1))]

  if (length(renderbar) == 0) {
    message("generate_static_site: no simulation data, writing fallback page")
    return(invisible(.render_fallback_page(output_dir)))
  }

  uebersprungen <- setdiff(names(views), renderbar)
  if (length(uebersprungen) > 0) {
    message(sprintf(
      "generate_static_site: ohne Ergebnisse, uebersprungen: %s",
      paste(uebersprungen, collapse = ", ")
    ))
  }
  views <- views[renderbar]

  # ELO-Verlauf (Issue #184): erst die Daten aller Ligen, dann rendern.
  verlauf <- .verlauf_je_liga(views, league_data)

  # data_env traegt die Ergebnisse unter den Namen, die league_views() in
  # plot_source/top$source/bottom$source erwartet. Die namensbasierte
  # Aufloesung bleibt unangetastet -- sie traegt die 3.-Liga-Asymmetrie
  # (Aufstiegstabelle aus einem anderen Objekt als Heatmap und Abstieg).
  data_env <- new.env(parent = emptyenv())
  for (key in names(ergebnisse)) {
    assign(.ergebnis_objektname(key), ergebnisse[[key]], envir = data_env)
  }

  dir.create(output_dir, recursive = TRUE, showWarnings = FALSE)

  # Dateibestand (Issue #289): erst Registry-fremde Seiten weg, damit die
  # Navigationsziele unten nur noch aus gueltigen Seiten entstehen.
  .registryfremde_seiten_loeschen(output_dir)

  # Scheitert eine Verlaufsseite (praktisch nur I/O), entstehen die uebrigen
  # Seiten trotzdem; eine vorhandene Datei aus einem frueheren Zyklus bleibt
  # dann stehen.
  verlauf_schreiben <- function(keys, ziele) {
    pfade <- vapply(keys, function(key) {
      view <- views[[key]]
      message(sprintf("generate_static_site: rendering %s", view$verlauf_slug))
      tryCatch(
        render_verlauf_page(view, verlauf[[key]], output_dir, now = now, mtime = now,
                            verlauf_ziele = ziele),
        error = function(e) {
          warning(sprintf("generate_static_site: Verlaufsseite %s nicht geschrieben: %s",
                          key, conditionMessage(e)), call. = FALSE)
          NA_character_
        }
      )
    }, character(1))
    pfade[!is.na(pfade)]
  }

  # Die Ziele stehen erst nach dem Schreiben fest. Vorlaeufig: was schon da
  # ist plus was jetzt entsteht. Scheitert dabei eine Seite, die es vorher
  # nicht gab, zeigten die eben geschriebenen ins Leere -- sie werden mit den
  # Zielen aus dem Dateibestand ein zweites Mal geschrieben.
  vorlaeufig <- .verlauf_ziele_aus_bestand(output_dir)
  neu_ziele <- vapply(views[names(verlauf)], function(v) v$verlauf_slug, character(1))
  names(neu_ziele) <- vapply(views[names(verlauf)], function(v) v$slug, character(1))
  vorlaeufig <- c(vorlaeufig, neu_ziele[setdiff(names(neu_ziele), names(vorlaeufig))])
  verlauf_paths <- verlauf_schreiben(names(verlauf), vorlaeufig)
  verlauf_ziele <- .verlauf_ziele_aus_bestand(output_dir)
  if (!setequal(names(verlauf_ziele), names(vorlaeufig))) {
    geschrieben <- names(verlauf)[vapply(names(verlauf), function(k) {
      file.path(output_dir, paste0(views[[k]]$verlauf_slug, ".html")) %in% verlauf_paths
    }, logical(1))]
    verlauf_schreiben(geschrieben, verlauf_ziele)
  }

  # Behaltene Verlaufsseiten (keine Daten oder Schreibfehler in diesem
  # Zyklus) bekommen die aktuelle Navigation; Daten und Zeitstempel bleiben
  # alt, das Stale-Banner kennzeichnet sie.
  alle_views <- league_views()
  for (v in alle_views) {
    if (is.null(v$verlauf_slug) || !(v$slug %in% names(verlauf_ziele))) next
    pfad <- file.path(output_dir, paste0(v$verlauf_slug, ".html"))
    if (!(pfad %in% verlauf_paths)) {
      .navigation_auffrischen(pfad, v$slug, verlauf_ziele)
    }
  }

  chancen_paths <- chancen_seiten_schreiben(chancen[intersect(names(chancen), names(views))],
                                            output_dir, now = now, waittime = waittime)
  chancen_ziele <- .verlauf_ziele_aus_bestand(output_dir, "chancen_slug")

  # Wie bei den Verlaufsseiten: Scheitert eine Ligaseite (etwa an einem
  # kaputten Datensatz des Anbieters), entstehen die uebrigen Seiten
  # trotzdem, und die Datei aus dem letzten guten Zyklus bleibt stehen. Ohne
  # das brach der ganze Zyklus ab, und der Scheduler startete in einer
  # Schleife neu.
  league_paths <- vapply(names(views), function(key) {
    view <- views[[key]]
    message(sprintf("generate_static_site: rendering %s", view$slug))
    tryCatch(
      render_league_page(view, data_env, output_dir, now = now, mtime = now,
                         league_entry = league_data[[key]], view_key = key,
                         verlauf_slug = if (view$slug %in% names(verlauf_ziele)) view$verlauf_slug else NULL,
                         chancen_slug = if (view$slug %in% names(chancen_ziele)) view$chancen_slug else NULL),
      error = function(e) {
        warning(sprintf("generate_static_site: Ligaseite %s nicht geschrieben: %s",
                        key, conditionMessage(e)), call. = FALSE)
        NA_character_
      }
    )
  }, character(1))
  league_paths <- league_paths[!is.na(league_paths)]

  # Ligaseiten ohne Ergebnisse in diesem Zyklus bleiben ebenfalls stehen;
  # auch sie bekommen die aktuelle Navigation (nach einem Registry-Wechsel
  # zeigte ihre alte sonst auf geloeschte Seiten).
  for (key in setdiff(names(alle_views), c(names(views), .AUFSTIEGSSEITE_SLUG))) {
    pfad <- file.path(output_dir, paste0(alle_views[[key]]$slug, ".html"))
    if (file.exists(pfad) && identical(.generierte_seitenart(pfad), "liga")) {
      .navigation_auffrischen(pfad, alle_views[[key]]$slug)
    }
  }

  # Die Aufstiegsseite entsteht nur, wenn wenigstens eine Regionalliga
  # gerendert wurde. Ohne Staffeln waere sie eine leere Seite in der
  # Navigation -- schlechter als keine Seite (alte Fixtures ueber
  # scripts/preview_site.R rendern weiterhin genau vier Seiten, ohne
  # Regionalliga).
  aufstiegsdaten <- .aufstiegsdaten(names(views), data_env, league_data)
  aufstiegs_path <- character(0)
  if (length(aufstiegsdaten) > 0) {
    aufstiegs_view <- .aufstiegsseite_view()
    message(sprintf("generate_static_site: rendering %s", aufstiegs_view$slug))
    aufstiegs_path <- .render_aufstiegsseite(aufstiegs_view, aufstiegsdaten,
                                             output_dir, now = now,
                                             mtime = now)
  }

  # Scheitert nur diese Seite (kaputter Datensatz einer Liga), bleibt die
  # Datei des letzten guten Zyklus stehen -- wie bei den Ligaseiten.
  message("generate_static_site: rendering ", .HINGUCKER_SLUG)
  hingucker_path <- tryCatch(
    .render_hingucker_page(output_dir, views, data_env, league_data,
                           now = now, mtime = now),
    error = function(e) {
      warning(sprintf("generate_static_site: Hingucker-Seite nicht geschrieben: %s",
                      conditionMessage(e)), call. = FALSE)
      character(0)
    }
  )

  message("generate_static_site: rendering methodik")
  methodik_path <- .render_methodik_page(output_dir, now = now, mtime = now)

  paths <- c(unname(league_paths), unname(verlauf_paths), chancen_paths, aufstiegs_path,
             hingucker_path, methodik_path)

  message(sprintf("generate_static_site: wrote %d pages to %s",
                  length(paths), output_dir))
  invisible(paths)
}

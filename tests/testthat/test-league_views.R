# Per-league configuration. The leagues are asymmetric: 3. Liga's promotion
# table comes from Ergebnis3_Aufstieg while its relegation table and heatmap
# come from Ergebnis3. These assertions pin that down.

test_that("Bundesliga is the canonical index page", {
  v <- source_module("league_views")$league_views()$bundesliga
  expect_equal(v$slug, "index")
  expect_equal(v$nav_label, "Bundesliga")
  expect_equal(v$plot_source, "Ergebnis")
  expect_equal(v$teams, 18)
  expect_equal(v$top$labels,
               c("Meister", "Champions League", "Europa League",
                 "Conference League Quali"))
  expect_equal(v$top$filter_cols, 1:6)
  expect_equal(v$bottom$labels, c("Relegation", "Abstieg", "Abstieg gesamt"))
  expect_equal(v$bottom$filter_cols, 16:18)
})

test_that("2. Bundesliga uses Ergebnis2 for every panel", {
  v <- source_module("league_views")$league_views()$zweite_bundesliga
  expect_equal(v$slug, "2-bundesliga")
  expect_equal(v$plot_source, "Ergebnis2")
  expect_equal(v$top$source, "Ergebnis2")
  expect_equal(v$bottom$source, "Ergebnis2")
  expect_equal(v$top$labels,
               c("Aufstieg", "Relegation Bundesliga", "Aufstieg gesamt"))
  expect_equal(v$top$filter_cols, 1:3)
})

test_that("3. Liga draws its top table from Ergebnis3_Aufstieg but its bottom from Ergebnis3", {
  v <- source_module("league_views")$league_views()$dritte_liga
  expect_equal(v$slug, "3-liga")
  expect_equal(v$teams, 20)
  expect_equal(v$plot_source, "Ergebnis3")
  expect_equal(v$top$source, "Ergebnis3_Aufstieg")
  expect_equal(v$bottom$source, "Ergebnis3")
  expect_equal(v$top$labels,
               c("Aufstieg", "Relegation", "Aufstieg gesamt", "DFB-Pokal"))
  expect_equal(v$top$filter_cols, 1:4)
  expect_equal(v$bottom$labels, "Abstieg")
  expect_equal(v$bottom$filter_cols, 17:20)
})

test_that("group matrices have two rows and one column per non-computed label", {
  # ANGEPASST in Phase 5 (Regionalligen live). Bis dahin hatte JEDES Panel
  # jeder Liga eine `groups`-Matrix, weil jedes Panel eine Platzgruppe war.
  #
  # Die Regionalligen brechen das bewusst: Ihre Abstiegszahl steht nicht
  # fest (sie haengt an der 3. Liga, Phase 6), und die
  # Aufstiegswahrscheinlichkeit von Nord und Bayern ist eine Doppelsumme
  # ueber zwei Staffeln (Phase 7). Beides ist keine Summe von Platzspalten
  # und traegt deshalb `computed` statt `groups`. Begruendung ausfuehrlich
  # beim Test "bei Nord und Bayern ist nur die Aufstiegsspalte berechnet"
  # weiter unten.
  #
  # Der Test prueft weiterhin dieselbe Sache -- die Gruppenmatrix passt zu
  # den Labels --, jetzt aber nur fuer die Labels, die wirklich eine
  # Platzgruppe sind. Ein Panel ganz OHNE groups muss dafuer vollstaendig
  # als berechnet ausgewiesen sein; sonst faellt es hier durch.
  views <- source_module("league_views")$league_views()
  for (nm in names(views)) {
    v <- views[[nm]]
    for (panel in c("top", "bottom")) {
      p <- v[[panel]]
      computed <- if (is.null(p$computed)) {
        rep(FALSE, length(p$labels))
      } else {
        rep_len(as.logical(p$computed), length(p$labels))
      }

      if (all(computed)) {
        # Vollstaendig berechnet: keine Platzgruppe, also auch keine
        # Gruppenmatrix -- und erst recht keine, die stillschweigend
        # ignoriert wuerde.
        expect_null(p$groups, info = paste(nm, panel))
        next
      }

      g <- p$groups
      expect_equal(nrow(g), 2, info = paste(nm, panel))
      expect_equal(ncol(g), sum(!computed), info = paste(nm, panel))
      expect_true(all(g[1, ] <= g[2, ]), info = paste(nm, panel))
    }
  }
})

# --- aus test-frauen-ligen-live.R ---
library(testthat)

# --- 2. league_views kennt die Frauen-Ligen ---------------------------------

test_that("die 2. Frauen-Bundesliga hat drei Abstiegsplaetze", {
  # Laut kicker steigen die letzten drei ab; an den Spielplaenen bestaetigt
  # (je drei Absteiger 2024/25 und 2025/26).
  env <- new.env()
  source(test_path("..", "..", "RCode", "league_views.R"), local = env)
  v <- env$league_views()$zweite_frauen_bundesliga

  expect_equal(v$top$labels, "Aufstieg")
  expect_equal(v$bottom$labels, "Abstieg")
  expect_equal(diff(as.vector(v$bottom$groups)) + 1, 3)
})

test_that("die 2. Frauen-Bundesliga zieht ihre Aufstiegstabelle aus dem Sonderlauf", {
  # Ihre Zweitvertretungen duerfen nicht aufsteigen -- dieselbe Asymmetrie
  # wie in der 3. Liga: Aufstiegstabelle aus dem Lauf mit -50-Malus,
  # Heatmap und Abstieg aus der regulaeren Prognose.
  env <- new.env()
  source(test_path("..", "..", "RCode", "league_views.R"), local = env)
  v <- env$league_views()$zweite_frauen_bundesliga

  expect_equal(v$top$source, "Ergebnis_zweite_frauen_bundesliga_aufstieg")
  expect_equal(v$plot_source, "Ergebnis_zweite_frauen_bundesliga")
  expect_equal(v$bottom$source, "Ergebnis_zweite_frauen_bundesliga")
})

# --- aus test-phase5-regionalligen.R ---

# RL_SCHLUESSEL (die fuenf RL in Registry-Reihenfolge) steht in helper-fixtures.R.

# ===========================================================================
# 2. league_views: die fuenf neuen Ansichten
# ===========================================================================

test_that("die Regionalliga-Slugs und nav_labels sind die der Registry", {
  views <- source_module("league_views")$league_views()

  expect_identical(
    unname(vapply(views[RL_SCHLUESSEL], function(v) v$slug, character(1))),
    RL_SLUGS
  )
  expect_identical(
    unname(vapply(views[RL_SCHLUESSEL], function(v) v$nav_label,
                  character(1))),
    c("Nord", "Nordost", "West", "SüdWest", "Bayern")
  )
})

test_that("jede Regionalliga liest Heatmap und Panels aus eigenen Objekten", {
  # Der Generator loest ueber diese Namen auf. Zwei Ligen, die versehentlich
  # dasselbe Objekt lesen, zeigen dieselben Zahlen unter verschiedenen
  # Ueberschriften -- und nichts schlaegt fehl.
  views <- source_module("league_views")$league_views()

  plot_quellen <- vapply(views[RL_SCHLUESSEL],
                         function(v) v$plot_source, character(1))
  expect_identical(
    unname(plot_quellen),
    paste0("Ergebnis_", RL_SCHLUESSEL)
  )
  expect_identical(length(unique(plot_quellen)), 5L)
})

test_that("Nord und Bayern zeigen oben Meister UND Aufstieg getrennt", {
  # 2026/27 haben beide keinen Direktplatz (BFV A&A 2026/27 I. Nr. 1).
  # Eine einzelne Spalte "Aufstieg" ueber P(Platz 1) waere die Aussage
  # "Meister = Aufsteiger" -- und die ist fuer diese beiden falsch. Der
  # Aufstiegswert steht als EXTRA-Wert rechts neben der
  # Meisterwahrscheinlichkeit.
  views <- source_module("league_views")$league_views()

  for (key in RL_AUFSTIEGSSPIELE) {
    v <- views[[key]]
    expect_identical(v$top$labels, c("Meister", "Aufstieg"), info = key)
  }
})

test_that("bei Nord und Bayern ist nur die Aufstiegsspalte berechnet", {
  # Gemischtes Panel: Die Meisterspalte bleibt eine Platzgruppe (Platz 1),
  # die Aufstiegsspalte kommt aus der Doppelsumme. `computed` traegt
  # deshalb einen Eintrag je Label -- steht dort ein einzelnes TRUE, waere
  # auch die Meisterspalte vorberechnet und die Platzgruppe wirkungslos.
  views <- source_module("league_views")$league_views()

  for (key in RL_AUFSTIEGSSPIELE) {
    v <- views[[key]]
    expect_identical(v$top$computed, c(FALSE, TRUE), info = key)
    # Die berechnete Spalte kommt aus einem EIGENEN Objekt, nicht aus der
    # Prognosematrix -- sonst waere es wieder nur eine Platzsumme.
    expect_false(identical(v$top$computed_source, v$plot_source), info = key)
    expect_true(is.character(v$top$computed_source), info = key)
  }
})

# --- 2b. Unten: variable Abstiegsgrenzen ------------------------------------

test_that("keine Regionalliga stellt den Abstieg als feste Platzgruppe dar", {
  # DER FACHLICHE KERN, aber nicht fuer alle fuenf aus demselben Grund.
  #
  # DREI Staffeln haben eine variable Zahl von Abstiegsplaetzen, abhaengig
  # davon, wie viele Drittligisten in die Staffel fallen:
  #   Nord     3-7  (3 + k, dazu 2 statt 3 als Basis, wenn der eigene
  #                  Meister aufsteigt -- die einzige Staffel mit beiden
  #                  Kopplungen)
  #   Nordost  1-2  (1 + k, Schema bis 2)
  #   SuedWest 3-5  (3 + k, Deckel 5)
  # Eine `groups`-Matrix koennte dort nur EINE Zahl behaupten und waere
  # fuer jede andere Auszaehlung falsch, ohne dass etwas fehlschlaegt.
  #
  # WEST und BAYERN sind dagegen KONSTANT (4 bzw. 2) -- sie koppeln nicht
  # an die 3. Liga. Sie stehen aus anderen Gruenden in dieser Gruppe:
  #
  #   West:   Die Zahl ist fest, die Ligagroesse aber nicht (teams_range
  #           16-22). "Die letzten vier" liesse sich nur als NEGATIVE
  #           Grenze c(-4, -1) schreiben -- und genau dort hat dieses
  #           Projekt schon zweimal falsch gerechnet, weil R negative
  #           Indizes als AUSSCHLUSS liest. Die berechnete Spalte loest
  #           die Plaetze gegen die tatsaechliche Teamzahl auf.
  #   Bayern: weist unten ZWEI Groessen aus (Relegation und Abstieg), von
  #           denen die Relegation bewusst nicht aufgeloest wird --
  #           ebenfalls keine reine Platzsumme.
  #
  # Hier stand zuvor "vier der fuenf ... (3-5 / 1-2 / 3-7 / 4-0)". Das
  # "4-0" beschrieb die gegenlaeufige West-Kopplung, die in babc828
  # verworfen wurde.
  views <- source_module("league_views")$league_views()

  for (key in RL_SCHLUESSEL) {
    v <- views[[key]]
    expect_true(isTRUE(v$bottom$computed), info = key)
    expect_null(v$bottom$groups, info = key)
    expect_null(v$bottom$filter_cols, info = key)
  }
})

test_that("die Altligen und Frauen-Ligen behalten ihre Platzgruppen", {
  # Gegenprobe: `computed` ist eine Ausnahme fuer die RL, keine stille
  # Verhaltensaenderung der uebrigen fuenf Ligen.
  views <- source_module("league_views")$league_views()
  alt <- c("bundesliga", "zweite_bundesliga", "dritte_liga",
           "frauen_bundesliga", "zweite_frauen_bundesliga")

  for (key in alt) {
    v <- views[[key]]
    for (panel in c("top", "bottom")) {
      expect_false(isTRUE(v[[panel]]$computed),
                   info = paste(key, panel))
      expect_false(is.null(v[[panel]]$groups), info = paste(key, panel))
    }
  }
})

test_that("vier Staffeln weisen unten nur den Abstieg aus", {
  views <- source_module("league_views")$league_views()

  for (key in setdiff(RL_SCHLUESSEL, "rl_bayern")) {
    expect_identical(views[[key]]$bottom$labels, "Abstieg", info = key)
  }
})

test_that("Bayern weist unten zwei getrennte Baender aus", {
  # "Fuer die Regionalliga Bayern gibt es nach unten nur die
  # Wahrscheinlichkeiten fuer Relegation und direkten Abstieg."
  # (Entscheidung Christoph, 2026-09-06, Modellannahmen 3.)
  #
  # Die Relegation wird NICHT in eine Abstiegswahrscheinlichkeit
  # aufgeloest: Wir simulieren die Bayernligen nicht, jede Gewinnquote
  # waere erfunden. Deshalb zwei Spalten, nicht eine Summe.
  views <- source_module("league_views")$league_views()
  v <- views$rl_bayern

  expect_identical(v$bottom$labels, c("Relegation", "Abstieg"))
})

# --- Die vier Spalten -------------------------------------------------------

test_that("die Aufstiegstabelle traegt genau vier Spalten", {
  # Team, P(Meister), P(Aufstieg), Siegquote. Nicht mehr -- die
  # Paarungsmatrix ist bewusst nicht Teil dieser Seite.
  views <- source_module("league_views")$league_views()
  v <- views[[AUFSTIEGSSEITE_SLUG]]

  expect_identical(v$columns, c("Meister", "Aufstieg", "Siegquote"))
})

test_that("die Aufstiegsseite deckt alle fuenf Staffeln ab", {
  # Auch die drei Direktaufsteiger stehen dort -- die Seite zeigt den
  # ganzen Weg in die 3. Liga, nicht nur die Aufstiegsspiele.
  views <- source_module("league_views")$league_views()
  v <- views[[AUFSTIEGSSEITE_SLUG]]

  expect_identical(v$staffeln, c("Nord", "Nordost", "West", "SuedWest",
                                 "Bayern"))
})

test_that("jede Liga traegt einen eigenen verlauf_slug, die Bundesliga bundesliga-verlauf (#184)", {
  views <- source_module("league_views")$league_views()
  slugs <- vapply(names(views), function(k) views[[k]]$slug, "")
  vs <- vapply(names(views), function(k) {
    v <- views[[k]]$verlauf_slug
    if (is.null(v)) NA_character_ else v
  }, "")
  expect_length(vs, 10)
  expect_false(anyNA(vs))
  expect_identical(unname(vs[["bundesliga"]]), "bundesliga-verlauf")
  andere <- names(vs) != "bundesliga"
  expect_identical(unname(vs[andere]), paste0(unname(slugs[andere]), "-verlauf"))
  expect_false(any(vs %in% c(slugs, "methodik", "rl-aufstieg")))
  expect_null(views[["rl-aufstieg"]]$verlauf_slug)
})

test_that("jede Liga traegt einen chancen_slug, die Aufstiegsseite keinen", {
  views <- source_module("league_views")$league_views()
  cs <- unlist(lapply(unclass(views), function(v) v$chancen_slug))

  expect_identical(cs, c(
    bundesliga = "bundesliga-chancen",
    zweite_bundesliga = "2-bundesliga-chancen",
    dritte_liga = "3-liga-chancen",
    frauen_bundesliga = "frauen-bundesliga-chancen",
    zweite_frauen_bundesliga = "2-frauen-bundesliga-chancen",
    rl_nord = "rl-nord-chancen",
    rl_nordost = "rl-nordost-chancen",
    rl_west = "rl-west-chancen",
    rl_suedwest = "rl-suedwest-chancen",
    rl_bayern = "rl-bayern-chancen"
  ))
  expect_null(views[["rl-aufstieg"]]$chancen_slug)
})

test_that("die Relegationen der Profiligen sind optionale berechnete Spalten", {
  # "Aufstieg gesamt" / "Abstieg gesamt" stehen NEBEN den Platzsummen. Fehlt
  # das Objekt, faellt nur die Spalte weg: computed_optional.
  v <- source_module("league_views")$league_views()
  panels <- list(
    bundesliga = list(v$bundesliga$bottom, "Ergebnis_bundesliga_gesamt",
                      c(FALSE, FALSE, TRUE)),
    zweite_oben = list(v$zweite_bundesliga$top, "Ergebnis_zweite_bundesliga_gesamt",
                       c(FALSE, FALSE, TRUE)),
    zweite_unten = list(v$zweite_bundesliga$bottom, "Ergebnis_zweite_bundesliga_gesamt",
                        c(FALSE, FALSE, TRUE)),
    dritte = list(v$dritte_liga$top, "Ergebnis_dritte_liga_gesamt",
                  c(FALSE, FALSE, TRUE, FALSE))
  )
  for (name in names(panels)) {
    panel <- panels[[name]][[1]]
    expect_true(isTRUE(panel$computed_optional), info = name)
    expect_identical(panel$computed_source, panels[[name]][[2]], info = name)
    expect_identical(as.logical(panel$computed), panels[[name]][[3]], info = name)
    # groups traegt nur die Platzspalten.
    expect_equal(ncol(panel$groups), sum(!panel$computed), info = name)
  }
  # Die Regionalligen bleiben das Gegenteil: dort ist die berechnete Spalte
  # der Inhalt der Seite, nicht optional.
  expect_null(v$rl_nord$top$computed_optional)
})

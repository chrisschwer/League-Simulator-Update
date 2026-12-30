# Production simulation loop. Calls the Rust REST API exclusively
# (issue #77 Phase 1: no in-process C++ fallback).

# Digest of one league's render-relevant fixture fields. Rückblick, Live and
# Ausblick depend on fixture data (status, goals, kickoff), not only on
# simulation results, so any change here warrants a re-render even when no
# simulation ran (issue #154).
.fixtures_render_signature <- function(fixtures) {
  f <- fixtures$fixture
  n <- length(f$id)
  elapsed <- f$status$elapsed
  if (is.null(elapsed)) elapsed <- rep(NA, n)
  goals_home <- fixtures$goals$home
  if (is.null(goals_home)) goals_home <- rep(NA, n)
  goals_away <- fixtures$goals$away
  if (is.null(goals_away)) goals_away <- rep(NA, n)
  paste(f$id, f$date, f$status$short, elapsed, goals_home, goals_away,
        sep = ":", collapse = "|")
}

# Die feststehenden Ergebnisse einer Liga als "id:status:heim:gast" je Spiel.
# Nicht nur die IDs: Eine Torkorrektur und eine Wertung am gruenen Tisch aendern
# die Endtabelle ebenso. Eine Wertung zaehlt erst mit beiden Toren -- ohne sie
# simuliert transform_data() das Spiel weiter. (STATUS_BEENDET und
# STATUS_AWARDED stehen in league_details.R, vom Loop vorher gesourct.)
.fixtures_ergebnis_signatur <- function(fixtures) {
  id <- fixtures$fixture$id
  status <- fixtures$fixture$status$short
  tore <- function(x) if (is.null(x)) rep(NA, length(id)) else x
  heim <- tore(fixtures$goals$home)
  gast <- tore(fixtures$goals$away)
  steht <- status %in% STATUS_BEENDET |
    (status %in% STATUS_AWARDED & !is.na(heim) & !is.na(gast))
  paste(id, status, heim, gast, sep = ":")[steht]
}

update_all_leagues_loop <- function(duration = 480, loops = 31, initial_wait = 0,
                                    n = 10000, saison = "2023",
                                    TeamList_file = "RCode/TeamList_2023.csv",
                                    static_site_dir = Sys.getenv("STATIC_SITE_DIR",
                                                                 "ShinyApp/public"),
                                    full_fetch_mindestens_alle = 3600,
                                    normaltakt = 120,
                                    plan_reduziert = FALSE,
                                    jetzt = Sys.time,
                                    chancen_budget_s = 20) {
  # ZWEI Taktwerte, und der Unterschied ist der Kern von Issue #224.
  #
  # `konservativer_takt` ist der aus dem Tagesplan abgeleitete: Dauer auf
  # Runden verteilt. Er gilt, solange ueber das Kontingent NICHTS bekannt
  # ist. Plante checkAPILimits() nach einem Probe-Timeout nur 9 Runden,
  # sind das 83 Minuten -- und genau so soll der Loop dann auch starten
  # (Entscheidung Christoph zu #224: wer nichts weiss, faehrt langsam).
  #
  # `normaltakt` (120 s) ist der Takt, den der Scheduler eigentlich will.
  # Er ist der Idealwert des Reglers, SOBALD Header vorliegen -- denn dann
  # ist das Kontingent keine Vermutung mehr, sondern gemessen.
  #
  # Am 14.09.2026 fehlte diese Unterscheidung: Der reduzierte Tagesplan war
  # zugleich der Idealwert, und der Loop blieb den ganzen Tag bei 83
  # Minuten, obwohl ab Runde 2 wieder 7.179 freie Requests gemeldet wurden.
  # Ein Frauen-Bundesliga-Spiel um 18:00 fiel in die Luecke.
  if (loops > 1) {
    konservativer_takt <- duration * 60 / (loops - 1)
  } else {
    konservativer_takt <- 0
  }
  waittime <- konservativer_takt

  # Das Ende des Zeitfensters, als Zeitpunkt. `loops` allein ist KEINE
  # Abbruchbedingung mehr, sobald die Wartezeit nachgefuehrt wird: Der
  # Scheduler plant die Rundenzahl aus dem Idealtakt (361 Runden a 2
  # Minuten), und wenn der Regler auf 90 Minuten streckt, liefen dieselben
  # 361 Runden ueber drei Wochen statt bis 23:00. Die Schleife endete bis
  # hierher ausschliesslich daran, dass `seq_len(loops)` erschoepft war --
  # eine Uhr kam in ihr nicht vor.
  #
  # `duration` ist die geplante Fensterlaenge in Minuten und kommt aus
  # calculate_loops() als die bis SCHEDULE_END_MINUTES verbleibende Zeit.
  # Sie war bisher nur Zwischenwert fuer den Idealtakt; jetzt traegt sie
  # auch das Ende.
  #
  # `duration <= 0` heisst "kein Fenster vorgegeben" (die Gating-Tests
  # laufen so) -- dann bleibt `loops` die einzige Grenze, wie gehabt.
  fenster_ende <- if (duration > 0) {
    Sys.time() + duration * 60
  } else {
    NULL
  }

  # Wait initial_wait before starting
  Sys.sleep(initial_wait)

  # Live-poll gating state: the cheap 1-request live check replaces the full
  # fetch (one request per league) on idle iterations. While fixtures are live, every loop
  # fetches so the rendered Live section shows current scores. Ids that
  # leave the live feed go into pending_finished_ids and stay there until a
  # full fetch actually shows them as final: the season endpoint can lag the
  # live feed by seconds (issue #154), so the trigger must re-arm the fetch
  # until the season data has caught up. The safety net covers status
  # changes that bypass "live" (awarded/postponed results, a match frozen
  # at NS at the source): at least one full fetch every
  # `full_fetch_mindestens_alle` SECONDS.
  #
  # Zeit, nicht Runden (Issue #226): Frueher zaehlte das Netz 30 Runden. Seit
  # der Regler (#222) den Takt streckt, wurden daraus bei 5400 s Takt 45
  # Stunden -- laenger als das Tagesfenster, das Netz griff gar nicht mehr.
  # Teurer als eingeplant wird es dadurch nicht: Der Regler rechnet jede
  # Runde ohnehin als Vollabruf (expected_cost_per_loop), und das Netz
  # feuert hoechstens einmal je Runde. `jetzt` ist die Uhr dafuer; die Tests
  # geben sie vor (helper-uhr.R).
  prev_live_ids <- NULL # NULL = unknown (no live poll yet)
  pending_finished_ids <- integer(0)
  letzter_vollabruf <- NULL # Zeitpunkt des letzten ERFOLGREICHEN Vollabrufs

  # Chancen-Verlauf: die Ligen mit Hauptlauf in DIESEM Aufruf (der Speicher
  # selbst ueberlebt den Aufruf) und der Stand der letzten Seitenerzeugung.
  chancen_keys <- character(0)
  letzte_seite <- NULL
  chancen_sammeln <- function(keys, league_data, stand) {
    daten <- lapply(stats::setNames(keys, keys), function(key) {
      tryCatch(chancen_daten(key, league_data[[key]], stand), error = function(e) {
        message(sprintf("Chancen-Verlauf: %s uebersprungen: %s", key, conditionMessage(e)))
        NULL
      })
    })
    Filter(Negate(is.null), daten)
  }

  # Signature of the render-relevant fixture fields behind the last
  # generated site; any change re-renders even without a new simulation.
  last_render_signature <- NULL

  # Source the Rust REST client and assert the server is reachable before doing
  # any work. Phase 1 of issue #77: the production loop now requires Rust;
  # there is no in-process fallback to C++. A missing/broken Rust server fails
  # the scheduler at startup so the operator sees the real problem instead of
  # silent engine substitution.
  source("RCode/rust_integration.R")
  if (!connect_rust_simulator()) {
    stop(sprintf(
      "Rust simulator not available at %s. Check that the Rust server is running before starting the scheduler.",
      Sys.getenv("RUST_API_URL", "http://localhost:8080")
    ))
  }

  # Common R functions needed regardless of engine
  source("RCode/retrieveResults.R")
  source("RCode/rate_limit_takt.R")
  source("RCode/Tabelle.R")
  source("RCode/transform_data.R")
  source("RCode/league_details.R")
  source("RCode/generate_static_site.R")
  source("RCode/league_registry.R")
  source("RCode/staffel_zuordnung.R")
  source("RCode/rl_abstiegskopplung.R")
  source("RCode/aufstiegsspiele.R")
  source("RCode/rl_aufstieg.R")
  source("RCode/rl_verdrahtung.R")
  source("RCode/relegation_2bl.R")
  source("RCode/rl_sperre.R")
  source("RCode/chancen_verlauf.R")

  # Die Ligen dieses Laufs. Reihenfolge = Registry-Reihenfolge und damit
  # Fetch-Reihenfolge; sie ist Vertrag (test-update_all_leagues_loop.R).
  liga_keys <- active_league_keys()
  liga_ids <- stats::setNames(
    vapply(active_leagues(), function(l) l$api_id, character(1)),
    liga_keys
  )

  # Je Liga die Menge feststehender Ergebnisse (.fixtures_ergebnis_signatur())
  # zum Zeitpunkt der letzten Simulation. NULL bis Loop 1 simuliert hat. Ein Mengenvergleich, keine
  # Zaehlung: Zaehlungen koennen zufaellig gleich bleiben, waehrend sich die
  # Fixtures dahinter aendern (issue #154).
  beendet <- stats::setNames(vector("list", length(liga_keys)), liga_keys)

  # Import Team Data. load_team_list() (transform_data.R) prueft dabei die
  # Invarianten, auf die transform_data() baut: Kurznamen eindeutig JE LIGA
  # (plus die Ausnahme zwischen Nord, Nordost und Bayern) und eindeutige
  # TeamIDs. Beide Verstoesse wuerden sonst still zu vertauschten Teams
  # bzw. vervielfachten Spielzeilen fuehren.
  TeamList <- load_team_list(TeamList_file)

  # Initialize result objects to ensure they exist
  # Prognosen je Liga. `dritte_liga_aufstieg` ist kein eigener Ligaslot,
  # sondern der Rang unter den Aufstiegsberechtigten aus dem Lauf der 3. Liga
  # (Zweitvertretungen tragen null, ADR 0009); league_views() loest ihn ueber
  # seinen Namen auf.
  ergebnisse <- list()

  # Die Auszaehlung der Drittliga-Absteiger je Staffel, ueber Loops hinweg
  # aufbewahrt. Sie haengt allein an der 3. Liga: Wurde die frueher simuliert
  # und hat sich seither nicht geaendert, ist ihre Zaehlung nicht veraltet,
  # sondern gueltig. Eine Regionalliga, die spaeter neu simuliert wird, muss
  # deshalb mit genau dieser Zaehlung neu gemischt werden -- die Seite zu
  # ueberspringen waere hier falsch, die Zahlen sind nicht erfunden.
  drittliga_zaehlung <- NULL

  # Kosten einer Runde im ungünstigsten Fall: ein Live-Poll plus ein
  # Vollabruf je Liga. Der Regler rechnet bewusst mit dem Worst Case und
  # nicht mit dem Erfahrungswert aus checkAPILimits() (halbe Ligazahl) --
  # eine Drosselung, die den Fehlerfall unterschaetzt, greift genau dann
  # nicht, wenn sie gebraucht wird: Im Fehlerpfad kostet JEDE Runde den
  # vollen Preis (#204).
  expected_cost_per_loop <- 1 + length(liga_keys)

  # Das `limit` beim Prozessstart -- der Vergleichswert fuer eine
  # Plan-Herabstufung (Issue #190, Stufe 3). NA, bis der erste Request
  # Header geliefert hat.
  limit_bei_start <- NA_real_

  # Die Obergrenze der Schleife. Sie ist NICHT mehr die geplante Rundenzahl
  # (Issue #224): Erholt sich der Takt von 83 Minuten auf 120 Sekunden,
  # waeren die 9 geplanten Runden nach 18 Minuten aufgebraucht und der Tag
  # vorbei -- der Fehler hinge nur am anderen Ende.
  #
  # Was den Tag begrenzt, ist die ZEIT: `fenster_ende`, geprueft am Kopf
  # jeder Runde. Die Zaehlgrenze hier ist deshalb nur noch ein Sicherheitsnetz
  # gegen eine Endlosschleife und wird grosszuegig bemessen: so viele Runden,
  # wie im Normaltakt ueberhaupt ins Fenster passen, plus Reserve.
  #
  # `loops` bleibt massgeblich, wenn kein Fenster vorgegeben ist
  # (`duration <= 0`, so laufen die Gating-Tests) -- dort ist die
  # Rundenzahl weiterhin die einzige und richtige Grenze.
  # Ob `loops` eine Notbremse ist (9 Runden nach einem Probe-Timeout) oder
  # eine Ansage (ein Aufrufer, der genau drei Runden will), laesst sich der
  # Zahl NICHT ansehen -- beide sehen aus wie "wenige Runden auf viel Zeit".
  # Deshalb sagt es der Aufrufer: `plan_reduziert` kommt aus
  # `api_limits_plan_reduziert()` ueber calculate_loops().
  #
  # Ein Heuristik-Versuch ("konservativer Takt langsamer als Normaltakt =
  # Notbremse") war die naheliegende Abkuerzung und falsch: Er haette jeden
  # bewusst duennen Plan zur Notbremse erklaert.
  #
  # Nur ein reduzierter Plan darf sich erholen. `max_runden` ist dann das
  # Sicherheitsnetz gegen eine Endlosschleife -- begrenzt wird der Tag von
  # `fenster_ende`, also von der Zeit.
  max_runden <- if (!isTRUE(plan_reduziert) || is.null(fenster_ende) ||
                      normaltakt <= 0) {
    loops
  } else {
    max(loops, ceiling(duration * 60 / normaltakt) + 2)
  }
  runden_grenze <- loops

  # seq_len statt 1:loops: Bei 0 zaehlt ein Doppelpunkt-Bereich RUECKWAERTS
  # (1, 0) statt leer zu sein (#204).
  for (i in seq_len(max_runden)) {
    # Die wirksame Rundengrenze. Sie steht auf `loops`, bis der Takt sich
    # erholt hat (s. `runden_grenze` oben); danach begrenzt die Zeit.
    if (i > runden_grenze) break

    # --- Wartezeit und Kontingent-Buchfuehrung, am KOPF der Runde --------
    #
    # Die Wartezeit stand bis Issue #204 am ENDE des Rundenkoerpers, hinter
    # dem `next` des Fehlerpfads. Schlug ein Vollabruf fehl, sprang die
    # Schleife daran vorbei und feuerte sofort die naechste Runde -- 11
    # Requests ohne Pause, das Tageskontingent in rund zwei Stunden
    # verbrannt. "Vor Runde i warten" und "nach Runde i-1 warten"
    # bezeichnen denselben Zeitpunkt in der Sequenz, aber vom Kopf aus kann
    # kein `next` die Pause mehr uebergehen.
    #
    # Zugleich der Ort, an dem der Takt nachgefuehrt wird (Issue #190): Der
    # Stand stammt aus den Headern des letzten Produktiv-Requests, also aus
    # der Runde davor -- frischer geht es ohne Extra-Request nicht.
    stand <- api_rate_limit_stand()

    if (is.na(limit_bei_start) && !is.na(stand$limit)) {
      limit_bei_start <- stand$limit
    } else if (!is.na(limit_bei_start) && !is.na(stand$limit) &&
                 stand$limit < limit_bei_start) {
      # Der Fall aus der Ueberschrift von #190: Nicht das Restbudget faellt,
      # das Kontingent selbst wurde herabgestuft. Ohne diese Zeile bliebe
      # das vollstaendig unbemerkt.
      message(sprintf(
        "WARNUNG: API-Limit gefallen -- %s statt %s beim Start. Plan herabgestuft?",
        .takt_zahl(stand$limit), .takt_zahl(limit_bei_start)
      ))
      limit_bei_start <- stand$limit
    }

    # `runden_grenze`, nicht `loops`: Hat der Takt sich erholt, laeuft der
    # Tag ueber die geplante Rundenzahl hinaus -- "Loop 12/9" waere eine
    # verwirrende Zeile. Solange er das nicht hat, steht hier `loops`.
    message(budget_zeile(i, runden_grenze, stand$remaining, stand$limit,
                         stand$reset_seconds))

    # Welcher Idealwert gilt, haengt daran, ob das Kontingent BEKANNT ist
    # (Issue #224). Ohne Header bleibt es beim konservativen Takt aus dem
    # Tagesplan -- wer nichts weiss, faehrt langsam, und ein fehlender
    # Header ist keine Meldung eines vollen Kontingents. Sobald aber ein
    # `remaining` vorliegt, ist der Normaltakt der Massstab, und der Regler
    # entscheidet von dort aus, ob gedrosselt werden muss.
    #
    # Genau das fehlte am 14.09.: Der reduzierte Tagesplan blieb der
    # Idealwert, und der Loop erholte sich nie, obwohl die Header ab Runde 2
    # wieder ein volles Kontingent meldeten.
    # Die Erholung gilt NUR fuer einen reduzierten Plan. Ohne
    # `plan_reduziert` bleibt alles wie zuvor -- die Rundenzahl des
    # Aufrufers ist dann eine Ansage, keine Notbremse.
    kontingent_bekannt <- length(stand$remaining) == 1L && !is.na(stand$remaining)
    erholung_moeglich <- isTRUE(plan_reduziert) && kontingent_bekannt
    ideal_waittime <- if (erholung_moeglich) normaltakt else konservativer_takt

    # Ab hier begrenzt die Zeit den Tag, nicht die Rundenzahl -- sonst
    # waeren die 9 Runden aus dem Vorfall im Normaltakt nach 18 Minuten
    # aufgebraucht (Issue #224).
    if (erholung_moeglich) {
      if (runden_grenze < max_runden) {
        message(sprintf(
          "Loop %d: Kontingent gemessen (%s frei) -- zurueck auf Normaltakt, Tagesende bestimmt jetzt die Uhr.",
          i, .takt_zahl(stand$remaining)
        ))
      }
      runden_grenze <- max_runden
    }

    # `ideal_waittime == 0` heisst: gar keine Pause gewuenscht (duration = 0
    # oder loops = 1). Der Regler bleibt dann aussen vor -- sein
    # Mindesttakt ist eine Untergrenze fuer EINEN gewuenschten Takt, keine
    # Pause, die er einem Lauf ohne Pause aufzwingen darf.
    if (i > 1 && ideal_waittime > 0) {
      regler <- naechste_waittime(
        remaining = stand$remaining,
        limit = stand$limit,
        seconds_until_reset = stand$reset_seconds,
        # Nur die Sekunden bis zum Reset, die im Scheduler-Fenster liegen:
        # Die Nacht kann keine Runden aufnehmen (Issue #224, Punkt 3).
        fenster_sekunden_bis_reset =
          fenster_sekunden(Sys.time(), stand$reset_seconds),
        loops_remaining = loops - i + 1,
        expected_cost_per_loop = expected_cost_per_loop,
        current_waittime = waittime,
        ideal_waittime = ideal_waittime
      )

      if (regler$alarm) {
        message(sprintf(
          "WARNUNG: nur noch %s von %s Requests -- unter %d %% des Kontingents.",
          .takt_zahl(stand$remaining), .takt_zahl(stand$limit), 10L
        ))
      }
      if (!isTRUE(all.equal(regler$waittime, waittime))) {
        message(sprintf(
          "Loop %d: Takt %s auf %.1f Minuten (Ideal %.1f)",
          i, if (regler$waittime > waittime) "gestreckt" else "verkuerzt",
          regler$waittime / 60, ideal_waittime / 60
        ))
      }
      # --- Kontingent erschoepft: gar nicht mehr abrufen ----------------
      #
      # Reicht der Rest nicht mehr fuer eine Runde, reicht Drosseln nicht: Ein
      # gestreckter Takt verbraucht weiter, nur langsamer, und die letzten
      # Requests gingen fuer einzelne Runden drauf statt fuer das, was nach
      # dem Reset kommt. Diese Runde ruft deshalb NICHTS ab -- weder den
      # Live-Poll noch den Vollabruf -- und wartet stattdessen auf den
      # Reset des Kontingents.
      #
      # Der Stopp sitzt VOR dem Live-Poll (der erste Request der Runde,
      # weiter unten): Er muss die Runde ueberspringen, nicht nur
      # verlangsamen. Danach laeuft der Loop normal weiter -- der Reset
      # fuellt das Kontingent, und die naechste Runde ruft wieder ab.
      if (isTRUE(regler$stopp)) {
        # Bis zum Reset, aber nie ueber das Fenster-Ende hinaus. Der
        # Getter schreibt die Frist um die seit der Messung vergangene
        # Zeit fort, sie ist also schon "von jetzt an" gerechnet.
        bis_reset <- stand$reset_seconds
        if (length(bis_reset) != 1L || is.na(bis_reset) || bis_reset < 0) {
          bis_reset <- regler$waittime
        }
        rest_im_fenster <- if (is.null(fenster_ende)) {
          Inf
        } else {
          as.numeric(difftime(fenster_ende, Sys.time(), units = "secs"))
        }

        message(sprintf(
          "WARNUNG: API-Kontingent erschoepft (%s/%s), warte %.0f min bis zum Reset",
          .takt_zahl(stand$remaining), .takt_zahl(stand$limit),
          min(bis_reset, rest_im_fenster) / 60
        ))

        # Liegt der Reset jenseits des Fensters, ist der Tag hier zu Ende:
        # Warten bis 23:00, um dann noch eine Runde zu beginnen, waere
        # sinnlos -- der Scheduler startet ohnehin zum naechsten Fenster.
        if (bis_reset >= rest_im_fenster) {
          message(sprintf(
            "Loop %d: Reset liegt hinter dem Zeitfenster -- Lauf beendet.", i
          ))
          break
        }

        Sys.sleep(bis_reset)
        message(sprintf(
          "Loop %d: Kontingent zurueckgesetzt -- Abrufe werden fortgesetzt.", i
        ))
        next
      }

      waittime <- regler$waittime

      # Das Fenster-Ende schlaegt die Rundenzahl. Wuerde diese Wartezeit
      # ueber 23:00 hinausfuehren, endet der Lauf hier, statt die Runde
      # jenseits des Fensters noch abzuarbeiten -- der Scheduler startet
      # ohnehin zum naechsten Fenster neu. Geprueft wird VOR dem Schlafen:
      # Danach waere die Zeit bereits verbraucht.
      # Eine Sekunde Toleranz: Ein Tagesplan, der das Fenster GENAU
      # ausfuellt (loops - 1 Wartezeiten = duration), ist der Normalfall --
      # calculate_loops() rechnet ihn so aus. Ohne Toleranz entschiede
      # Gleitkomma-Rauschen darueber, ob die letzte Runde noch laeuft, und
      # der Lauf endete mal nach n, mal nach n-1 Runden.
      if (!is.null(fenster_ende) &&
            as.numeric(difftime(Sys.time() + waittime, fenster_ende,
                                units = "secs")) > 1) {
        message(sprintf(
          "Loop %d: Zeitfenster endet vor der naechsten Runde (Wartezeit %.1f min) -- Lauf beendet.",
          i, waittime / 60
        ))
        break
      }

      if (waittime > 0) {
        message(sprintf("Loop %d: Waiting %.1f minutes before this update...",
                        i, waittime / 60))
        Sys.sleep(waittime)
      }
    } else if (!is.null(fenster_ende) && Sys.time() >= fenster_ende) {
      # Auch ohne Regler (ideal_waittime == 0) darf das Fenster nicht
      # ueberschritten werden.
      message(sprintf("Loop %d: Zeitfenster abgelaufen -- Lauf beendet.", i))
      break
    }

    message(sprintf("\n=== Starting loop %d of %d at %s ===", i, loops, format(Sys.time(), "%Y-%m-%d %H:%M:%S")))

    # reset simulation_executed
    simulation_executed <- FALSE

    # Decide whether the full fetch (all leagues) is needed this iteration
    need_full_fetch <- TRUE
    if (i > 1) {
      # Ein GEWORFENER Fehler (DNS, Timeout, Connection refused -- Issue
      # #224, Vorfall 14.09.) wird wie ein NULL-Rueckgabewert behandelt:
      # "kein Live-Wissen diese Runde", Rueckfall auf die Safety-Net-Logik
      # unten (need_full_fetch bleibt TRUE, weil live_ids NULL ist). Vorher
      # war retrieveLiveFixtures() auf dem Produktivpfad ungefangen -- ein
      # throw() riss updateScheduler.R mit (quit(status = 1)).
      live_ids <- tryCatch(
        retrieveLiveFixtures(),
        error = function(e) {
          message(sprintf(
            "Loop %d: live poll fehlgeschlagen (%s), falle auf Vollabruf zurueck",
            i, conditionMessage(e)
          ))
          NULL
        }
      )
      if (is.null(live_ids)) {
        message(sprintf("Loop %d: live poll failed, falling back to full fetch", i))
      } else {
        if (!is.null(prev_live_ids)) {
          pending_finished_ids <- union(
            pending_finished_ids, setdiff(prev_live_ids, live_ids)
          )
        }
        due_safety_fetch <- is.null(letzter_vollabruf) ||
          as.numeric(difftime(jetzt(), letzter_vollabruf, units = "secs")) >=
            full_fetch_mindestens_alle
        # Fetch while anything is live (the Live section shows current
        # scores), while a finished fixture is pending, or when the safety
        # net is due. Only a fully idle loop skips the fetch.
        if (length(live_ids) == 0 && length(pending_finished_ids) == 0 &&
              !due_safety_fetch) {
          need_full_fetch <- FALSE
        }
        prev_live_ids <- live_ids
      }
    }

    if (need_full_fetch) {
      # Fixtures je Liga. Der lapply-Aufruf bleibt bewusst INLINE: Die Tests
      # stubben retrieveResults() gegen die Umgebung dieser Funktion; in eine
      # ausgelagerte Helferfunktion greift der Stub nicht mehr.
      #
      # tryCatch je Liga (Issue #224, Vorfall 14.09.): Ein GEWORFENER Fehler
      # (DNS, Timeout, Connection refused) verhaelt sich jetzt wie ein NULL-
      # Rueckgabewert -- vorher war er auf dem Produktivpfad ungefangen und
      # riss updateScheduler.R mit (quit(status = 1)), waehrend ein blosses
      # NULL laengst durch die #208-Isolation unten abgefangen wurde. Der
      # Grund (conditionMessage(e)) steht im selben Log-Format wie bei einem
      # HTTP-Fehlschlag.
      fixtures <- stats::setNames(
        lapply(liga_ids, function(id) {
          tryCatch(
            retrieveResults(league = id, season = saison),
            error = function(e) {
              message(sprintf(
                "retrieveResults: Liga %s warf einen Fehler: %s",
                id, conditionMessage(e)
              ))
              NULL
            }
          )
        }),
        liga_keys
      )

      # Isolation je Liga (Issue #208): Ein NULL (Abruf fehlgeschlagen, siehe
      # message() mit Statuscode in retrieveResults.R, oder ein geworfener
      # Fehler s. oben) blockiert nur noch DIESE Liga -- vorher sprang die
      # ganze Runde per `next` daran vorbei, egal wie viele der zehn Ligen
      # tatsaechlich betroffen waren. Fehlende Ligen bleiben unten einfach
      # aus, ihre vorherige ergebnisse[[key]]/league_data[[key]] ueberlebt
      # unveraendert -- keine erfundene, aber auch keine geloeschte Seite.
      fetch_failed <- vapply(fixtures, is.null, logical(1))
      if (any(fetch_failed)) {
        for (key in liga_keys[fetch_failed]) {
          message(sprintf(
            "Loop %d: ERROR - Abruf fuer Liga %s fehlgeschlagen, Liga wird diese Runde uebersprungen",
            i, key
          ))
        }
      }
      ok_keys <- liga_keys[!fetch_failed]

      # Scheitert der Abruf fuer ALLE Ligen zugleich, bleibt es beim alten
      # Verhalten (test-update_all_leagues_loop-gating.R pinnt das ausdruecklich, z.B.
      # "a pending finished fixture survives a failed full fetch" und "ein
      # fehlgeschlagener Safety-Fetch setzt den Timer NICHT zurueck"): die
      # ganze Runde faellt aus, pending_finished_ids/beendet/Render bleiben
      # unangetastet, und der naechste Loop versucht es erneut -- inklusive
      # des bekannten Fehlpfad-Kostenproblems (kein Sys.sleep(waittime) bei
      # einem Totalausfall, da das einzige Sys.sleep() am Rundenende steht
      # und `next` hier daran vorbeispringt; Issue #204/#190, bewusst NICHT
      # Teil dieses PRs). Isolation greift erst, wenn WENIGSTENS EINE Liga
      # erfolgreich war; ein Totalausfall ist ja gerade der Fall, in dem es
      # nichts zu isolieren gibt.
      if (length(ok_keys) == 0) {
        message(sprintf("Loop %d: ERROR - One or more API calls failed. Skipping this iteration.", i))
        next
      }

      # Der Safety-Timer haengt am ERFOLG, nicht am Versuch (Issue #128):
      # Die Zuweisung stand frueher vor dem is.null-Check daruber. Ein
      # fehlgeschlagener Sicherheits-Abruf stellte den Zaehler damit
      # zurueck, als waere er gelungen -- das Netz war fuer weitere
      # Netz-Intervall abgeschaltet, genau waehrend die API klemmt.
      #
      # Die Folge der Verschiebung: Im Leerlauf bleibt der Abruf nach einem
      # Fehlschlag faellig und wiederholt sich jede Runde, bis er gelingt.
      # Das ist gewollt -- schnelles Wiederaufsetzen ist in genau diesem
      # Fall das, was man will. Die Rechnung dazu stand hier frueher bei
      # "rund 4.000 der 7.500 Tages-Requests"; sie unterstellte eine
      # Wartezeit, die der Fehlerpfad vor #204 gar nicht erreichte, und ist
      # seit #190 ohnehin keine feste Zahl mehr: Der Takt-Regler streckt
      # den Takt, sobald das Restkontingent knapp wird -- auch und gerade
      # waehrend eines Ausfalls.
      letzter_vollabruf <- jetzt()

      # Resolve pending finished fixtures: an id leaves the set once the
      # season data shows it final (beendet or verschoben), or when no league
      # knows it (guards against an id staying pending forever). One still
      # reported live means the season endpoint lags the live feed (issue
      # #154): keep it pending so the next loop fetches again.
      #
      # NUR ueber fixtures[ok_keys] (Issue #208): Eine diese Runde
      # fehlgeschlagene Liga darf ein pending id nicht faelschlich aufloesen
      # -- sie "kennt" das Fixture in Wahrheit gar nicht weniger als vorher,
      # sie hat schlicht nicht geantwortet.
      if (length(pending_finished_ids) > 0) {
        all_ids <- unlist(lapply(fixtures[ok_keys], function(f) f$fixture$id),
                          use.names = FALSE)
        all_status <- unlist(lapply(fixtures[ok_keys], function(f) f$fixture$status$short),
                             use.names = FALSE)
        # Awarded results (AWD/WO) are final too, though outside the
        # beendet set that drives simulations.
        final_status <- c(STATUS_BEENDET, STATUS_VERSCHOBEN, STATUS_AWARDED)
        final_ids <- all_ids[all_status %in% final_status]
        pending_finished_ids <- pending_finished_ids[
          pending_finished_ids %in% all_ids &
            !(pending_finished_ids %in% final_ids)
        ]
        if (length(pending_finished_ids) > 0) {
          message(sprintf(
            "Loop %d: %d finished fixture(s) not yet final in season data, refetching next loop",
            i, length(pending_finished_ids)
          ))
        }
      }

      # New per-league sets of final results (leer fuer eine Liga ohne
      # Fetch -- s. .fixtures_ergebnis_signatur(NULL); ihr alter beendet[[key]]-
      # Stand bleibt unten unangetastet, weil sie gar nicht erst in ok_keys
      # steht).
      beendet_new <- lapply(fixtures, .fixtures_ergebnis_signatur)

      # transform data. Je Liga per tryCatch isoliert (Issue #208): eine
      # unbekannte Team-ID (transform_data.R) darf nur DIESE Liga aus der
      # Runde nehmen, nicht die Neustart-Schleife fuer alle zehn ausloesen.
      # Der lapply-Aufruf bleibt INLINE (Tests stubben transform_data()
      # gegen diese Funktionsumgebung).
      spielplaene <- list()
      transform_failed <- character(0)
      for (key in ok_keys) {
        spielplan <- tryCatch(
          transform_data(fixtures[[key]], TeamList),
          error = function(e) {
            message(sprintf(
              "Loop %d: ERROR - transform_data() fuer Liga %s fehlgeschlagen: %s. Liga wird diese Runde uebersprungen.",
              i, key, conditionMessage(e)
            ))
            NULL
          }
        )
        if (is.null(spielplan)) {
          transform_failed <- c(transform_failed, key)
          next
        }
        spielplaene[[key]] <- spielplan
      }
      sim_keys <- setdiff(ok_keys, transform_failed)

      # Simulation je Liga. Loop 1 simuliert immer, damit die Objekte
      # existieren; danach nur bei geaenderter Menge beendeter Spiele.
      # Ebenfalls per tryCatch isoliert (Issue #208): ein Rust-Fehler (z.B.
      # /simulate antwortet nicht) darf nur DIESE Liga treffen. Bei einem
      # Fehlschlag bleibt ergebnisse[[key]] auf dem Stand des letzten
      # erfolgreichen Laufs -- kein NULL, keine erfundene Prognose.
      #
      # Die Schleife bleibt INLINE: Die Tests stubben leagueSimulatorRust()
      # gegen die Umgebung dieser Funktion.
      simuliert <- character(0)

      # Reserven mit Erstmannschaft in der 2. Bundesliga (#322): Ob sie
      # aufsteigen duerfen, haengt am Abstieg ihrer Erstmannschaft. Leer, wo
      # die TeamList die Spalten nicht traegt -- dann bleibt alles wie bisher.
      erst_zuordnung <- erstvertretungen_zweite_liga(
        TeamList, liga_ids[["zweite_bundesliga"]]
      )

      for (key in sim_keys) {
        if (!(i == 1 || !setequal(beendet[[key]], beendet_new[[key]]))) {
          next
        }

        spielplan <- spielplaene[[key]]

        sim_ok <- tryCatch({
          message(sprintf(
            "Loop %d: Simulating %s with %d simulations (Rust engine)",
            i, league_name(liga_ids[[key]]), n
          ))
          # Nur die 3. Liga sendet die Staffel-Zuordnung: Sie ist die einzige
          # Liga, deren Absteiger sich auf mehrere Staffeln verteilen. Beide
          # Felder gehoeren zusammen; simulate_league_rust() laesst sie weg,
          # wenn ein Team keine Stammregion hat -- dann bleibt die
          # Auszaehlung aus, statt eine Staffel zu erfinden.
          zuordnung <- NULL
          plaetze <- NULL
          if (identical(key, "dritte_liga")) {
            zuordnung <- rl_group_of_team(spielplan, TeamList)
            plaetze <- rl_relegation_places(liga_ids[[key]])
          }

          # Tormodell je Wechselgemeinschaft (ADR 0004, Issue #205): leere
          # Liste fuer die Herren-Ligen, damit der Rust-Server seine Defaults
          # behaelt (ADR 0002); nur die Frauen-Ligen (82, 1034) weichen ab.
          # Eine Quelle fuer den Lauf dieser Liga, in dem auch die
          # Aufstiegsmasken mitlaufen.
          tormodell <- goal_model_args(liga_ids[[key]])

          # Ligen mit Aufstiegssperre fuer Zweitvertretungen (3. Liga,
          # 2. Frauen-Bundesliga; Registry: has_promotion_restriction())
          # bekommen im SELBEN Lauf eine Maske der Aufstiegsberechtigten.
          # Die Engine zaehlt dann auf derselben Abschlusstabelle den Rang
          # unter den Berechtigten -- das loest den frueheren zweiten Lauf
          # mit -50-Malus ab (ADR 0009) und schliesst die Unschaerfe aus, dass
          # Haupt- und Aufstiegstabelle aus zwei Zufallslaeufen stammen.
          # WELCHE Teams nicht berechtigt sind, sagt die TeamList
          # (Promotion < 0, Aufstiegsverzicht; berechtigung_aus_teamlist()),
          # nicht das Endzeichen des Kurznamens (Issue #196, ADR 0007).
          masken <- NULL
          sperrbar <- NULL
          abstieg_eigen <- FALSE
          if (has_promotion_restriction(liga_ids[[key]])) {
            masken <- list(berechtigung_aus_teamlist(spielplan, TeamList,
                                                     liga_ids[[key]]))
          } else if (!is.null(league_registry()[[key]]$staffel)) {
            # Regionalligen: nur der Aufstiegsverzicht (#320). Die
            # Zweitvertretungs-Sperre gilt dort nicht (ADR 0008, Nachtrag
            # 2026-10-17: keine Erstvertretung spielt in der 3. Liga). Eine
            # Maske nur, wenn jemand verzichtet -- sonst bleibt der Lauf wie
            # er war, und die Seite zeigt P(Aufstieg) = P(Meister).
            berechtigt <- berechtigung_aus_teamlist(spielplan, TeamList,
                                                    liga_ids[[key]],
                                                    mit_sperre = FALSE)
            if (!all(berechtigt)) {
              masken <- list(berechtigt)
            }

            # Dynamische Sperre (#322): Reserven, deren Erstmannschaft in der
            # 2. Bundesliga spielt. Die Engine wertet dieselbe Tabelle unter
            # ALLEN 2^k Sperr-Kombinationen aus; welche Kombination wie
            # wahrscheinlich ist, mischt der RL-Block unten (rl_sperre.R).
            # Dieselben Masken tragen die Abstiegsfolge der Sperre (#331):
            # Verzichtet zusaetzlich jemand, bekommt der Abstieg einen
            # zweiten Satz ohne Verzichts-Basis (sperr_masken_beide()).
            kurznamen <- names(spielplan)[5:ncol(spielplan)]
            sperrbar <- sperrbare_reserven(erst_zuordnung, kurznamen, liga_ids[[key]])
            if (nrow(sperrbar) > 0L) {
              if (nrow(sperrbar) > 8L) {
                stop("mehr als 8 sperrbare Reserven in einer Staffel: ",
                     paste(sperrbar$reserve, collapse = ", "))
              }
              beide <- sperr_masken_beide(berechtigt, kurznamen, sperrbar$reserve)
              masken <- beide$masken
              abstieg_eigen <- beide$abstieg_eigen
            } else {
              sperrbar <- NULL
            }
          }

          # Die 2. Bundesliga zaehlt zusaetzlich, in welcher Klasse die
          # Erstmannschaften der Reserven gemeinsam enden (direkter Abstieg,
          # Relegationsplatz, sonst) -- Grundlage von P(S).
          verfolgt <- NULL
          if (identical(key, "zweite_bundesliga") && nrow(erst_zuordnung) > 0L) {
            verfolgt <- unique(erst_zuordnung$erst[
              erst_zuordnung$erst %in% names(spielplan)[5:ncol(spielplan)]
            ])
            if (length(verfolgt) == 0L) verfolgt <- NULL
          }

          # Ligen mit Chancen-Seite rechnen mit festem Seed aus ihren Eingaben:
          # Der letzte Punkt des Verlaufs IST diese Prognose, und nach einem
          # Neustart muss dieselbe herauskommen.
          seed <- NULL
          if (!is.null(league_views()[[key]]$chancen_slug)) {
            seed <- sim_seed(sim_schluessel(spielplan, n, tormodell, masken))
          }

          ergebnisse[[key]] <- leagueSimulatorRust(
            spielplan, n = n, seed = seed,
            groupOfTeam = zuordnung, relegationPlaces = plaetze,
            toreSlope = tormodell$tore_slope, toreIntercept = tormodell$tore_intercept,
            eligibilityMasks = masken,
            trackedTeams = verfolgt,
            trackedDirectPlaces = if (is.null(verfolgt)) NULL else rl_relegation_places(liga_ids[[key]]),
            trackedPlayoffPlaces = if (is.null(verfolgt)) NULL else 1L
          )
          if (!is.null(sperrbar)) {
            # Aufstiegs- und Abstiegsmasken auseinandernehmen (#331); ohne
            # Verzicht sind es dieselben 2^k Matrizen.
            ergebnisse[[key]] <- sperr_masken_trennen(
              ergebnisse[[key]], nrow(sperrbar), abstieg_eigen
            )
            # Welche Reserven in welcher Reihenfolge hinter den Masken stehen:
            # bleibt an der Prognose, weil sie Runden ueberlebt, in denen die
            # Staffel nicht neu simuliert wird.
            attr(ergebnisse[[key]], "sperr_reserven") <- sperrbar$reserve
            attr(ergebnisse[[key]], "sperr_erst") <- sperrbar$erst
          }
          beendet[[key]] <- beendet_new[[key]]

          # Grundlage des Chancen-Verlaufs ist genau dieser Lauf. Scheitert das
          # Festhalten, fehlt nur die Chancen-Seite, nicht die Prognose.
          if (!is.null(seed)) {
            tryCatch(
              chancen_hauptlauf_merken(key, fixtures[[key]], TeamList, ergebnisse[[key]], n),
              error = function(e) {
                message(sprintf("Loop %d: Chancen-Verlauf %s uebersprungen: %s",
                                i, key, conditionMessage(e)))
              }
            )
            chancen_keys <- union(chancen_keys, key)
          }

          # Die Zaehlung ueberlebt den Loop (s. oben) -- aber nur, wenn die
          # 3. Liga sie diesmal wirklich geliefert hat. Ein NULL hier wuerde
          # sonst eine gueltige Zaehlung aus einem frueheren Lauf loeschen.
          if (identical(key, "dritte_liga")) {
            neue_zaehlung <- attr(ergebnisse[[key]], "relegation_group_counts")
            if (!is.null(neue_zaehlung)) {
              drittliga_zaehlung <- neue_zaehlung
            }
          }

          # Die Aufstiegstabelle ("<key>_aufstieg") ist der Rang unter den
          # Berechtigten aus demselben Lauf. (Bei den Regionalligen traegt
          # derselbe Name die BERECHNETE Aufstiegsspalte aus
          # rl_aufstiegsprognose(); deshalb duerfen sie hier nie hinein.
          # test-league_registry.R pinnt, dass sie keine `restrictions`
          # tragen.)
          if (!is.null(masken) && has_promotion_restriction(liga_ids[[key]])) {
            rang <- attr(ergebnisse[[key]], "eligible_rank_probabilities")[[1]]
            if (is.null(rang)) {
              stop("Engine lieferte keinen Rang unter den Berechtigten fuer ", key)
            }
            ergebnisse[[paste0(key, "_aufstieg")]] <- rang
          }

          TRUE
        }, error = function(e) {
          message(sprintf(
            "Loop %d: ERROR - Simulation fuer Liga %s fehlgeschlagen: %s. Vorherige Prognose bleibt bestehen.",
            i, key, conditionMessage(e)
          ))
          FALSE
        })

        if (isTRUE(sim_ok)) {
          simulation_executed <- TRUE
          simuliert <- c(simuliert, key)
        }
      }

      # --- Relegationen der Profiligen: "Aufstieg/Abstieg gesamt" ---------
      #
      # Bundesliga 16. gegen 2. Bundesliga 3. und 2. Bundesliga 16. gegen
      # 3. Liga 3. (RCode/relegation_2bl.R). Eine Rechnung auf vorhandenen
      # Ergebnissen, keine weitere /simulate-Anfrage -- aber mehrere hundert
      # /match-preview-Aufrufe fuer die Tor-Raten. Deshalb nur, wenn eine der
      # drei Ligen diese Runde neu simuliert wurde; sonst aendert sich an der
      # Rechnung nichts.
      #
      # Alle drei Spielplaene muessen DIESE Runde da sein (sonst fehlt die
      # aktuelle ELO). Fehlt eine oder scheitert die Rechnung, bleibt die
      # Spalte der letzten Runde stehen -- und fehlt sie ganz, entfaellt nur
      # die Spalte, nicht die Seite (computed_optional in league_views()).
      rel_keys <- c("bundesliga", "zweite_bundesliga", "dritte_liga")
      if (length(intersect(simuliert, rel_keys)) > 0 &&
            all(rel_keys %in% names(spielplaene))) {
        tryCatch({
          rel_prognosen <- list(
            bundesliga = ergebnisse[["bundesliga"]],
            zweite_bundesliga = ergebnisse[["zweite_bundesliga"]],
            # Der berechtigte Dritte der 3. Liga: Rang unter den
            # Berechtigten, Zweitvertretungen tragen dort Nullzeilen.
            dritte_liga = ergebnisse[["dritte_liga_aufstieg"]]
          )
          rel_elos <- lapply(stats::setNames(rel_keys, rel_keys), function(k) {
            rl_aktuelle_elo(spielplaene[[k]], goal_model_args(liga_ids[[k]]))
          })
          # rl_aktuelle_elo() faengt Serverfehler selbst ab und gibt NULL
          # zurueck -- der error-Zweig unten springt dann nicht an. Ohne diese
          # Meldung bliebe eine Spalte unbemerkt veraltet.
          for (k in rel_keys) {
            if (is.null(rel_elos[[k]])) {
              message(sprintf(
                paste0("Loop %d: Relegationen der Profiligen: keine aktuelle ",
                       "ELO fuer %s -- die betroffenen Spalten bleiben auf ",
                       "dem Stand der letzten Runde."),
                i, k
              ))
            }
          }
          rel_tormodell <- lapply(stats::setNames(rel_keys, rel_keys), function(k) {
            goal_model_args(liga_ids[[k]])
          })
          rel_spalten <- relegation_spalten(rel_prognosen, rel_elos,
                                            tore_args = rel_tormodell)
          for (k in names(rel_spalten)) {
            ergebnisse[[paste0(k, "_gesamt")]] <- relegation_spalten_ergaenzen(
              rel_spalten[[k]], ergebnisse[[paste0(k, "_gesamt")]]
            )
          }
        }, error = function(e) {
          message(sprintf(
            "Loop %d: Relegationen der Profiligen uebersprungen: %s",
            i, conditionMessage(e)
          ))
        })
      }

      # --- Regionalligen: Abstiegs- und Aufstiegsspalten ------------------
      #
      # Beide Spalten sind RECHNUNGEN auf vorhandenen Ergebnissen, keine
      # weiteren Simulationen -- die Zahl der /simulate-Aufrufe je Runde
      # bleibt unveraendert.
      #
      # Sie werden in jedem Render neu gebildet, nicht nur wenn ihre eigene
      # Staffel simuliert wurde: Die Aufstiegsspalte einer Playoff-Staffel
      # ist eine Doppelsumme ueber BEIDE Staffeln. Simuliert der Loop nur
      # Nord neu, aendert sich Bayerns Aufstiegswahrscheinlichkeit mit --
      # ohne dass Bayern selbst neu gerechnet wurde.
      #
      # Reihenfolge: erst Aufstieg, dann Abstieg. Nords Absteigerzahl haengt
      # am eigenen Meisteraufstieg (NFV-SpO Par. 6 Abs. 3 a.E.), und die
      # Zahl steht erst, wenn die Aufstiegsspalte da ist.
      rl_keys <- Filter(function(k) !is.null(league_registry()[[k]]$staffel),
                        liga_keys)
      if (length(rl_keys) > 0) {
        rl_staffel <- stats::setNames(
          vapply(rl_keys, function(k) league_registry()[[k]]$staffel, character(1)),
          rl_keys
        )

        # Welche zwei Staffeln die Aufstiegsspiele bestreiten, sagt die
        # Rotation der Saison -- nicht eine Liste von Namen hier. Ist die
        # Saison nicht belegt, bleibt playoff leer und der ganze Block
        # entfaellt still.
        playoff <- tryCatch(aufstiegsmodus(saison)$playoff,
                            error = function(e) character(0))

        # Prognosen der Playoff-Staffeln: der HAUPTLAUF, derselbe, aus dem
        # die Meisterspalte der Aufstiegsseite kommt (#291). Einen
        # Malus-Lauf gibt es fuer die Regionalligen nicht mehr (ADR 0008,
        # Nachtrag 2026-10-17). Aufstieg <= Meister gilt dabei nur, solange
        # niemand verzichtet; mit Verzicht erbt der naechste Berechtigte
        # (ADR 0009), und die Siegquote rechnet auf P(erster Berechtigter).
        # Dynamische Aufstiegssperre (#322): P(S) aus dem Abstieg der
        # Erstmannschaften. Jede Runde neu gemischt, nicht nur wenn die
        # Staffel simuliert wurde -- die Gewichte aendern sich mit der
        # 2. Bundesliga und der 3. Liga. Die Rohprognose in `ergebnisse`
        # (Liste der 2^k Masken) bleibt dafuer unberuehrt.
        sperre <- NULL
        tryCatch({
          muster <- attr(ergebnisse[["zweite_bundesliga"]], "tracked_class_patterns")
          p_nieder <- attr(ergebnisse[["zweite_bundesliga_gesamt"]], "p_abstieg_niederlage")
          if (!is.null(muster) && !is.null(p_nieder)) {
            sperre <- list(verteilung = sperrverteilung(muster, p_nieder), erst = list())
          } else if (!is.null(muster) || any(vapply(rl_keys, function(k) {
            !is.null(attr(ergebnisse[[k]], "sperr_reserven"))
          }, logical(1)))) {
            message(sprintf(
              paste0("Loop %d: dynamische Aufstiegssperre: keine Abstiegsverteilung ",
                     "der 2. Bundesliga bzw. keine Relegationsquote -- die Staffeln ",
                     "rechnen ohne die Sperre."), i
            ))
          }
        }, error = function(e) {
          message(sprintf(
            "Loop %d: dynamische Aufstiegssperre uebersprungen: %s",
            i, conditionMessage(e)
          ))
        })

        # Die Prognose einer Staffel mit eingemischter Sperre (oder die
        # Rohprognose, wo es keine gibt).
        gemischt <- function(k) {
          prognose <- ergebnisse[[k]]
          reserven <- attr(prognose, "sperr_reserven")
          erst <- attr(prognose, "sperr_erst")
          if (is.null(sperre) || is.null(reserven)) {
            return(prognose)
          }
          sperre$erst[[rl_staffel[[k]]]] <<- erst
          mit_sperrmischung(
            prognose,
            sperr_gewichte(sperre$verteilung, erst),
            risiko = sperr_risiko(sperre$verteilung, reserven, erst)
          )
        }

        prognosen <- list()
        aktuelle_elos <- list()
        for (k in rl_keys[rl_staffel[rl_keys] %in% playoff]) {
          prognose <- ergebnisse[[k]]
          if (is.null(prognose) || is.null(rownames(as.matrix(prognose)))) {
            next
          }
          prognosen[[rl_staffel[[k]]]] <- tryCatch(gemischt(k), error = function(e) {
            message(sprintf("Loop %d: Sperre fuer %s uebersprungen: %s", i, k,
                            conditionMessage(e)))
            prognose
          })
          # spielplaene[[k]] fehlt, wenn k diese Runde nicht erfolgreich
          # abgerufen/transformiert wurde (Issue #208-Isolation) -- die alte
          # Prognose bleibt dann stehen (s. oben), nur die aktuelle ELO fuer
          # die Siegquote fehlt fuer diese Runde.
          if (is.null(spielplaene[[k]])) {
            next
          }
          # Ein Aufruf von /league-details je Playoff-Staffel, und nur fuer
          # sie: Die Direktaufsteiger brauchen keine Zweikampfquote, also
          # auch keine aktuelle ELO.
          elo <- rl_aktuelle_elo(spielplaene[[k]], goal_model_args(liga_ids[[k]]))
          if (!is.null(elo)) {
            aktuelle_elos[[rl_staffel[[k]]]] <- elo
          }
        }

        aufstiegsspalten <- rl_aufstiegsspalten(
          prognosen, aktuelle_elos, saison, sperre = sperre
        )
        for (k in rl_keys) {
          spalte <- aufstiegsspalten[[rl_staffel[[k]]]]
          if (!is.null(spalte)) {
            ergebnisse[[paste0(k, "_aufstieg")]] <- spalte
          }
        }

        # Direktstaffeln mit Aufstiegsverzicht: Aufstieg = P(erster
        # Berechtigter) statt P(Meister) (#320). Nur fuer Staffeln, in denen
        # tatsaechlich jemand verzichtet.
        direkt_prognosen <- list()
        for (k in rl_keys) {
          if (!is.null(ergebnisse[[k]])) {
            direkt_prognosen[[rl_staffel[[k]]]] <- tryCatch(gemischt(k), error = function(e) {
              message(sprintf("Loop %d: Sperre fuer %s uebersprungen: %s", i, k,
                              conditionMessage(e)))
              ergebnisse[[k]]
            })
          }
        }
        direktspalten <- rl_direktaufstiegsspalten(direkt_prognosen, saison)
        for (k in rl_keys) {
          spalte <- direktspalten[[rl_staffel[[k]]]]
          if (!is.null(spalte)) {
            ergebnisse[[paste0(k, "_aufstieg")]] <- spalte
          }
        }

        # Ohne Zaehlung der 3. Liga gibt es keine Abstiegsspalte -- und
        # zwar gar keine, statt einer aus dem Nichts gebauten. Der
        # Generator ueberspringt die RL-Seiten dann von selbst.
        if (!is.null(drittliga_zaehlung)) {
          for (k in rl_keys) {
            prognose <- ergebnisse[[k]]
            if (is.null(prognose) || is.null(rownames(as.matrix(prognose)))) {
              next
            }
            # P(Meister steigt auf) nur fuer Nord; die Kopplung wirkt nur
            # dort (bei Bayern stellt der Aufstieg die Sollstaerke her,
            # statt sie zu unterschreiten).
            p_meister <- 0
            if (identical(rl_staffel[[k]], "Nord")) {
              eigene <- ergebnisse[[paste0(k, "_aufstieg")]]
              if (is.null(eigene)) next
              p_meister <- sum(eigene$Aufstieg)
            }
            # Abstiegsfolge der Sperre (#331): Gesperrte Reserven ruecken ans
            # Tabellenende. Aus der ROHPROGNOSE gelesen (Liste der 2^k
            # Masken), nicht aus der gemischten. Fehlt die Sperrverteilung,
            # rechnet die Staffel wie ohne Sperre -- die Meldung dazu steht
            # schon oben; ein Fehler hier faellt genauso zurueck wie beim
            # Aufstieg.
            sperre_k <- tryCatch(
              sperre_fuer_abstieg(prognose, sperre$verteilung),
              error = function(e) {
                message(sprintf("Loop %d: Sperre fuer %s uebersprungen: %s", i, k,
                                conditionMessage(e)))
                NULL
              }
            )
            # An dieser Stelle sind die Voraussetzungen bereits geprueft:
            # Zaehlung vorhanden, Prognose vorhanden, Staffel bekannt. Ein
            # Fehler ist hier also KEIN erwartbarer Zustand (wie eine
            # unbelegte Saison oder ein Team ohne Region), sondern ein
            # echter Defekt -- und der darf nicht lautlos zu einer fehlenden
            # Seite werden. Die Seite entfaellt trotzdem, statt den Lauf zu
            # stoppen; aber der Grund steht im Log.
            spalte <- tryCatch(
              rl_abstiegsprognose(rl_staffel[[k]], prognose, drittliga_zaehlung,
                                  p_meister_aufstieg = p_meister,
                                  sperre = sperre_k),
              error = function(e) {
                message(sprintf(
                  "Abstiegskopplung %s uebersprungen: %s",
                  rl_staffel[[k]], conditionMessage(e)
                ))
                NULL
              }
            )
            if (!is.null(spalte)) {
              ergebnisse[[paste0(k, "_abstieg")]] <- spalte
            }
          }
        }
      }

      # Regenerate the static site if simulations have been executed OR any
      # render-relevant fixture field changed (issue #154): Rückblick, Live
      # and Ausblick follow the fixture data, not only simulation results.
      #
      # Fuer eine diese Runde fehlgeschlagene Liga (Issue #208) steht statt
      # ihrer echten (fehlenden) Fixtures ein stabiler Platzhalter im
      # Signatur-String: .fixtures_render_signature(NULL) waere "" und liesse
      # eine Liga, die vorher Fixtures hatte, wie eine echte Aenderung
      # aussehen -- ein Re-Render, obwohl sich nichts an den TATSAECHLICHEN
      # Daten geaendert hat, nur der Abruf diesmal ausblieb. Der Platzhalter
      # haelt den Beitrag dieser Liga zur Signatur konstant, solange sie
      # ausfaellt, und macht ihn erst wieder von echten Daten abhaengig,
      # sobald der naechste Abruf gelingt.
      fixture_sig <- vapply(liga_keys, function(key) {
        if (key %in% ok_keys) .fixtures_render_signature(fixtures[[key]]) else "<fetch-failed>"
      }, character(1))
      render_signature <- paste(fixture_sig, collapse = "~")
      fixtures_changed <- !identical(render_signature, last_render_signature)

      if ((simulation_executed || fixtures_changed) && length(ergebnisse) > 0) {
        if (simulation_executed) {
          message(sprintf("Loop %d: Regenerating static site with new results", i))
        } else {
          message(sprintf("Loop %d: Fixture data changed, re-rendering static site", i))
        }

        # Phase 4a: build the Ligatabelle/ELO section data per league. Errors
        # (endpoint down, parse failure, ...) are handled inside
        # build_league_page_data(), which returns NULL with a warning; the
        # page then degrades to the Phase-3 layout for that league.
        # Die Namen sind die Registry-Schluessel und zugleich die von
        # league_views(); der Generator indiziert league_data[[key]] damit.
        league_data <- stats::setNames(
          lapply(liga_keys, function(key) {
            build_league_page_data(fixtures[[key]], TeamList,
                                   tormodell = goal_model_args(liga_ids[[key]]))
          }),
          liga_keys
        )

        # Der aktuelle Takt geht mit in die Seite: Weicht er vom Normaltakt
        # ab, nennt der Seitenfuss das (Issue #224). Am 14.09. zeigte die
        # Seite "Letztes Update 18:51" und sah damit aus wie eine, die
        # gleich wieder aktualisiert wird -- tatsaechlich kam die naechste
        # erst um 20:15. Der Stale-Banner greift erst nach 24 Stunden.
        letzte_seite <- list(league_data = league_data, stand = Sys.time(), waittime = waittime)
        generate_static_site(output_dir = static_site_dir,
                             league_data = league_data,
                             ergebnisse = ergebnisse,
                             now = letzte_seite$stand,
                             waittime = waittime,
                             chancen = chancen_sammeln(chancen_keys, league_data, letzte_seite$stand))
        last_render_signature <- render_signature
      } else {
        message(sprintf("Loop %d: No updates needed, skipping site generation", i))
      }
    } else {
      message(sprintf(
        "Loop %d: idle (no live fixtures, nothing pending) - skipping full fetch",
        i
      ))
    }

    # Chancen-Verlauf NACH dem Rendern auffuellen, auch in Leerlaufrunden:
    # Die Seite steht schon, fehlende Punkte erscheinen als Luecke. Die neu
    # geschriebenen Seiten behalten den Stand der letzten Seitenerzeugung.
    tryCatch({
      geaendert <- chancen_nachrechnen(budget_s = chancen_budget_s)
      if (length(geaendert) > 0 && !is.null(letzte_seite)) {
        chancen_seiten_schreiben(
          chancen_sammeln(intersect(geaendert, chancen_keys), letzte_seite$league_data, letzte_seite$stand),
          static_site_dir, now = letzte_seite$stand, waittime = letzte_seite$waittime
        )
      }
    }, error = function(e) {
      message(sprintf("Loop %d: Chancen-Verlauf uebersprungen: %s", i, conditionMessage(e)))
    })

    # Kein Sys.sleep() mehr am Rundenende: Die Wartezeit steht am KOPF der
    # naechsten Runde (s. dort). Derselbe Zeitpunkt in der Sequenz, aber
    # unerreichbar fuer ein `next` aus dem Fehlerpfad (#204).
  }

  message(sprintf("\n=== Completed all %d loops at %s ===", loops, format(Sys.time(), "%Y-%m-%d %H:%M:%S")))
}

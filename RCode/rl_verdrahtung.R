# Verdrahtung der Regionalligen im Update-Loop.
#
# Die Rechenmodule stehen laengst (rl_abstiegskopplung.R, rl_aufstieg.R,
# aufstiegsspiele.R). Hier steht nur die Kette dazwischen: welche Matrix,
# welche Zaehlung und welche ELO in welche Funktion gehen.
#
# EINE ENTWURFSENTSCHEIDUNG BESTIMMT DIESE DATEI: Jede Voraussetzung kann
# fehlen, und dann wird still uebersprungen. Der Loop laeuft in Tests und im
# Betrieb mit Saisons ohne belegte Aufstiegsrotation, mit TeamLists ohne
# Spalte Region, mit Prognosematrizen ohne Zeilennamen und mit Ligen, deren
# Teams gar nicht in der TeamList stehen. Nichts davon darf den Zyklus
# abbrechen -- eine Seite ohne RL-Panel ist besser als keine Seite. Die
# strengen Pruefungen der Rechenmodule bleiben trotzdem in Kraft: Sie fangen
# den Fall, dass die Voraussetzungen DA sind und trotzdem nicht passen.
#
# Deshalb wird hier `tryCatch(..., error = ...)` benutzt, wo sonst in diesem
# Projekt eine Meldung stuende. Es ist keine Schlamperei, sondern die
# Entscheidung 3 der Vorgabe: Der Generator ueberspringt die RL-Seiten
# ohnehin, sobald ihre Objekte fehlen -- das ist das dokumentierte Verhalten
# und die sichtbare Folge.

# Setzt die Registry, die Views, die Staffel-Zuordnung und die drei
# Rechenmodule voraus; der Loop sourct sie vor dem ersten Aufruf.

#' Staffel-Zuordnung der 3. Liga in SPIELPLAN-Reihenfolge.
#'
#' Die Engine ordnet ueber die Position zu -- `group_of_team[i]` gehoert zum
#' i-ten Team des Spielplans, nicht zur i-ten Zeile der TeamList. Beide
#' Reihenfolgen unterscheiden sich in der Regel, und eine Verwechslung
#' zaehlte die Absteiger der falschen Staffel zu, ohne dass etwas
#' fehlschlaegt.
#'
#' AUF DIE LIGA FILTERN, NICHT DIE GANZE TEAMLIST WEITERGEBEN: Kuerzel sind
#' nur innerhalb einer Liga eindeutig ("FCH" = Heidenheim in Liga 79, Hansa
#' Rostock in Liga 80). Ungefiltert loeste match() in group_of_team() still
#' den falschen Verein auf; Rostocks Abstiegsrisiko landete bei SuedWest
#' statt Nordost, und an der Regionalliga Nordost fehlte die Abstiegszone
#' auf Platz 17. Begruendung im Detail bei group_of_team().
#'
#' @param spielplan Der Simulations-Data-Frame: vier Spielspalten, dann je
#'   Team eine ELO-Spalte. Ihre Namen sind die Kurznamen in Spielplan-
#'   Reihenfolge.
#' @param teams TeamList mit den Spalten ShortText und Region.
#' @param liga Liga-ID, auf die `teams` gefiltert wird (Default "80" -- die
#'   3. Liga ist die einzige Liga, deren Absteiger sich auf mehrere Staffeln
#'   verteilen).
#' @return Integer-Vektor je Team, oder NULL, wenn die Zuordnung nicht
#'   herzustellen ist (keine Spalte Region, Team ausserhalb der TeamList,
#'   unbekannte Region). NULL heisst: nichts senden.
rl_group_of_team <- function(spielplan, teams, liga = "80") {
  if (is.null(teams$Region)) {
    return(NULL)
  }

  # Die Spalte heisst League und traegt die ID als Zahl oder String; beides
  # ueber as.character verglichen, damit "80" und 80 gleich behandelt werden.
  if (!is.null(teams$League)) {
    teams <- teams[as.character(teams$League) == as.character(liga), ]
  }

  kurznamen <- names(spielplan)[5:ncol(spielplan)]

  # Ein Team ohne Stammregion liefert NA. simulate_league_rust() laesst die
  # Felder dann von sich aus weg -- eine halbe Zuordnung waere schlimmer als
  # keine.
  tryCatch(group_of_team(kurznamen, teams), error = function(e) NULL)
}

#' Abstiegsplaetze der 3. Liga, wie die Engine sie auszaehlen soll.
#'
#' Aus der Registry statt als Literal: Die Zahl steht dort schon
#' (relegation_slots), und zwei Quellen liefen frueher oder spaeter
#' auseinander.
rl_relegation_places <- function(id = "80") {
  eintrag <- league_by_id(id)
  if (is.null(eintrag) || is.null(eintrag$relegation_slots)) {
    return(NULL)
  }
  as.integer(eintrag$relegation_slots)
}

#' Aktuelle ELO einer Liga nach den gespielten Partien.
#'
#' WARUM NICHT DIE START-ELO: Aufstiegsspiel und Prognose muessen denselben
#' ELO-Stand sehen. Ein Team, das sich ueber die Saison verbessert hat, ist
#' auch im Playoff staerker; mit der Start-ELO aus der TeamList stuende auf
#' der Aufstiegsseite die Staerke vom Saisonbeginn.
#'
#' Die Quelle ist derselbe Spielplan, der in die Simulation geht, und
#' derselbe Endpunkt wie in der Kalibrierung (elo_calibration.R,
#' calibration_walk()). Beides zusammen heisst: Der ELO-Walk laeuft an genau
#' einer Stelle, im Rust-Server (ADR 0002).
#'
#' @param spielplan Simulations-Data-Frame wie bei rl_group_of_team().
#' @param tormodell Liste aus goal_model_args() -- leer, wo die Defaults des
#'   Servers gelten.
#' @return Benannter numerischer Vektor Kurzname -> ELO, oder NULL.
rl_aktuelle_elo <- function(spielplan, tormodell = list(),
                            base_url = Sys.getenv("RUST_API_URL",
                                                  "http://localhost:8080")) {
  kurznamen <- names(spielplan)[5:ncol(spielplan)]
  start_elo <- as.numeric(spielplan[1, 5:ncol(spielplan)])

  # Die Engine indiziert 1-basiert ueber die Position in team_names; Tore
  # eines noch nicht gespielten Spiels sind NULL, nicht NA.
  idx <- function(namen) match(as.character(namen), kurznamen)
  heim <- idx(spielplan$TeamHeim)
  gast <- idx(spielplan$TeamGast)
  if (anyNA(heim) || anyNA(gast)) {
    return(NULL)
  }

  schedule <- lapply(seq_len(nrow(spielplan)), function(i) {
    tore_h <- spielplan$ToreHeim[[i]]
    tore_g <- spielplan$ToreGast[[i]]
    if (is.na(tore_h) || is.na(tore_g)) {
      list(heim[[i]], gast[[i]], NULL, NULL)
    } else {
      list(heim[[i]], gast[[i]], as.integer(tore_h), as.integer(tore_g))
    }
  })

  payload <- c(
    list(
      schedule = schedule,
      elo_values = start_elo,
      # team_names ist nicht Zierde: Ohne sie waere die Antwort der Engine
      # nicht den Teams zuzuordnen, und die Zuordnung ueber die Position
      # allein ist genau die Verwechslung, die dieses Projekt schon
      # zweimal gemacht hat.
      team_names = kurznamen,
      mod_factor = 20
    ),
    tormodell
  )

  # Am gruenen Tisch gewertete Spiele (AWD, WO) zaehlen fuer die Tabelle,
  # bewegen aber die ELO nicht -- in der Simulation, auf der Ligaseite und
  # auf der Verlaufsseite. Die Playoff-ELO muss denselben Stand sehen, sonst
  # rechnete das Aufstiegsspiel mit einer Staerke, die es sonst nirgends gibt
  # (#293). transform_data() haengt das Kennzeichen zeilengleich an den
  # Spielplan. Die Tore bleiben im Schedule stehen; das Kennzeichen, nicht
  # ihr Weglassen, haelt das Spiel aus dem ELO-Walk -- wie bei /simulate.
  # Nur senden, wenn ein Spiel gewertet ist (dieselbe Regel wie in
  # simulate_league_rust()); sonst bleibt der Payload unveraendert.
  elo_neutral <- attr(spielplan, "elo_neutral")
  if (!is.null(elo_neutral) && any(elo_neutral)) {
    payload$elo_neutral <- as.logical(elo_neutral)
  }

  antwort <- tryCatch(
    fetch_league_details(payload, base_url = base_url),
    error = function(e) NULL
  )
  if (is.null(antwort)) {
    return(NULL)
  }

  geparst <- tryCatch(parse_league_details_response(antwort),
                      error = function(e) NULL)
  if (is.null(geparst) || is.null(geparst$current_elos)) {
    return(NULL)
  }

  namen <- if (is.null(geparst$team_names)) kurznamen else as.character(geparst$team_names)
  elo <- as.numeric(geparst$current_elos)
  if (length(elo) != length(namen)) {
    return(NULL)
  }
  stats::setNames(elo, namen)
}

#' Die Aufstiegsspalten der beiden Playoff-Staffeln.
#'
#' Beide entstehen zusammen: Die Doppelsumme ueber die Prognosen braucht
#' BEIDE Staffeln, also auch dann, wenn nur eine neu simuliert wurde. Die
#' Zweikampfquoten kommen aus /match-preview/batch ueber die AKTUELLE ELO -- ein
#' Aufruf von /league-details je Staffel.
#'
#' @param prognosen Benannte Liste Staffel -> Platzmatrix des Hauptlaufs,
#'   derselben, aus der die Aufstiegsseite die Meisterspalte liest. Einen
#'   eigenen Lauf mit -50-Malus gibt es fuer die Regionalligen seit #291 nicht
#'   mehr (ADR 0008, Nachtrag 2026-10-17): Meister und Aufstieg aus einem
#'   Lauf. Aufstieg <= Meister gilt nur ohne Verzicht; mit Verzicht erbt der
#'   naechste Berechtigte den Aufstieg (ADR 0009).
#' @param elos Benannte Liste Staffel -> aktueller ELO-Vektor.
#' @param saison Startjahr der Saison.
#' @param tormodell Abweichendes Tormodell (ADR 0004). Leer fuer die
#'   Regionalligen: Sie tauschen Teams mit der 3. Liga und gehoeren damit zur
#'   Wechselgemeinschaft Herren, deren Werte der Rust-Server haelt. Der
#'   Parameter steht trotzdem hier, weil das Aufstiegsspiel zwischen zwei
#'   Staffeln DERSELBEN Gemeinschaft stattfindet -- welche das ist, sagt die
#'   Registry, nicht diese Funktion.
#' @return Benannte Liste Staffel -> data.frame(Aufstieg), oder eine leere
#'   Liste, wenn die Rechnung nicht moeglich ist.
rl_aufstiegsspalten <- function(prognosen, elos, saison,
                                tormodell = list(), sperre = NULL) {
  modus <- tryCatch(aufstiegsmodus(saison), error = function(e) NULL)
  if (is.null(modus) || length(modus$playoff) != 2L) {
    return(list())
  }

  # p_sieg ist in STAFFELN-Reihenfolge orientiert: Zeilen = die fruehere
  # Staffel. zweikampf_paarungen_rust() gibt a = Heimrecht im Hinspiel, und
  # rl_aufstiegsprognose() dreht selbst, wenn die gefragte Staffel die
  # spaetere ist -- also muss a hier die fruehere sein.
  reihenfolge <- modus$playoff[order(match(modus$playoff, STAFFELN))]
  frueher <- reihenfolge[[1]]
  spaeter <- reihenfolge[[2]]

  if (any(vapply(reihenfolge, function(s) is.null(prognosen[[s]]), logical(1))) ||
        any(vapply(reihenfolge, function(s) is.null(elos[[s]]), logical(1)))) {
    return(list())
  }

  paarungen <- tryCatch(
    zweikampf_paarungen_rust(elos[[frueher]], elos[[spaeter]],
                             tore_slope = tormodell$tore_slope,
                             tore_intercept = tormodell$tore_intercept),
    error = function(e) NULL
  )
  if (is.null(paarungen)) {
    return(list())
  }

  spalten <- list()
  for (staffel in reihenfolge) {
    spalte <- tryCatch(
      rl_aufstiegsprognose(staffel, prognosen, season = saison,
                           paarungen = paarungen,
                           sperrgewichte = .sperrgewichte_paar(sperre, staffel,
                                                               setdiff(reihenfolge, staffel))),
      error = function(e) NULL
    )
    if (!is.null(spalte)) {
      spalten[[staffel]] <- spalte
    }
  }
  spalten
}

# Gemeinsame Gewichte der Sperr-Masken zweier Staffeln aus `sperre`
# (list(verteilung, erst = Staffel -> Kurznamen der Erstmannschaften)); NULL,
# wenn es keine gibt.
.sperrgewichte_paar <- function(sperre, staffel, gegner) {
  if (is.null(sperre) || is.null(sperre$erst[[staffel]]) ||
        is.null(sperre$erst[[gegner]])) {
    return(NULL)
  }
  sperr_gewichte_paar(sperre$verteilung, sperre$erst[[staffel]], sperre$erst[[gegner]])
}

#' Aufstiegsspalten der Direktaufsteiger-Staffeln MIT Aufstiegsverzicht.
#'
#' Die Direktstaffeln lesen ihr oberes Panel sonst als gewoehnliche
#' Platzgruppe (P(Aufstieg) = P(Meister)). Hat eine von ihnen Teams ohne
#' Aufstiegsberechtigung, stimmt das nicht mehr: Der Aufstieg geht an den
#' ersten BERECHTIGTEN. Nur fuer solche Staffeln entsteht hier eine Spalte
#' (erkennbar am Attribut `eligible_rank_probabilities` der Prognose); die
#' uebrigen bleiben bei der Platzgruppe, damit sich an ihren Seiten nichts
#' aendert.
#'
#' @param prognosen Benannte Liste Staffel -> Prognosematrix (mit Attribut).
#' @param saison Startjahr der Saison.
#' @return Benannte Liste Staffel -> data.frame(Aufstieg); leer, wenn keine
#'   Direktstaffel einen Verzicht hat oder der Modus der Saison unbekannt ist.
rl_direktaufstiegsspalten <- function(prognosen, saison) {
  modus <- tryCatch(aufstiegsmodus(saison), error = function(e) NULL)
  if (is.null(modus)) {
    return(list())
  }
  spalten <- list()
  for (staffel in intersect(modus$direkt, names(prognosen))) {
    prognose <- prognosen[[staffel]]
    if (is.null(attr(prognose, "eligible_rank_probabilities"))) {
      next
    }
    spalten[[staffel]] <- rl_aufstiegsprognose(staffel, prognosen, season = saison)
  }
  spalten
}

#' Die Schluessel der Staffeln, die in dieser Saison die Aufstiegsspiele
#' bestreiten. Das sagt die Rotation der Saison, keine Liste von Namen hier;
#' ist die Saison nicht belegt, ist das Ergebnis leer. Ligen ohne Staffel
#' fallen heraus.
rl_playoff_keys <- function(keys, saison) {
  playoff <- tryCatch(aufstiegsmodus(saison)$playoff, error = function(e) character(0))
  Filter(function(k) isTRUE(league_registry()[[k]]$staffel %in% playoff), keys)
}

#' P(S), die Verteilung der dynamischen Aufstiegssperre (#322), aus den
#' Prognosen der 2. Bundesliga und der Relegation gegen die 3. Liga. NULL,
#' wenn eine Quelle fehlt; die Staffeln rechnen dann ohne die Sperre.
#'
#' @param ergebnisse,keys,meldung Wie in rl_kopplung().
rl_sperrverteilung <- function(ergebnisse, keys, meldung) {
  tryCatch({
    muster <- attr(ergebnisse[["zweite_bundesliga"]], "tracked_class_patterns")
    p_nieder <- attr(ergebnisse[["zweite_bundesliga_gesamt"]], "p_abstieg_niederlage")
    if (!is.null(muster) && !is.null(p_nieder)) {
      return(sperrverteilung(muster, p_nieder))
    }
    if (!is.null(muster) || any(vapply(keys, function(k) {
      !is.null(attr(ergebnisse[[k]], "sperr_reserven"))
    }, logical(1)))) {
      meldung(paste0(
        "dynamische Aufstiegssperre: keine Abstiegsverteilung der 2. Bundesliga ",
        "bzw. keine Relegationsquote -- die Staffeln rechnen ohne die Sperre."
      ))
    }
    NULL
  }, error = function(e) {
    meldung(paste0("dynamische Aufstiegssperre uebersprungen: ", conditionMessage(e)))
    NULL
  })
}

#' Die Prognose einer Staffel mit eingemischter Sperre; ohne Verteilung oder
#' ohne sperrbare Reserven die Rohprognose.
rl_prognose_mischen <- function(prognose, verteilung) {
  reserven <- attr(prognose, "sperr_reserven")
  if (is.null(verteilung) || is.null(reserven)) {
    return(prognose)
  }
  erst <- attr(prognose, "sperr_erst")
  mit_sperrmischung(prognose, sperr_gewichte(verteilung, erst),
                    risiko = sperr_risiko(verteilung, reserven, erst))
}

#' Aufstiegs- und Abstiegsspalten der Regionalligen aus den Rohprognosen.
#'
#' Reine Rechnung auf vorhandenen Ergebnissen, keine Simulation. Reihenfolge:
#' erst Aufstieg, dann Abstieg. Nords Absteigerzahl haengt am eigenen
#' Meisteraufstieg (NFV-SpO Par. 6 Abs. 3 a.E.), und die Zahl steht erst, wenn
#' die Aufstiegsspalte da ist.
#'
#' @param ergebnisse Benannte Liste: die Rohprognosen der Staffeln unter ihrem
#'   Schluessel, dazu `zweite_bundesliga` und `zweite_bundesliga_gesamt` fuer
#'   die Sperre. Fertige Spalten einer frueheren Runde (`<key>_aufstieg`)
#'   gelten weiter, wo diese Runde keine neue entsteht.
#' @param keys Schluessel der Staffeln, die gerechnet werden.
#' @param elos Benannte Liste Schluessel -> aktuelle ELO der Playoff-Staffeln.
#' @param zaehlung Drittliga-Absteiger je Staffel (relegation_group_counts) oder
#'   NULL: Ohne sie gibt es keine Abstiegsspalte, und der Generator
#'   ueberspringt die RL-Seiten von selbst.
#' @param saison Startjahr der Saison.
#' @param meldung Nimmt den Text einer Rueckfallstufe entgegen.
#' @return `ergebnisse`, ergaenzt um `<key>_aufstieg` und `<key>_abstieg`.
rl_kopplung <- function(ergebnisse, keys, elos, zaehlung, saison, meldung = message) {
  staffel_von <- function(k) league_registry()[[k]]$staffel
  verteilung <- rl_sperrverteilung(ergebnisse, keys, meldung)
  mischen <- function(k) {
    tryCatch(rl_prognose_mischen(ergebnisse[[k]], verteilung), error = function(e) {
      meldung(sprintf("Sperre fuer %s uebersprungen: %s", k, conditionMessage(e)))
      ergebnisse[[k]]
    })
  }

  # Prognosen der Playoff-Staffeln: der HAUPTLAUF, derselbe, aus dem die
  # Meisterspalte der Aufstiegsseite kommt (#291). Einen Malus-Lauf gibt es
  # fuer die Regionalligen nicht mehr (ADR 0008, Nachtrag 2026-10-17).
  # Aufstieg <= Meister gilt dabei nur, solange niemand verzichtet; mit
  # Verzicht erbt der naechste Berechtigte (ADR 0009), und die Siegquote
  # rechnet auf P(erster Berechtigter).
  prognosen <- list()
  playoff_elos <- list()
  sperre <- if (is.null(verteilung)) NULL else list(verteilung = verteilung, erst = list())
  for (k in rl_playoff_keys(keys, saison)) {
    if (is.null(ergebnisse[[k]]) || is.null(rownames(as.matrix(ergebnisse[[k]])))) {
      next
    }
    staffel <- staffel_von(k)
    prognosen[[staffel]] <- mischen(k)
    playoff_elos[[staffel]] <- elos[[k]]
    if (!is.null(sperre)) sperre$erst[[staffel]] <- attr(ergebnisse[[k]], "sperr_erst")
  }
  spalten <- rl_aufstiegsspalten(prognosen, playoff_elos, saison, sperre = sperre)

  # Direktstaffeln mit Aufstiegsverzicht: Aufstieg = P(erster Berechtigter)
  # statt P(Meister) (#320). Nur fuer Staffeln, in denen tatsaechlich jemand
  # verzichtet oder gesperrt sein kann.
  direkt <- list()
  for (k in keys) {
    if (!is.null(ergebnisse[[k]])) direkt[[staffel_von(k)]] <- mischen(k)
  }
  spalten <- c(spalten, rl_direktaufstiegsspalten(direkt, saison))
  for (k in keys) {
    spalte <- spalten[[staffel_von(k)]]
    if (!is.null(spalte)) ergebnisse[[paste0(k, "_aufstieg")]] <- spalte
  }

  if (is.null(zaehlung)) {
    return(ergebnisse)
  }
  for (k in keys) {
    prognose <- ergebnisse[[k]]
    if (is.null(prognose) || is.null(rownames(as.matrix(prognose)))) {
      next
    }
    # P(Meister steigt auf) nur fuer Nord; die Kopplung wirkt nur dort (bei
    # Bayern stellt der Aufstieg die Sollstaerke her, statt sie zu
    # unterschreiten).
    p_meister <- 0
    if (identical(staffel_von(k), "Nord")) {
      eigene <- ergebnisse[[paste0(k, "_aufstieg")]]
      if (is.null(eigene)) next
      p_meister <- sum(eigene$Aufstieg)
    }
    # Abstiegsfolge der Sperre (#331): Gesperrte Reserven ruecken ans
    # Tabellenende. Aus der ROHPROGNOSE gelesen (Liste der 2^k Masken), nicht
    # aus der gemischten.
    sperre_k <- tryCatch(sperre_fuer_abstieg(prognose, verteilung), error = function(e) {
      meldung(sprintf("Sperre fuer %s uebersprungen: %s", k, conditionMessage(e)))
      NULL
    })
    # Die Voraussetzungen sind hier geprueft. Ein Fehler ist also KEIN
    # erwartbarer Zustand (wie eine unbelegte Saison oder ein Team ohne
    # Region), sondern ein echter Defekt -- und der darf nicht lautlos zu einer
    # fehlenden Seite werden. Die Seite entfaellt trotzdem, statt den Lauf zu
    # stoppen; aber der Grund steht im Log.
    spalte <- tryCatch(
      rl_abstiegsprognose(staffel_von(k), prognose, zaehlung,
                          p_meister_aufstieg = p_meister, sperre = sperre_k),
      error = function(e) {
        meldung(sprintf("Abstiegskopplung %s uebersprungen: %s",
                        staffel_von(k), conditionMessage(e)))
        NULL
      }
    )
    if (!is.null(spalte)) ergebnisse[[paste0(k, "_abstieg")]] <- spalte
  }
  ergebnisse
}

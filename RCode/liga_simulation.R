# Was ein Simulationslauf einer Liga braucht und was danach an der Prognose zu
# ordnen ist. Eine Quelle fuer den Update-Loop und den Chancen-Verlauf: Ein
# nachgerechneter Stichtag muss dieselben Eingaben sehen wie der Hauptlauf.
#
# Den Aufruf von leagueSimulatorRust() macht der Aufrufer selbst.
#
# Setzt league_registry.R, transform_data.R, staffel_zuordnung.R,
# rl_verdrahtung.R und rl_sperre.R voraus.

#' Eingaben eines Laufs ausser Spielplan, Iterationen und Seed.
#'
#' @param key Registry-Schluessel der Liga.
#' @param spielplan Simulations-Data-Frame aus transform_data().
#' @param teams Die ganze TeamList.
#' @return list(tormodell, masken, zuordnung, plaetze, verfolgt,
#'   direktplaetze, playoffplaetze, sperrbar, abstieg_eigen). NULL-Felder heissen:
#'   nichts senden. `sperrbar` und `abstieg_eigen` braucht
#'   liga_prognose_ordnen().
liga_sim_eingaben <- function(key, spielplan, teams) {
  eintrag <- league_registry()[[key]]
  liga <- eintrag$api_id
  kurznamen <- names(spielplan)[5:ncol(spielplan)]

  # Reserven mit Erstmannschaft in der 2. Bundesliga (#322): Ob sie
  # aufsteigen duerfen, haengt am Abstieg ihrer Erstmannschaft. Leer, wo die
  # TeamList die Spalten nicht traegt -- dann bleibt alles wie ohne Sperre.
  erst_zuordnung <- erstvertretungen_zweite_liga(
    teams, league_registry()[["zweite_bundesliga"]]$api_id
  )

  # Nur die 3. Liga sendet die Staffel-Zuordnung: Sie ist die einzige Liga,
  # deren Absteiger sich auf mehrere Staffeln verteilen. Beide Felder gehoeren
  # zusammen; simulate_league_rust() laesst sie weg, wenn ein Team keine
  # Stammregion hat -- dann bleibt die Auszaehlung aus, statt eine Staffel zu
  # erfinden.
  zuordnung <- NULL
  plaetze <- NULL
  if (identical(key, "dritte_liga")) {
    zuordnung <- rl_group_of_team(spielplan, teams)
    plaetze <- rl_relegation_places(liga)
  }

  # Ligen mit Aufstiegssperre fuer Zweitvertretungen (3. Liga, 2. Frauen-
  # Bundesliga; Registry: has_promotion_restriction()) bekommen im SELBEN Lauf
  # eine Maske der Aufstiegsberechtigten. Die Engine zaehlt dann auf derselben
  # Abschlusstabelle den Rang unter den Berechtigten -- das loest den frueheren
  # zweiten Lauf mit -50-Malus ab (ADR 0009) und schliesst die Unschaerfe aus,
  # dass Haupt- und Aufstiegstabelle aus zwei Zufallslaeufen stammen. WELCHE
  # Teams nicht berechtigt sind, sagt die TeamList (Promotion < 0,
  # Aufstiegsverzicht; berechtigung_aus_teamlist()), nicht das Endzeichen des
  # Kurznamens (Issue #196, ADR 0007).
  masken <- NULL
  sperrbar <- NULL
  abstieg_eigen <- FALSE
  if (has_promotion_restriction(liga)) {
    masken <- list(berechtigung_aus_teamlist(spielplan, teams, liga))
  } else if (!is.null(eintrag$staffel)) {
    # Regionalligen: nur der Aufstiegsverzicht (#320). Die Zweitvertretungs-
    # Sperre gilt dort nicht (ADR 0008, Nachtrag 2026-10-17: keine
    # Erstvertretung spielt in der 3. Liga). Eine Maske nur, wenn jemand
    # verzichtet -- sonst zeigt die Seite P(Aufstieg) = P(Meister).
    berechtigt <- berechtigung_aus_teamlist(spielplan, teams, liga, mit_sperre = FALSE)
    if (!all(berechtigt)) {
      masken <- list(berechtigt)
    }

    # Dynamische Sperre (#322): Reserven, deren Erstmannschaft in der
    # 2. Bundesliga spielt. Die Engine wertet dieselbe Tabelle unter ALLEN 2^k
    # Sperr-Kombinationen aus; welche Kombination wie wahrscheinlich ist,
    # mischt rl_kopplung(). Dieselben Masken tragen die Abstiegsfolge der
    # Sperre (#331): Verzichtet zusaetzlich jemand, bekommt der Abstieg einen
    # zweiten Satz ohne Verzichts-Basis (sperr_masken_beide()).
    sperrbar <- sperrbare_reserven(erst_zuordnung, kurznamen, liga)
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
  if (identical(key, "zweite_bundesliga")) {
    verfolgt <- unique(erst_zuordnung$erst[erst_zuordnung$erst %in% kurznamen])
    if (length(verfolgt) == 0L) verfolgt <- NULL
  }

  list(
    # Tormodell je Wechselgemeinschaft (ADR 0004, Issue #205): leere Liste
    # fuer die Herren-Ligen, damit der Rust-Server seine Defaults behaelt
    # (ADR 0002); nur die Frauen-Ligen (82, 1034) weichen ab.
    tormodell = goal_model_args(liga),
    masken = masken,
    zuordnung = zuordnung, plaetze = plaetze,
    verfolgt = verfolgt,
    direktplaetze = if (is.null(verfolgt)) NULL else rl_relegation_places(liga),
    playoffplaetze = if (is.null(verfolgt)) NULL else 1L,
    sperrbar = sperrbar, abstieg_eigen = abstieg_eigen
  )
}

#' Die Rohprognose einer Liga, wie rl_kopplung() sie braucht.
#'
#' Ohne sperrbare Reserven unveraendert zurueck. Sonst werden Aufstiegs- und
#' Abstiegsmasken auseinandergenommen (#331; ohne Verzicht sind es dieselben
#' 2^k Matrizen), und die Namen der Reserven in Maskenreihenfolge bleiben an
#' der Prognose, weil sie Runden ueberlebt, in denen die Staffel nicht neu
#' simuliert wird.
#'
#' @param prognose Rueckgabe von leagueSimulatorRust().
#' @param eingaben Rueckgabe von liga_sim_eingaben().
liga_prognose_ordnen <- function(prognose, eingaben) {
  sperrbar <- eingaben$sperrbar
  if (is.null(sperrbar)) {
    return(prognose)
  }
  prognose <- sperr_masken_trennen(prognose, nrow(sperrbar), eingaben$abstieg_eigen)
  attr(prognose, "sperr_reserven") <- sperrbar$reserve
  attr(prognose, "sperr_erst") <- sperrbar$erst
  prognose
}

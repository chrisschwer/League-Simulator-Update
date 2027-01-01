use crate::{
    run_monte_carlo_simulation, run_monte_carlo_simulation_seeded, Match, Season, SimulationParams,
};
use axum::{http::StatusCode, response::IntoResponse, Json};
use serde::{Deserialize, Serialize};

/// Server-side ceiling on Monte Carlo iterations (production uses 10,000).
const MAX_ITERATIONS: usize = 100_000;
/// Obergrenze fuer Berechtigungsmasken je Anfrage. Der Speicher je Rayon-
/// Thread waechst mit Masken x Teams^2; 256 Masken bei 20 Teams sind rund
/// 800 kB. Bedarf liegt bei hoechstens 2^k mit k <= 8 betroffenen Reserven.
const MAX_ELIGIBILITY_MASKS: usize = 256;
/// Obergrenze fuer verfolgte Teams je Anfrage. Die Zahl der verschiedenen
/// Klassenvektoren ist durch die Abstiegsplaetze begrenzt, nicht durch diese
/// Zahl; sie schuetzt nur vor unsinnig langen Vektoren.
const MAX_TRACKED_TEAMS: usize = 64;

/// Liest das ELO-Neutral-Flag fuer Spiel `i`.
///
/// Fehlt der Vektor, ist kein Spiel neutral -- das ist das Verhalten vor
/// Issue #157. Die Laengengleichheit ist vorher validiert; `unwrap_or(false)`
/// ist nur die defensive Untergrenze.
fn elo_neutral_flag(flags: &Option<Vec<bool>>, i: usize) -> bool {
    flags
        .as_ref()
        .and_then(|v| v.get(i))
        .copied()
        .unwrap_or(false)
}

/// Baut die `Match`-Liste aus einer `[team_home, team_away, goals_home,
/// goals_away]`-Zeilenmatrix, wie sie `/simulate` und `/league-details`
/// beide entgegennehmen.
///
/// Voraussetzung: `schedule` ist bereits validiert (Indizes sind `Some` und
/// liegen in `1..=number_teams`) -- diese Funktion ist bewusst infallibel und
/// entpackt daher mit `unwrap()`. `elo_neutral` ist ein optionaler, zu
/// `schedule` paralleler Vektor (siehe `elo_neutral_flag`).
fn schedule_to_matches(
    schedule: &[[Option<i32>; 4]],
    elo_neutral: &Option<Vec<bool>>,
) -> Vec<Match> {
    schedule
        .iter()
        .enumerate()
        .map(|(i, row)| Match {
            // Validiert vor dem Aufruf: Indizes sind Some und liegen in
            // 1..=number_teams. R zaehlt 1-basiert, Rust 0-basiert.
            team_home: row[0].unwrap() as usize - 1,
            team_away: row[1].unwrap() as usize - 1,
            goals_home: row[2],
            goals_away: row[3],
            elo_neutral: elo_neutral_flag(elo_neutral, i),
        })
        .collect()
}

/// Prueft, dass `elo_neutral` genau so lang ist wie `schedule`.
///
/// Ein zu kurzer oder zu langer Vektor waere eine stille Fehlzuordnung: Ab
/// der Abweichung traegt jedes Spiel das Flag eines anderen. Das faellt
/// niemandem auf -- deshalb ein harter 400er statt einer Auffuellung.
fn validate_elo_neutral(elo_neutral: &Option<Vec<bool>>, n_matches: usize) -> Result<(), String> {
    if let Some(flags) = elo_neutral {
        if flags.len() != n_matches {
            return Err(format!(
                "elo_neutral must have one entry per schedule row: got {}, expected {}",
                flags.len(),
                n_matches
            ));
        }
    }
    Ok(())
}

fn validate_request(payload: &SimulateRequest) -> Result<(), String> {
    if payload.schedule.is_empty() {
        return Err("schedule must not be empty".to_string());
    }
    let number_teams = payload.elo_values.len();
    if number_teams == 0 {
        return Err("elo_values must not be empty".to_string());
    }
    validate_elo_neutral(&payload.elo_neutral, payload.schedule.len())?;

    // group_of_team und relegation_places gehoeren zusammen. Eines allein ist
    // mehrdeutig und vermutlich ein Fehler beim Aufrufer.
    match (&payload.group_of_team, payload.relegation_places) {
        (Some(groups), Some(places)) => {
            if groups.len() != number_teams {
                return Err(format!(
                    "group_of_team must have one entry per team: got {}, expected {}",
                    groups.len(),
                    number_teams
                ));
            }
            if places == 0 || places > number_teams {
                return Err(format!(
                    "relegation_places must be between 1 and {}, got {}",
                    number_teams, places
                ));
            }
        }
        (None, None) => {}
        (Some(_), None) => {
            return Err("group_of_team requires relegation_places".to_string());
        }
        (None, Some(_)) => {
            return Err("relegation_places requires group_of_team".to_string());
        }
    }
    match (&payload.tracked_teams, payload.tracked_direct_places) {
        (Some(teams), Some(direct)) => {
            if teams.is_empty() || teams.len() > MAX_TRACKED_TEAMS {
                return Err(format!(
                    "tracked_teams must have between 1 and {} entries, got {}",
                    MAX_TRACKED_TEAMS,
                    teams.len()
                ));
            }
            let mut gesehen = std::collections::HashSet::new();
            for &t in teams {
                if t >= number_teams {
                    return Err(format!(
                        "tracked_teams entry {} is out of range (0..{})",
                        t, number_teams
                    ));
                }
                if !gesehen.insert(t) {
                    return Err(format!("tracked_teams contains {} twice", t));
                }
            }
            let playoff = payload.tracked_playoff_places.unwrap_or(0);
            if direct == 0 || direct + playoff > number_teams {
                return Err(format!(
                    "tracked_direct_places ({}) must be at least 1 and, with tracked_playoff_places ({}), at most {}",
                    direct, playoff, number_teams
                ));
            }
        }
        (None, None) => {
            if payload.tracked_playoff_places.is_some() {
                return Err("tracked_playoff_places requires tracked_teams".to_string());
            }
        }
        (Some(_), None) => {
            return Err("tracked_teams requires tracked_direct_places".to_string());
        }
        (None, Some(_)) => {
            return Err("tracked_direct_places requires tracked_teams".to_string());
        }
    }
    if let Some(masks) = &payload.eligibility_masks {
        if masks.len() > MAX_ELIGIBILITY_MASKS {
            return Err(format!(
                "eligibility_masks must have at most {} masks, got {}",
                MAX_ELIGIBILITY_MASKS,
                masks.len()
            ));
        }
        for (i, mask) in masks.iter().enumerate() {
            if mask.len() != number_teams {
                return Err(format!(
                    "eligibility_masks[{}] must have one entry per team: got {}, expected {}",
                    i,
                    mask.len(),
                    number_teams
                ));
            }
        }
    }
    if let Some(iterations) = payload.iterations {
        if iterations == 0 || iterations > MAX_ITERATIONS {
            return Err(format!(
                "iterations must be between 1 and {}, got {}",
                MAX_ITERATIONS, iterations
            ));
        }
    }
    for (i, row) in payload.schedule.iter().enumerate() {
        for (name, value) in [("team_home", row[0]), ("team_away", row[1])] {
            match value {
                Some(v) if v >= 1 && (v as usize) <= number_teams => {}
                Some(v) => {
                    return Err(format!(
                        "schedule row {}: {} index {} out of range 1..={}",
                        i, name, v, number_teams
                    ))
                }
                None => return Err(format!("schedule row {}: {} must not be null", i, name)),
            }
        }
        // Die Simulation liest "gespielt" allein am Heimtor ab und entpackt
        // dann das Auswaertstor: ein halbes Paar wuerde dort panicken, und
        // unter panic = "abort" stuerbe der ganze Server.
        if row[2].is_some() != row[3].is_some() {
            return Err(format!(
                "schedule row {}: goals must both be set or both be null",
                i
            ));
        }
    }
    for (name, adj) in [
        ("adj_points", &payload.adj_points),
        ("adj_goals", &payload.adj_goals),
        ("adj_goals_against", &payload.adj_goals_against),
        ("adj_goal_diff", &payload.adj_goal_diff),
    ] {
        if let Some(v) = adj {
            if v.len() != number_teams {
                return Err(format!(
                    "{} has length {}, expected {} (one per team)",
                    name,
                    v.len(),
                    number_teams
                ));
            }
        }
    }
    Ok(())
}

#[derive(Serialize)]
pub struct HealthResponse {
    status: String,
    version: String,
    performance: String,
}

pub async fn health_check() -> impl IntoResponse {
    Json(HealthResponse {
        status: "ok".to_string(),
        version: env!("CARGO_PKG_VERSION").to_string(),
        performance: "370,000+ simulations/second".to_string(),
    })
}

#[derive(Deserialize)]
pub struct SimulateRequest {
    /// Schedule matrix: each row is [team_home, team_away, goals_home, goals_away]
    /// goals are null/None for unplayed matches
    schedule: Vec<[Option<i32>; 4]>,

    /// Staffel-Index je Team, parallel zu `elo_values` (0-basiert). Nur
    /// zusammen mit `relegation_places` gueltig; loest die Auszaehlung der
    /// Absteiger je Staffel aus (Antwortfeld `relegation_group_counts`).
    group_of_team: Option<Vec<usize>>,

    /// Zahl der Abstiegsplaetze am Tabellenende.
    relegation_places: Option<usize>,

    /// Aufstiegsberechtigung als Masken, je Maske ein bool je Team (parallel
    /// zu `elo_values`). Loest die Auswertung "Rang unter den Berechtigten"
    /// aus (Antwortfeld `eligible_rank_probabilities`). Fehlt das Feld,
    /// aendert sich nichts.
    eligibility_masks: Option<Vec<Vec<bool>>>,

    /// Verfolgte Teams (0-basierte Indizes, parallel zu `elo_values`). Nur
    /// zusammen mit `tracked_direct_places` gueltig; loest die Auszaehlung
    /// der gemeinsamen Tabellenklassen aus (Antwortfeld
    /// `tracked_class_patterns`, #322).
    tracked_teams: Option<Vec<usize>>,

    /// Direkte Abstiegsplaetze am Tabellenende (Klasse 1).
    tracked_direct_places: Option<usize>,

    /// Relegationsplaetze direkt darueber (Klasse 2); fehlt = keine.
    tracked_playoff_places: Option<usize>,

    /// Je Spiel: Ergebnis zaehlt fuer die Tabelle, bewegt aber den ELO-Walk
    /// nicht. Paralleler Vektor zu `schedule` (gleiche Laenge und
    /// Reihenfolge); fehlt das Feld, verhaelt sich alles wie bisher.
    /// Gedacht fuer am gruenen Tisch gewertete Spiele (Issue #157).
    elo_neutral: Option<Vec<bool>>,

    /// Initial ELO values for each team
    elo_values: Vec<f64>,

    /// Team names (optional, for display)
    team_names: Option<Vec<String>>,

    /// Optionaler Seed: gleicher Seed und gleiche Eingaben ergeben dieselbe
    /// Prognose. Fehlt er, zieht jeder Lauf frischen Zufall.
    #[serde(default)]
    seed: Option<u64>,

    /// Number of Monte Carlo iterations (default: 10000)
    iterations: Option<usize>,

    /// ELO modification factor (default: 20)
    mod_factor: Option<f64>,

    /// Home advantage in ELO points (default: 40)
    home_advantage: Option<f64>,

    /// Goal-model slope: goals per ELO point (default: 0.0017854953143549).
    /// Only leagues that never exchange teams may differ here -- ELO is the
    /// only thing a team carries across a league boundary, so a shared goal
    /// model is what makes an ELO value mean the same on both sides.
    tore_slope: Option<f64>,

    /// Goal-model intercept: half the expected goals per match
    /// (default: 1.3218390804597700). See `tore_slope`.
    tore_intercept: Option<f64>,

    /// Point adjustments per team (optional)
    adj_points: Option<Vec<i32>>,

    /// Goal adjustments per team (optional)
    adj_goals: Option<Vec<i32>>,

    /// Goals against adjustments per team (optional)
    adj_goals_against: Option<Vec<i32>>,

    /// Goal difference adjustments per team (optional)
    adj_goal_diff: Option<Vec<i32>>,
}

/// Uebernimmt `SimulationParams::default()` und ueberschreibt nur die
/// `Option`-Felder, die die Anfrage tatsaechlich mitschickt.
///
/// Die Modellkonstanten (mod_factor, home_advantage, tore_slope,
/// tore_intercept) sind damit ausschliesslich in `SimulationParams::default`
/// deklariert (CLAUDE.md, "Modellkonstanten") -- hier steht kein Literal
/// mehr, das mit jenem in Einklang gehalten werden muesste.
impl From<&SimulateRequest> for SimulationParams {
    fn from(payload: &SimulateRequest) -> Self {
        let defaults = SimulationParams::default();

        // Zeilenzahl der Ergebnismatrix: hoechster vorkommender Index + 1.
        // Staffeln, die in DIESER Liga kein Team stellen, behalten ihre Zeile,
        // solange eine hoeher nummerierte besetzt ist -- eine leere Zeile
        // zwischendrin summiert sich schlicht auf null Absteiger.
        // Zur Grenze dieses Verfahrens siehe SimulationParams::group_count.
        let group_count = payload
            .group_of_team
            .as_ref()
            .map(|g| g.iter().max().map_or(0, |m| m + 1));

        SimulationParams {
            group_of_team: payload.group_of_team.clone(),
            relegation_places: payload.relegation_places,
            group_count,
            eligibility_masks: payload.eligibility_masks.clone(),
            tracked_teams: payload.tracked_teams.clone(),
            tracked_direct_places: payload.tracked_direct_places,
            tracked_playoff_places: payload.tracked_playoff_places,
            iterations: payload.iterations.unwrap_or(defaults.iterations),
            mod_factor: payload.mod_factor.unwrap_or(defaults.mod_factor),
            home_advantage: payload.home_advantage.unwrap_or(defaults.home_advantage),
            tore_slope: payload.tore_slope.unwrap_or(defaults.tore_slope),
            tore_intercept: payload.tore_intercept.unwrap_or(defaults.tore_intercept),
            adj_points: payload.adj_points.clone(),
            adj_goals: payload.adj_goals.clone(),
            adj_goals_against: payload.adj_goals_against.clone(),
            adj_goal_diff: payload.adj_goal_diff.clone(),
        }
    }
}

#[derive(Serialize)]
pub struct SimulateResponse {
    /// Probability matrix: rows are teams (in final rank order), columns are positions
    /// Values are probabilities [0,1] of team finishing in that position
    probability_matrix: Vec<Vec<f64>>,

    /// Team names in the same order as probability_matrix rows
    team_names: Vec<String>,

    /// Absteiger je Staffel: `[staffel][anzahl]` = Zahl der Iterationen, in
    /// denen genau `anzahl` Teams dieser Staffel abgestiegen sind. Fehlt,
    /// wenn keine Staffel-Zuordnung uebergeben wurde.
    #[serde(skip_serializing_if = "Option::is_none")]
    relegation_group_counts: Option<Vec<Vec<usize>>>,

    /// Rang unter den Berechtigten je Maske: `[maske][team][rang - 1]`, Teams
    /// in derselben Reihenfolge wie `probability_matrix`. Fehlt, wenn keine
    /// Masken uebergeben wurden.
    #[serde(skip_serializing_if = "Option::is_none")]
    eligible_rank_probabilities: Option<Vec<Vec<Vec<f64>>>>,

    /// Gemeinsame Klassenvektoren der verfolgten Teams (`classes[i]` gehoert
    /// zu `tracked_teams[i]`; 0 = sonst, 1 = direkter Abstieg, 2 =
    /// Relegation) mit ihrer Haeufigkeit. Fehlt, wenn keine verfolgten Teams
    /// uebergeben wurden.
    #[serde(skip_serializing_if = "Option::is_none")]
    tracked_class_patterns: Option<Vec<crate::models::ClassPattern>>,

    /// Number of simulations actually performed
    simulations_performed: usize,

    /// Time taken in milliseconds
    time_ms: u128,
}

pub async fn simulate_league(
    Json(payload): Json<SimulateRequest>,
) -> Result<Json<SimulateResponse>, (StatusCode, String)> {
    let start = std::time::Instant::now();

    validate_request(&payload).map_err(|e| (StatusCode::BAD_REQUEST, e))?;

    let number_teams = payload.elo_values.len();

    // Convert schedule to Match structs
    let matches = schedule_to_matches(&payload.schedule, &payload.elo_neutral);

    // Create Season struct
    let season = Season {
        matches,
        team_elos: payload.elo_values.clone(),
        number_teams,
    };

    // Set simulation parameters
    let params = SimulationParams::from(&payload);

    // Generate team names if not provided
    let team_names = payload.team_names.unwrap_or_else(|| {
        (0..number_teams)
            .map(|i| format!("Team_{}", i + 1))
            .collect()
    });

    // Run simulation
    let result = match payload.seed {
        Some(seed) => run_monte_carlo_simulation_seeded(&season, &params, team_names.clone(), seed),
        None => run_monte_carlo_simulation(&season, &params, team_names.clone()),
    };

    let elapsed = start.elapsed();

    Ok(Json(SimulateResponse {
        relegation_group_counts: result.relegation_group_counts.clone(),
        eligible_rank_probabilities: result.eligible_rank_probabilities.clone(),
        tracked_class_patterns: result.tracked_class_patterns.clone(),
        probability_matrix: result.probability_matrix,
        team_names: result.team_names,
        simulations_performed: params.iterations,
        time_ms: elapsed.as_millis(),
    }))
}

/// Batch simulation endpoint for multiple leagues
#[derive(Deserialize)]
pub struct BatchSimulateRequest {
    leagues: Vec<LeagueRequest>,
}

#[derive(Deserialize)]
pub struct LeagueRequest {
    name: String,
    request: SimulateRequest,
}

#[derive(Serialize)]
pub struct BatchSimulateResponse {
    results: Vec<LeagueResult>,
    total_time_ms: u128,
}

#[derive(Serialize)]
pub struct LeagueResult {
    name: String,
    response: SimulateResponse,
}

pub async fn simulate_batch(
    Json(payload): Json<BatchSimulateRequest>,
) -> Result<Json<BatchSimulateResponse>, (StatusCode, String)> {
    let start = std::time::Instant::now();
    let mut results = Vec::new();

    // Process each league in parallel using tokio tasks
    let tasks: Vec<_> = payload
        .leagues
        .into_iter()
        .map(|league| {
            tokio::spawn(async move {
                let response = simulate_league_internal(league.request).await;
                (league.name, response)
            })
        })
        .collect();

    // Collect results
    for task in tasks {
        match task.await {
            Ok((name, Ok(response))) => {
                results.push(LeagueResult { name, response });
            }
            Ok((name, Err((status, msg)))) => {
                return Err((status, format!("league '{}': {}", name, msg)));
            }
            Err(_) => {
                return Err((
                    StatusCode::INTERNAL_SERVER_ERROR,
                    "batch task panicked".to_string(),
                ));
            }
        }
    }

    let elapsed = start.elapsed();

    Ok(Json(BatchSimulateResponse {
        results,
        total_time_ms: elapsed.as_millis(),
    }))
}

// Internal helper function for batch processing
async fn simulate_league_internal(
    request: SimulateRequest,
) -> Result<SimulateResponse, (StatusCode, String)> {
    simulate_league(Json(request)).await.map(|Json(r)| r)
}

/// Deterministic per-match details (ADR 0002): ELO walk over played matches,
/// closed-form Poisson probabilities and scoreline grid per match. No Monte
/// Carlo, no randomness — same input, same output.
#[derive(Deserialize)]
pub struct LeagueDetailsRequest {
    /// Schedule matrix, identical to `/simulate`: rows of
    /// [team_home, team_away, goals_home, goals_away], goals null if open.
    schedule: Vec<[Option<i32>; 4]>,

    /// Je Spiel: Ergebnis zaehlt fuer die Tabelle, bewegt aber den ELO-Walk
    /// nicht. Paralleler Vektor zu `schedule` (gleiche Laenge und
    /// Reihenfolge); fehlt das Feld, verhaelt sich alles wie bisher.
    /// Gedacht fuer am gruenen Tisch gewertete Spiele (Issue #157).
    elo_neutral: Option<Vec<bool>>,

    /// Season-start ELO per team.
    elo_values: Vec<f64>,

    /// Team names (optional, echoed back).
    team_names: Option<Vec<String>>,

    /// ELO modification factor (default: 20).
    mod_factor: Option<f64>,

    /// Home advantage in ELO points (default: 40).
    home_advantage: Option<f64>,

    /// Goal-model slope (default: 0.0017854953143549). Must match the value
    /// used by `/simulate` for the same league, otherwise the heatmap and the
    /// 1/X/2 display would silently diverge.
    tore_slope: Option<f64>,

    /// Goal-model intercept (default: 1.3218390804597700). See `tore_slope`.
    tore_intercept: Option<f64>,

    /// Scoreline grid size: the grid is (max_goals+1)² with the tail mass
    /// accumulated in the last row/column (default: 6 → 7x7, "6+").
    max_goals: Option<usize>,
}

#[derive(Serialize)]
pub struct MatchDetailResponse {
    /// Position in the request schedule (0-based).
    index: usize,
    /// 1-based team indices, mirroring the request encoding.
    team_home: usize,
    team_away: usize,
    played: bool,
    goals_home: Option<i32>,
    goals_away: Option<i32>,
    elo_home_pre: f64,
    elo_away_pre: f64,
    /// Home team's ELO shift for played matches (away = negative of it).
    elo_delta_home: Option<f64>,
    lambda_home: f64,
    lambda_away: f64,
    p_home_win: f64,
    p_draw: f64,
    p_away_win: f64,
    score_matrix: Vec<Vec<f64>>,
}

#[derive(Serialize)]
pub struct LeagueDetailsResponse {
    matches: Vec<MatchDetailResponse>,
    /// ELO per team after all played matches, in request team order.
    current_elos: Vec<f64>,
    team_names: Vec<String>,
}

fn validate_league_details_request(payload: &LeagueDetailsRequest) -> Result<(), String> {
    if payload.schedule.is_empty() {
        return Err("schedule must not be empty".to_string());
    }
    let number_teams = payload.elo_values.len();
    if number_teams == 0 {
        return Err("elo_values must not be empty".to_string());
    }
    for (i, row) in payload.schedule.iter().enumerate() {
        for (name, value) in [("team_home", row[0]), ("team_away", row[1])] {
            match value {
                Some(v) if v >= 1 && (v as usize) <= number_teams => {}
                Some(v) => {
                    return Err(format!(
                        "schedule row {}: {} index {} out of range 1..={}",
                        i, name, v, number_teams
                    ))
                }
                None => return Err(format!("schedule row {}: {} must not be null", i, name)),
            }
        }
    }
    validate_elo_neutral(&payload.elo_neutral, payload.schedule.len())?;
    Ok(())
}

pub async fn league_details(
    Json(payload): Json<LeagueDetailsRequest>,
) -> Result<Json<LeagueDetailsResponse>, (StatusCode, String)> {
    validate_league_details_request(&payload).map_err(|e| (StatusCode::BAD_REQUEST, e))?;

    let number_teams = payload.elo_values.len();

    let matches = schedule_to_matches(&payload.schedule, &payload.elo_neutral);

    let season = Season {
        matches,
        team_elos: payload.elo_values.clone(),
        number_teams,
    };

    let defaults = SimulationParams::default();
    let details = crate::league_details::compute_league_details(
        &season,
        payload.mod_factor.unwrap_or(defaults.mod_factor),
        payload.home_advantage.unwrap_or(defaults.home_advantage),
        payload.tore_slope.unwrap_or(defaults.tore_slope),
        payload.tore_intercept.unwrap_or(defaults.tore_intercept),
        payload.max_goals.unwrap_or(6),
    );

    let team_names = payload.team_names.unwrap_or_else(|| {
        (0..number_teams)
            .map(|i| format!("Team_{}", i + 1))
            .collect()
    });

    let matches = details
        .matches
        .into_iter()
        .map(|m| MatchDetailResponse {
            index: m.index,
            team_home: m.team_home + 1,
            team_away: m.team_away + 1,
            played: m.played,
            goals_home: m.goals_home,
            goals_away: m.goals_away,
            elo_home_pre: m.elo_home_pre,
            elo_away_pre: m.elo_away_pre,
            elo_delta_home: m.elo_delta_home,
            lambda_home: m.probabilities.lambda_home,
            lambda_away: m.probabilities.lambda_away,
            p_home_win: m.probabilities.p_home_win,
            p_draw: m.probabilities.p_draw,
            p_away_win: m.probabilities.p_away_win,
            score_matrix: m.probabilities.score_matrix,
        })
        .collect();

    Ok(Json(LeagueDetailsResponse {
        matches,
        current_elos: details.current_elos,
        team_names,
    }))
}

/// Obergrenze fuer `max_goals`. Die Antwort waechst quadratisch: 100 bedeutet
/// schon 101x101 Zellen. Alles darueber ist kein Anwendungsfall, sondern ein
/// Fehler beim Aufrufer.
const MAX_GOALS_LIMIT: usize = 100;

/// Ein einzelnes virtuelles Spiel (ADR 0002): zwei ELO-Werte rein, die
/// Tor-Raten und die Ergebnisverteilung raus.
///
/// Gedacht fuer Paarungen, die in keinem Ligaspielplan stehen -- etwa die
/// Aufstiegsspiele Nord gegen Bayern (Par. 55b DFB-SpO). R soll die Formel
/// ELO -> lambda nicht nachbauen, also liefert sie der Server.
#[derive(Deserialize)]
pub struct MatchPreviewRequest {
    /// ELO des Heimteams.
    elo_home: f64,

    /// ELO des Gastteams.
    elo_away: f64,

    /// Heimvorteil in ELO-Punkten (Default: 40). Fuer ein Spiel auf
    /// neutralem Platz 0 uebergeben.
    home_advantage: Option<f64>,

    /// Steigung des Tormodells (Default: 0.0017854953143549). Siehe
    /// `LeagueDetailsRequest::tore_slope`.
    tore_slope: Option<f64>,

    /// Achsenabschnitt des Tormodells (Default: 1.3218390804597700).
    tore_intercept: Option<f64>,

    /// Kantenlaenge des Ergebnisgitters minus eins (Default: 6 -> 7x7);
    /// letzte Zeile/Spalte tragen die Schwanzmasse.
    max_goals: Option<usize>,
}

#[derive(Serialize)]
pub struct MatchPreviewResponse {
    lambda_home: f64,
    lambda_away: f64,
    p_home_win: f64,
    p_draw: f64,
    p_away_win: f64,
    score_matrix: Vec<Vec<f64>>,
}

fn validate_match_preview_request(payload: &MatchPreviewRequest) -> Result<(), String> {
    if let Some(max_goals) = payload.max_goals {
        if max_goals == 0 || max_goals > MAX_GOALS_LIMIT {
            return Err(format!(
                "max_goals must be between 1 and {}, got {}",
                MAX_GOALS_LIMIT, max_goals
            ));
        }
    }
    Ok(())
}

pub async fn match_preview(
    Json(payload): Json<MatchPreviewRequest>,
) -> Result<Json<MatchPreviewResponse>, (StatusCode, String)> {
    validate_match_preview_request(&payload).map_err(|e| (StatusCode::BAD_REQUEST, e))?;

    // Kein zweiter Rechenweg: dieselbe Funktion, die /league-details je Spiel
    // aufruft (ADR 0002). Weichen die Defaults hier ab, antworten beide
    // Endpunkte fuer dasselbe Spiel verschieden -- deshalb stehen sie
    // wortgleich wie in `league_details`.
    let defaults = SimulationParams::default();
    let probabilities = crate::league_details::match_probabilities(
        payload.elo_home,
        payload.elo_away,
        payload.home_advantage.unwrap_or(defaults.home_advantage),
        payload.tore_slope.unwrap_or(defaults.tore_slope),
        payload.tore_intercept.unwrap_or(defaults.tore_intercept),
        payload.max_goals.unwrap_or(6),
    );

    Ok(Json(MatchPreviewResponse {
        lambda_home: probabilities.lambda_home,
        lambda_away: probabilities.lambda_away,
        p_home_win: probabilities.p_home_win,
        p_draw: probabilities.p_draw,
        p_away_win: probabilities.p_away_win,
        score_matrix: probabilities.score_matrix,
    }))
}

/// Viele virtuelle Spiele auf einmal, nur die Tor-Raten: Spiel i ist
/// `elo_home[i]` gegen `elo_away[i]`. Ein Zweikampf zweier Staffeln braucht
/// mehrere hundert Spiele; einzeln abgefragt kostete das HTTP-Aufrufe im
/// Sekundenbereich.
#[derive(Deserialize)]
pub struct MatchPreviewBatchRequest {
    elo_home: Vec<f64>,
    elo_away: Vec<f64>,

    /// Gelten fuer alle Spiele; Defaults wie in `MatchPreviewRequest`.
    home_advantage: Option<f64>,
    tore_slope: Option<f64>,
    tore_intercept: Option<f64>,
}

/// Tor-Raten in der Reihenfolge der Anfrage.
#[derive(Serialize)]
pub struct MatchPreviewBatchResponse {
    lambda_home: Vec<f64>,
    lambda_away: Vec<f64>,
}

pub async fn match_preview_batch(
    Json(payload): Json<MatchPreviewBatchRequest>,
) -> Result<Json<MatchPreviewBatchResponse>, (StatusCode, String)> {
    if payload.elo_home.is_empty() || payload.elo_home.len() != payload.elo_away.len() {
        return Err((
            StatusCode::BAD_REQUEST,
            format!(
                "elo_home and elo_away must be non-empty and of equal length, got {} and {}",
                payload.elo_home.len(),
                payload.elo_away.len()
            ),
        ));
    }

    let defaults = SimulationParams::default();
    let home_advantage = payload.home_advantage.unwrap_or(defaults.home_advantage);
    let tore_slope = payload.tore_slope.unwrap_or(defaults.tore_slope);
    let tore_intercept = payload.tore_intercept.unwrap_or(defaults.tore_intercept);

    let (lambda_home, lambda_away) = payload
        .elo_home
        .iter()
        .zip(&payload.elo_away)
        .map(|(&heim, &gast)| {
            crate::league_details::goal_rates(
                heim,
                gast,
                home_advantage,
                tore_slope,
                tore_intercept,
            )
        })
        .unzip();

    Ok(Json(MatchPreviewBatchResponse {
        lambda_home,
        lambda_away,
    }))
}

#[cfg(test)]
mod tests {
    //! Unit-Tests fuer `impl From<&SimulateRequest> for SimulationParams`.
    //!
    //! Leben hier statt in `api::tests`, weil `SimulateRequest`-Felder
    //! modul-privat sind und dieser Konstruktor keinen eigenen HTTP-Umweg
    //! (und damit keine Monte-Carlo-Zufallszahlen) braucht.
    use super::*;

    /// Minimaler Request: nur die Pflichtfelder, alle vier Modellkonstanten
    /// sowie `iterations` bleiben unbelegt.
    fn request_without_model_overrides() -> SimulateRequest {
        SimulateRequest {
            schedule: vec![[Some(1), Some(2), None, None]],
            group_of_team: None,
            relegation_places: None,
            eligibility_masks: None,
            tracked_teams: None,
            tracked_direct_places: None,
            tracked_playoff_places: None,
            elo_neutral: None,
            elo_values: vec![1500.0, 1500.0],
            team_names: None,
            iterations: None,
            seed: None,
            mod_factor: None,
            home_advantage: None,
            tore_slope: None,
            tore_intercept: None,
            adj_points: None,
            adj_goals: None,
            adj_goals_against: None,
            adj_goal_diff: None,
        }
    }

    #[test]
    fn params_from_request_without_overrides_equals_simulation_params_default() {
        let request = request_without_model_overrides();

        let params = SimulationParams::from(&request);
        let defaults = SimulationParams::default();

        assert_eq!(params.mod_factor, defaults.mod_factor);
        assert_eq!(params.home_advantage, defaults.home_advantage);
        assert_eq!(params.tore_slope, defaults.tore_slope);
        assert_eq!(params.tore_intercept, defaults.tore_intercept);
        assert_eq!(params.iterations, defaults.iterations);
    }

    #[test]
    fn params_from_request_setting_only_tore_slope_keeps_other_three_defaults() {
        let mut request = request_without_model_overrides();
        request.tore_slope = Some(0.0024058833); // Frauen-Wert, siehe CLAUDE.md

        let params = SimulationParams::from(&request);
        let defaults = SimulationParams::default();

        assert_eq!(params.tore_slope, 0.0024058833);
        assert_ne!(
            params.tore_slope, defaults.tore_slope,
            "der Testfall muss tatsaechlich vom Default abweichen"
        );
        assert_eq!(params.mod_factor, defaults.mod_factor);
        assert_eq!(params.home_advantage, defaults.home_advantage);
        assert_eq!(params.tore_intercept, defaults.tore_intercept);
    }
}

# Chancen-Verlauf, PR 1: Grundlagen – Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans.

**Goal:** Reproduzierbare Prognosen für fünf Ligen und eine neue Prognose nach
jeder Ergebniskorrektur, als Grundlage der Chancen-Seiten.

**Architecture:** `/simulate` nimmt einen optionalen Seed. R leitet ihn aus einem
Hash der Simulationseingaben ab. Der Loop vergleicht Ergebnisse statt IDs.

**Tech Stack:** Rust (axum, rand), R (httr, digest), testthat, mockery

**Spec:** `docs/superpowers/specs/2026-12-30-chancen-verlauf-design.md`

## Global Constraints

- Ohne `seed` bleibt das Verhalten von `/simulate` unverändert.
- Modellkonstanten stehen nur in Rust (ADR 0002).
- `RCode/` bleibt lint-frei (lintr 3.4.0, 120 Zeichen).
- Nach der Testfreigabe wird kein Test mehr geändert; Konflikte klärt Christoph.

## Review Focus

- Wertung ohne Tore: keine Simulation, wie bisher (bestehender Gating-Test).
- Zurückgenommenes Ergebnis (FT → NS): neue Simulation.
- Seed in JSON: Ganzzahl, nie Exponentialschreibweise.
- Integer- oder Double-Tore, tibble oder data.frame: derselbe Schlüssel.
- Regionalligen: kein Seed.

### Task 1: Seed in der Engine

**Files:** `league-simulator-rust/src/api/handlers.rs`,
`src/monte_carlo/mod.rs` (Kommentar), Test `src/api/tests.rs`

- [ ] `SimulateRequest.seed: Option<u64>`; `simulate_league` wählt
      `run_monte_carlo_simulation_seeded` bei `Some`. Der Batch-Endpunkt geht
      über `simulate_league_internal` und erbt es.
- [ ] `cargo test` grün

### Task 2: Seed im R-Client

**Files:** `RCode/rust_integration.R`, Test `test-rust_integration.R`

- [ ] `simulate_league_rust(..., seed = NULL)`,
      `leagueSimulatorRust(..., seed = NULL)`; als Integer senden, nur wenn gesetzt

### Task 3: Schlüssel und Seed

**Files:** `RCode/chancen_verlauf.R` (neu), Test `test-chancen_verlauf.R`

- [ ] `sim_schluessel(spielplan, n, tormodell = list(), masken = NULL)` → String
- [ ] `sim_seed(schluessel)` → Integer in 0 … 2^28 − 1

### Task 4: `chancen_slug`

**Files:** `RCode/league_views.R`, Test `test-league_views.R`

- [ ] Feld nur für die fünf Ligen der Spezifikation

### Task 5: Auslöser und Seed im Loop

**Files:** `RCode/update_all_leagues_loop.R`,
Test `test-update_all_leagues_loop-ausloeser.R`

- [ ] `.fixtures_ergebnis_signatur(fixtures)` ersetzt `.fixtures_beendet_ids()`;
      Vergleich per `setequal()`
- [ ] Seed für Ligen mit `chancen_slug`; `chancen_verlauf.R` im Loop sourcen

### Task 6: Zonen in eigener Einheit

**Files:** `RCode/saisonausgaenge.R` (neu), `RCode/hingucker.R`,
Tests `test-saisonausgaenge.R`, `test-hingucker.R`, `helper-hingucker.R`

- [ ] `liga_ausgaenge()`, `.hg_hole()`, `.hg_panel_spalten()` verschieben;
      `hingucker.R` sourct die neue Einheit
- [ ] Volle Suite mit Rust-Server, Lint, dann PR aus dem Entwurf nehmen

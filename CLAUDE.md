# CLAUDE.md

This file provides essential context for Claude Code when working with the League Simulator codebase.

## Project Overview

League Simulator is a football league prediction system using Monte Carlo simulations and ELO ratings to predict final standings for German football leagues (Bundesliga, 2. Bundesliga, 3. Liga).

## Quick Commands

```r
# Run all tests
source("tests/testthat.R")

# Run a single test file
testthat::test_file("tests/testthat/test-prozent.R")

# Install R dependencies from packagelist.txt
packages <- readLines("packagelist.txt")
install.packages(packages[!packages %in% installed.packages()[,"Package"]])

# Render the static site from the committed fixture and preview it locally
Rscript scripts/preview_site.R

# Preview including ELO-Verlauf pages (needs the Rust server for the fixture)
# Rscript scripts/verlauf_fixture.R /tmp/ld.rds
# Rscript scripts/preview_site.R ShinyApp/data/Ergebnis.Rds /tmp/site /tmp/ld.rds

# Chancen pages too (synthetic data, also needs the Rust server)
# Rscript scripts/chancen_fixture.R /tmp/ch.rds
# Rscript scripts/preview_site.R ShinyApp/data/Ergebnis.Rds /tmp/site /tmp/ld.rds /tmp/ch.rds
```

```bash
# Build and run the production Docker stack
docker build -t league-simulator:latest .
docker-compose up -d

# Season transition
Rscript scripts/season_transition.R 2025 2026 --non-interactive
```

## Architecture

Four main components:
1. **Simulation Engine** - Rust-based Monte Carlo simulations with ELO ratings (REST seam at `localhost:8080`)
2. **Scheduler** - Automated updates at match times (Berlin timezone)
3. **Season Transition** - Handles promotions/relegations between seasons
4. **Static Site** - self-contained HTML pages rendered by the scheduler into `STATIC_SITE_DIR`, served by Caddy at fussball.csdatascience.de: ten league views, the Regionalliga promotion page, Hingucker der Woche (`hingucker.html`: the five most interesting games of the next seven days across all leagues), Methodik, and one ELO-Verlauf page per league (`<slug>-verlauf.html`, Bundesliga: `bundesliga-verlauf.html`), and one Chancen page per league (`<slug>-chancen.html`, Bundesliga: `bundesliga-chancen.html`: season outcomes over time per club as one inline SVG chart each, `assets/chancen.js` only highlights and opens the large view, plus the embedded `#chancen-daten` JSON a phone widget reads) — 33 pages in total. Heatmaps are inline HTML; the ELO-Verlauf chart is drawn client-side by `assets/verlauf.js` (#184). `scripts/preview_site.R` renders a local preview from a saved fixture

For detailed architecture, see @docs/architecture/overview.md

## Required Environment

```bash
RAPIDAPI_KEY=your_api_key  # Required for API-Football access
```

For all environment variables, see @docs/deployment/quick-start.md

## Modellkonstanten

Zwei Parametergruppen bestimmen jede Prognose. Sie leben **ausschliesslich
im Rust-Server** (`league-simulator-rust/src/models/mod.rs`); R sendet sie
nur, wenn eine Liga bewusst abweicht (ADR 0002).

| Konstante | Wert | Gilt für |
|---|---|---|
| `home_advantage` | 40 | alle Ligen |
| `mod_factor` (k) | 20 | alle Ligen |
| `tore_slope` | 0.0017854953143549 | Herren-Ligen |
| `tore_intercept` | 1.3218390804597700 | Herren-Ligen |
| `tore_slope` | 0.0024058833 | **Frauen-Ligen** (82, 1034) |
| `tore_intercept` | 1.6527603153 | **Frauen-Ligen** (82, 1034) |

**Warum das Tormodell je Liga abweichen darf — aber fast nie sollte:** ELO
ist das Einzige, was ein Team über eine Ligagrenze mitnimmt. Nur wenn Ligen,
die Mannschaften austauschen, dasselbe Tormodell benutzen, bedeutet ein
ELO-Wert dies- und jenseits der Grenze dasselbe. Massgeblich ist deshalb
nicht die einzelne Liga, sondern die **Wechselgemeinschaft**:

- *Herren* (78, 79, 80, 83–87) — tauschen Teams aus, ein gemeinsames Tormodell.
- *Frauen* (82, 1034) — untereinander verbunden, nie mit den Herren,
  daher ein eigenes.

Die Frauen-Werte sind an 1917 Spielen geschätzt und out-of-sample validiert
(Brier −2,96 %); Herleitung in
[`docs/reports/2026-09-05-frauen-tormodell.md`](docs/reports/2026-09-05-frauen-tormodell.md).

**Bekannte Schwächen** (Projekt „Prognosequalität", Sommer 2027):
`E[Tore/Spiel] = 2 × tore_intercept` — der Herren-Wert impliziert 2,64 Tore
gegen gemessene 3,18 in der Bundesliga. Und das unabhängige Poisson-Modell
trifft die Form der Ergebnisverteilung nicht (Überdispersion 1,20), mit je
Liga verschiedener Richtung bei den Remis: Bei den Frauen-Ligen liegt es
3,7 Prozentpunkte **zu hoch** (19,9 % gegen 16,2 %), in der 2. Bundesliga
ist die beobachtete Quote (26,1 %) dagegen gar nicht darstellbar, weil sie
auf der Poisson-Obergrenze von 26,14 % liegt — dort sind es **zu wenige**. Beides braucht ein korreliertes
Tormodell (Dixon-Coles), keine neuen Parameterwerte. Siehe
[`docs/reports/2026-09-05-liga-empirie-zehn-ligen.md`](docs/reports/2026-09-05-liga-empirie-zehn-ligen.md).

## Conventions

Shared vocabulary lives in `CONTEXT.md`; architecture decisions in `docs/adr/`.

When adding helper functions in `RCode/` that operators run outside the production call graph: provide a `scripts/` wrapper, document it in `docs/user-guide/`, default destructive operations to dry-run with explicit `--confirm`.

## Current Status

- **Season**: 2026-2027 (`SEASON=2026`)
- **API**: api-football via RapidAPI — Pro plan ($19/month): 7,500 requests/day
  (then $0.0025/request), rate limit 300 requests/minute, 10 GB bandwidth/month.
  Typical usage is ~500 requests on an idle day, up to ~3,900 on a full match
  day (#190) — both well within the daily 7,500 quota.


## Agent skills

### Issue tracker

GitHub Issues (`gh`-CLI), Repo chrisschwer/League-Simulator-Update. See `docs/agents/issue-tracker.md`.

### Triage labels

Standard-Vokabular: needs-triage, needs-info, ready-for-agent, ready-for-human, wontfix. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context; das Glossar ist `CONTEXT.md` (nicht `GLOSSARY.md`), ADRs in `docs/adr/`. See `docs/agents/domain.md`.

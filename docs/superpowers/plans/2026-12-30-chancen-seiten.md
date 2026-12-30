# Chancen-Seiten: Implementierungsplan (PR 2)

**Ziel:** Fünf statische Seiten zeigen je Verein die Saisonausgänge im Verlauf,
mit eingebettetem JSON für das Widget.

**Spezifikation:** `docs/superpowers/specs/2026-12-30-chancen-verlauf-design.md`.
Grundlagen (Seed, Auslöser, Zonen-Einheit) sind mit PR #367 da.

**Vorgabe:** Nach der Testfreigabe ändern sich keine Tests mehr. Konflikt heißt
anhalten und zurückfragen.

## Präzisierungen gegenüber der Spezifikation

- **Schlüssel im Speicher:** Ein Punkt wird über einen Hash der sichtbaren
  Spieldaten, der TeamList-Zeilen und der Iterationen wiedergefunden, ohne
  `transform_data()` je Stichtag. Statt der Anstoßzeiten geht die Reihenfolge der
  Spiele ein. Eine Verlegung ohne neue Reihenfolge kostet also nichts. Der Seed
  folgt weiter aus `sim_schluessel()`.
- **`liga` im JSON** kommt aus `plot_title`, nicht aus `nav_label`: Dort heißen
  Herren- und Frauen-Bundesliga beide „Bundesliga“.
- **`stand`** ist der Zeitpunkt der letzten Seitenerzeugung. Eine
  Leerlaufrunde füllt Lücken, hat aber keine neuen Ergebnisse gesehen.
- Scheitert das Festhalten eines neuen Hauptlaufs, gibt es für diese Liga keine
  Daten; ihre alte Seite bleibt stehen, statt der Ligaseite zu widersprechen.

## Task 1: Rechnung (`RCode/chancen_verlauf.R`)

Tests: `test-chancen_verlauf-stichtage.R`, `-rechnung.R`, `-daten.R`.

| Funktion | Ergebnis |
|---|---|
| `chancen_stichtage(fixtures)` | ISO-Daten, aufsteigend, ohne Startpunkt |
| `chancen_stand(fixtures, stichtag)` | Spieldaten am Abend des Stichtags; `NA` = Startpunkt |
| `chancen_zonen(key, prognose)` | Matrix Kürzel × Zonen |
| `chancen_speicher_neu()` | Environment mit `haupt` und `punkte`; `.chancen_speicher` ist der des Prozesses |
| `chancen_hauptlauf_merken(key, fixtures, teams, prognose, n, speicher)` | hält Grundlage und letzten Punkt fest |
| `chancen_nachrechnen(budget_s = 20, speicher, jetzt = Sys.time)` | Schlüssel der Ligen mit neuen Punkten, unsichtbar |
| `chancen_daten(key, league_entry, stand, speicher)` | Daten der Seite oder `NULL` |

- [x] Umsetzen, bis die drei Dateien grün sind; Lint; Commit.

## Task 2: Seite (`RCode/render_chancen.R`, `site.css`)

Test: `test-render_chancen.R`. `render_chancen_page(view, daten, output_dir, now,
mtime, chancen_ziele)`, geladen von `generate_static_site.R`. Klassen
`chancen-verein`, `spark-linie`, `spark-ende`, `zwert`, `zdelta`, `zspanne`.

- [x] Umsetzen, Test grün, Commit.

## Task 3: Generator

Test: `test-generate_static_site-chancen.R`. Argument `chancen` für
`generate_static_site()`; `chancen_seiten_schreiben(chancen, output_dir, now,
waittime)`; Seitenart `"chancen"`; `.verlauf_ziele_aus_bestand(output_dir, feld)`.

- [x] Umsetzen, dazu alle `generate_static_site`-Tests grün, Commit.

## Task 4: Loop und Frühlauf

Tests: `test-update_all_leagues_loop-chancen.R`, `test-updateScheduler.R`.
Argument `chancen_budget_s = 20`; im Frühlauf 300.

- [x] Umsetzen, dazu alle Loop-Tests grün, Commit.

## Task 5: Vorschau

Tests: `test-scripts-chancen_fixture.R`, `test-scripts-preview_site.R`.
`scripts/chancen_fixture.R <chancen.rds>`, viertes Argument für `preview_site.R`.

- [x] Umsetzen, Commit.

## Task 6: Doku und Abnahme

- [x] Nachtrag in ADR 0002; Seitenzahl 23 → 28 in `CLAUDE.md`, `overview.md`,
  `static-site.md`, `CONTEXT.md`; Begriff „Stichtag“ in `CONTEXT.md`.
- [x] Volle Suite mit Rust-Server, `cargo test`, Lint.
- [x] Kaltstart mit vollem Spielplan messen.
- [x] Sichtprüfung 1280 und 390 px, hell und dunkel, ohne JavaScript.
- [ ] Abnahme der Gestaltung durch Christoph.

## Review Focus

- Wertung eines Spiels, dessen Anstoß noch bevorsteht: Der Stichtag läge in der
  Zukunft. Selten, bewusst hingenommen; die Zahlen bleiben richtig.
- Leere Spieldaten einer Liga: kein Absturz, alte Seite bleibt.
- Rust-Server weg: eine Meldung je Liga und Runde, kein Abbruch.

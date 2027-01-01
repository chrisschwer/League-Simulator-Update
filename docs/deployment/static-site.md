# Static Site

After each simulation cycle the scheduler renders twelve prognosis pages (one per
active league, plus the Regionalliga promotion page, Hingucker der Woche and Methodik) and, for each
league with league data, one ELO-Verlauf page (`<slug>-verlauf.html`, #184), plus one Chancen
page per league (`<slug>-chancen.html`) —
33 pages in total — into
`STATIC_SITE_DIR` (default `ShinyApp/public`, `/app/ShinyApp/public` in the
container). A plain web server serves that directory — there is no Shiny
runtime, no `rsconnect`, and no deployment credentials.

This replaced the shinyapps.io deployment in August 2026. Background:
[ADR 0001](../adr/0001-statische-seiten-statt-gehostetem-shiny.md) and the
[design](../superpowers/specs/2026-07-26-static-site-generation-design.md).

## Output

```
ShinyApp/public/
├── index.html          # Bundesliga
├── <league>.html       # one per active league (ten since the Sept. 2026 expansion)
├── rl-aufstieg.html    # Regionalliga promotion page
├── hingucker.html      # Hingucker der Woche: the five most interesting games of the next seven days (fewer than five: the next five games, plus everything up to that week's Sunday)
├── methodik.html       # Methodik, content from RCode/site_assets/methodik_content.html
├── <league>-verlauf.html  # ELO-Verlauf per league (#184); written when league data is present, kept otherwise (#289)
├── <league>-chancen.html  # season outcomes over time (Bundesliga: bundesliga-chancen.html), with embedded #chancen-daten JSON
└── assets/
    ├── site.css
    ├── verlauf.js      # draws the ELO-Verlauf chart in the browser (#184)
    ├── chancen.js      # highlighting and large view on the Chancen pages (charts are drawn in R)
    ├── favicon.svg
    └── fonts/*.woff2
```

Page filenames and navigation grouping come from the league registry
(`RCode/league_registry.R`, `nav_group`), not a fixed list — see
[`RCode/generate_static_site.R`](../../RCode/generate_static_site.R).

There are no PNGs — the probability heatmap is an HTML table with a
per-cell background colour, generated inline by
[`RCode/generate_static_site.R`](../../RCode/generate_static_site.R).

Total size is a few hundred KB. Writes are idempotent, so regenerating every
2 minutes during a matchday costs nothing.

The pages are self-contained. The "stale" banner (data older than 24 h) is
decided **in the browser**: each page embeds its generation time in
`<time id="generated" datetime="…">` and a few lines of inline JS reveal the
hidden banner. A page that is no longer re-rendered therefore still warns
its readers.

### Files across cycles (#289)

The output directory outlives the cycles; a cycle does not start from an
empty directory. The generator therefore keeps navigation and file set in
step:

- **League without ELO-Verlauf in this cycle** (no `league_data` entry, no
  `matches`, `elo_verlauf_daten()` fails) or **write error** for its
  Verlauf page: the existing `<slug>-verlauf.html` from the last good cycle
  stays. The league page and the navigation of the other Verlauf pages keep
  linking it as long as the file exists. Its embedded timestamp stays old, so
  the stale banner marks it after 24 h. Only its navigation block is
  refreshed, so it never points at a deleted page and lists Verlauf pages
  created since.
- **Navigation follows the files, not the cycle's data:** the Verlauf
  targets are taken from the files present after writing. A league whose
  Verlauf page has never been written successfully gets no link.
- **League without results in this cycle:** its league page stays as well
  (with refreshed navigation).
- **League no longer in the registry** (`league_views()`): its league page
  and Verlauf page are deleted. Only files directly in the output directory
  whose name follows the generator's pattern (`<slug>.html`,
  `<slug>-verlauf.html`) **and** whose content marks them as a generated
  league or Verlauf page are removed. `assets/`, `methodik.html`,
  `rl-aufstieg.html`, subdirectories and any foreign file stay untouched.

## Serving it (production: named volume + Caddy)

The scheduler and the web server share a Docker **named volume**. The
reference `docker-compose.yml` in this repo mounts it at the output directory:

```yaml
    volumes:
      - fussball-site:/app/ShinyApp/public
volumes:
  fussball-site:
    external: true
```

Create the volume once on the host. The image already contains
`/app/ShinyApp/public` owned by `appuser` (uid 1001), so Docker seeds a fresh
volume with the right ownership; the `chown` is a belt-and-braces step for
volumes created by other means:

```bash
docker volume create fussball-site
docker run --rm -v fussball-site:/v alpine chown 1001:1001 /v
```

Mount the same volume read-only into the Caddy container and serve it:

```yaml
# web server compose file
services:
  caddy:
    volumes:
      - fussball-site:/srv/fussball:ro
volumes:
  fussball-site:
    external: true
```

```caddyfile
fussball.example.org {
    root * /srv/fussball
    file_server {
        hide .*          # Betriebszustand (.fruehlauf) nicht ausliefern
    }
    encode zstd gzip
    header /assets/* Cache-Control "public, max-age=300"
    header *.html Cache-Control "no-cache"
}
```

The stylesheet link carries a hash of the file (`assets/site.css?v=…`), so a
deploy with new CSS reaches browsers at once despite the five-minute cache.
`verlauf.js` and the fonts have no such hash.

`hide .*` matters: the scheduler keeps its early-run marker `.fruehlauf` in the
site volume, which must not be served publicly.

Restart Caddy after adding the volume (`docker compose up -d caddy`) and
validate with `docker compose exec caddy caddy validate --config /etc/caddy/Caddyfile`.
Until the first render, copy a placeholder `index.html` into the volume so the
address never answers 404.

## Deployment host layout

```
/opt/<host>/fussball/
├── compose.yml   # copy of this repo's docker-compose.yml, image pinned to :<sha>
└── .env          # RAPIDAPI_KEY=…, SEASON=2026   (chmod 600)
```

Images are built by CI on every push to `main` and pushed as
`chrisschwer/league-simulator:latest` and `:<sha>`. On the host only **pull**;
pin `image:` to the `<sha>` tag and update deliberately (no `latest`, no
auto-updater).

```bash
cd /opt/<host>/fussball
docker compose pull && docker compose up -d
docker compose logs -f scheduler
```

## Verifying

```bash
docker compose ps                                   # fussball-scheduler healthy
docker run --rm -v fussball-site:/v alpine ls -la /v  # 33 HTML + assets/, owner 1001
curl -sI https://fussball.example.org/              # 200, Cache-Control: no-cache
curl -s  https://fussball.example.org/ | grep -c Saisonprognose
```

Check the logs for the first loop at 11:00 **MESZ/MEZ** — `TZ=Europe/Berlin`
is load-bearing for the scheduler's wall-clock window.

## Generating manually

Use [`scripts/preview_site.R`](../../scripts/preview_site.R) — it passes
through every object in the saved fixture, not just the four objects from
before the league expansion, so it renders all twelve prognosis pages. The
ELO-Verlauf pages need league data (third argument, see
`scripts/verlauf_fixture.R`); without it they are skipped:

```bash
Rscript scripts/preview_site.R
```

Inside the container: `docker compose exec scheduler Rscript scripts/preview_site.R`.

## Rollback

There is no code-level rollback to shinyapps.io — the deploy path was removed
(ADR 0001). During a migration, keep the previous container running on the
old host until the new one has served a full matchday; that container is the
rollback.

## Local preview

There is no Shiny app to preview against — `ShinyApp/app.R` and the Shiny
dependency were removed with the relaunch. To preview the generated site
locally, render it with [`scripts/preview_site.R`](../../scripts/preview_site.R)
and open the printed path in a browser:

```bash
Rscript scripts/preview_site.R
```

By default it reads `ShinyApp/data/Ergebnis.Rds` and renders into a fresh
`tempdir()`; pass an alternate `Ergebnis.Rds` path and/or output directory as
arguments.

## Chancen pages: how the history fills up

The history is not stored. The scheduler recomputes one simulation per matchday
date and league and keeps the points in memory, so after the nightly restart it
starts empty. The 00:30 early run gets up to 1800 seconds to refill it (about 0.5 s per
point: four to five minutes at the winter break, roughly double by May), every
later round (idle ones included) up to 20 seconds, newest dates first. Until
then the lines have gaps and the JSON holds `null`. After a deploy during the day
expect 30 to 40 minutes until all ten leagues are complete. Each round that computed
something logs one line:

```
Chancen-Verlauf: 40 Punkte gerechnet, 0 fehlen noch (3.1 s)
```

Regionalliga points also depend on the 2. Bundesliga, the 3. Liga and, for Nord,
on Bayern, each as of the same date. Every date with results in any of these
leagues is a point, so a Regionalliga line may end after its own last match. If one of them has no successful simulation
yet, only the Regionalliga history pauses:

```
Chancen-Verlauf: rl_nord ruht: kein Hauptlauf von dritte_liga
```

If the count of missing points does not fall over several rounds, look for
`Chancen-Verlauf` errors just above it. Design:
[spec](../superpowers/specs/2026-12-30-chancen-verlauf-design.md),
[chart design](../superpowers/specs/2027-01-01-chancen-grafik-design.md),
[Regionalligen](../superpowers/specs/2027-01-01-chancen-regionalligen-design.md) and
[ADR 0002](../adr/0002-spieldetails-deterministisch-zur-renderzeit.md).

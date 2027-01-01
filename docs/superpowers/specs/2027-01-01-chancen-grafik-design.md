# Chancen-Seiten: eine Grafik je Verein, mit Großansicht

Entwurf vom 01.01.2027, freigegeben von Christoph. Ersetzt im
[Entwurf vom 30.12.2026](2026-12-30-chancen-verlauf-design.md) den Abschnitt „Seite“, soweit er
die Darstellung betrifft.

## Absicht

Rückmeldung von Christophs Bruder zu den Chancen-Seiten (#369): Unklar sei, ob links Spieltag 1 steht, und die drei Werte könnten farbig in *einer* Grafik mit Skala 0–100 laufen. Christoph ergänzt: intuitive Farben, ein höheres Fenster bei Klick auf den Verein, hellgraue Nebenlinien, die beim Überfahren farbig werden.

Heute fehlt die Zeitachse, und die Skala 0–100 gilt zwar, ist bei 36 px ohne Hilfslinien aber nicht zu erkennen. Ziel: Die Grafik erklärt Zeitraum und Skala selbst, der Lead wird kürzer.

### Erwogene Wege

| Weg | Urteil |
|---|---|
| **A. Eine Grafik je Verein, farbige Linien** | von Christoph gewählt: zeigt, wie sich Ausgänge ablösen, bei kaum mehr Höhe |
| B. Sparklines mit Achsen | bleibt flach, Vergleich über drei Zeilen |
| C. Gestapelte Flächen | mittlere Schichten schlecht ablesbar |

A hebt zwei Festlegungen des Entwurfs vom 30.12. auf: „keine Farbe je Zone“ und „ohne JavaScript“. Ohne JavaScript bleibt die Seite aber vollständig lesbar.

## Gestaltung

### Kleine Grafik in der Liste

```
Bayer Leverkusen                                              ⤢ Größer
100 % ┤                                 Ausgang            heute   zuletzt  Spanne
      │            ___/──● CL           ━ Champions League  71 %   −1,2   42 % bis 74 %
 50 % ┤──\____/───/                     ═ Meister           18 %   +0,9   <1 % bis 18 %
      │ ·····          __● Meister      ━ Europa League      7 %   +0,2    7 % bis 18 %
  0 % ┤──────·····───/──● EL            ▸ Weitere Saisonausgänge
      └┬─────┬────┬────┬──┬
  Saisonstart Okt  Nov  Dez 20.12.
```

- **Farbig**: die Zonen aus `team$top` (höchstens drei). **Hellgrau und dünn** (`···`): alle übrigen, ohne Endpunkt und Namen.
- **Überfahren** einer Linie oder Tabellenzeile färbt diese Zone ein und dämpft die anderen. Das gilt auch für Tastaturfokus und Antippen.
- **y-Achse**: Hilfslinien und Beschriftung bei 0, 50, 100 %.
- **x-Achse**: nach Datum. Links „Saisonstart“, Marken zum Monatsersten, rechts das **Datum des letzten Stichtags** statt „heute“, sonst wäre die Achse in der Winterpause falsch. Kollidierende Monatsnamen entfallen.
- **Linienenden**: Punkt und Kurzname in Textfarbe; bei Kollision auseinandergeschoben, Reihenfolge bleibt.
- **Wertetabelle** daneben mit Linienmuster. Weitere Ausgänge im `<details>` nur als Zahlen.
- **Maße**: viewBox etwa 360 × 130. Unter 760 px steht die Tabelle unter der Grafik.

### Legende für alle Vereine

- Über der Liste stehen alle Zonen der Liga als Knöpfe mit Linienmuster. Die Leiste **bleibt beim Scrollen oben stehen**.
- **Klick stellt eine Zone fest**: Ihre Linie ist dann bei allen Vereinen farbig, auch wo sie sonst hellgrau wäre, dort mit heutigem Wert am Linienende. Alles andere tritt zurück. Ein zweiter Klick löst sie. So geht es auch beim Scrollen und am Handy.
- Überfahren zeigt dasselbe nur vorübergehend. Es ist immer höchstens eine Zone festgestellt (`aria-pressed`).
- Am Handy ist die Leiste einzeilig und seitlich scrollbar, damit sie keinen Platz frisst. Ohne JavaScript ist sie eine reine Legende.

### Großansicht

- Klick auf Vereinsname, Grafik oder „Größer“ öffnet ein natives `<dialog>`: etwa 900 px breit und 500 px hoch, am Handy bildschirmfüllend und hochkant.
- y-Achse mit Hilfslinien alle 10 %. Aus 12 Punkten Anstieg werden so rund 50 px statt 4.
- **Alle** Zonen sind farbig, soweit sie je 1 % erreicht haben; der Rest ist hellgrau. Darunter die vollständige Wertetabelle, mit demselben Hervorheben.
- Schließen per Knopf, Esc oder Klick daneben; der Fokus kehrt zurück.
- R zeichnet dafür zwei weitere Größen, quer und hochkant; CSS zeigt je nach Breite eine davon.
- Ohne JavaScript erscheint „Größer“ nicht.

### Farben

Die Farbe hängt an der Zone, nie am Rang. **Gestrichelt** heißt: Der Platz führt in weitere Spiele (Relegation, Qualifikation).

| Zone | Bild dahinter | hell | dunkel |
|---|---|---|---|
| Meister | Silber der Schale | Kern `#c3c9d0`, Kontur `#6e7780` | Kern `#c3c9d0`, Kontur `#737b84` |
| Champions League; gestrichelt: deren Quali | Blau | `#183d9c` | `#1d60bc` |
| Europa League | Orange | `#e2700f` | `#ff7f2a` |
| Conference League Quali, gestrichelt | Grün des Wettbewerbs | `#4fb08a` | `#4fc2a0` |
| Aufstieg | sattes Grün | `#1a6b12` | `#4fb845` |
| Relegation nach oben, gestrichelt | helles Grün | `#6fb56a` | `#9fdc98` |
| DFB-Pokal; gestrichelt: Relegation nach unten | Gold des Pokals, Ocker der Ligatabelle | `#c9a227` | `#f0c95a` |
| Mittelfeld | Grau | `#807b73` | `#8a857e` |
| Abstieg | Rot | `#c8102e` | `#d42a3a` |

- Stand nach Christophs Durchsicht im Browser: Grüntöne getauscht, Mittelfeld heller, Rot kräftiger, Silber im Dunkeln abgetönt.
- **Silber gegen Grau**: Meister ist eine breitere helle Linie mit dunkler Kontur, Mittelfeld eine flache graue, Nebenlinien sind haarfein. Die Form trägt den Unterschied.
- Pokal und Relegation nach unten teilen sich das Gold, treffen aber in keiner Liga aufeinander. „Relegation“ liegt in der 3. Liga oben, in der Bundesliga unten; maßgeblich ist die Lage zu „Mittelfeld“ in `daten$zonen`.
- Trennbarkeit bei Rot- und Grünschwäche: durchgezogene Linien untereinander mindestens ΔE 8 (Ziel: 8). Paare aus durchgezogen und gestrichelt dürfen darunter liegen, weil das Muster mitträgt. Helles Grün, Gold und Conference-Grün haben auf Weiß unter 3:1 Kontrast; Kurznamen und Wertetabelle gleichen das aus.

### Lead

> Wie sich die Aussichten jedes Vereins seit Saisonstart entwickelt haben. Ganz links steht die Prognose vor dem ersten Spiel, ganz rechts die aktuelle. Farbig sind die bis zu drei derzeit wahrscheinlichsten Saisonausgänge; gestrichelte Linien führen in weitere Spiele, also Relegation oder Qualifikation. Frühere Werte sind mit dem heutigen Modell nachgerechnet und können von dem abweichen, was damals hier stand. Die Veränderung gilt in Prozentpunkten seit dem vorigen Tag mit Ergebnissen.

Mit JavaScript ergänzt: „Ein Klick auf einen Ausgang in der Legende hebt ihn bei allen Vereinen hervor, ein Klick auf einen Verein öffnet die große Ansicht.“ Vor Saisonbeginn nur der bestehende Hinweis und die Zahlen.

### Nicht-Ziele

Datenblock `#chancen-daten` (Widget-Vertrag), Berechnung, Zonenauswahl, Regionalligen und ELO-Verlauf bleiben unverändert. Keine Wertanzeige je Punkt beim Überfahren.

## Umsetzung

Branch `feat/chancen-grafik` von `origin/main` (lokales `main` liegt 14 Commits zurück). Die zwei unversionierten `scripts/*forecast_quality.R` nicht anfassen. Reihenfolge: Spec, Tests, Code.

1. **Spec**: diesen Entwurf als `docs/superpowers/specs/2027-01-01-chancen-grafik-design.md` ablegen, Verweis im Entwurf vom 30.12.
2. **`RCode/render_chancen.R`**
   - Zonentabelle (Zone und Lage → CSS-Klasse, gestrichelt, Kurzname); unbekannte Zonen brechen mit klarer Meldung ab.
   - `.chancen_grafik(team, daten, mass)` ersetzt `.chancen_sparkline()` und zeichnet alle Größen. So gibt es nur eine Zeichenlogik, in R; JavaScript zeichnet nichts. Lückenlogik und `.chancen_x()` weiterverwenden.
   - Helfer für Achsenmarken (deutsche Monatsnamen fest, nicht aus der Locale) und Entzerrung der Endnamen.
   - Je Verein ein `<dialog>` mit großer Grafik; Zeilen ohne SVG, mit Linienmuster.
   - `.chancen_prozent()`, `.vorzeichen()`, `.chancen_json()` bleiben.
3. **`RCode/site_assets/chancen.js`** (neu, klein): Dialog öffnen und schließen, Hervorheben je Verein und über die Legende, beides über `data-zone`; es schaltet nur Klassen um. In `.copy_assets()` (`generate_static_site.R`) aufnehmen wie `verlauf.js`.
4. **`RCode/site_assets/site.css`**: Farb-Tokens hell und dunkel, `svg.spark`-Regeln ersetzen, Layout, mitscrollende Legende, Dialog.
5. **Doku**: `docs/deployment/static-site.md` (Assets, „a sparkline has gaps“), Kopfkommentar von `render_chancen.R`.

Seitengröße: heute 156 KB, komprimiert 31 KB. Die Großansichten vervielfachen das; unkritisch.

### Bestehende Tests, die sich ändern müssen

Alle in `tests/testthat/test-render_chancen.R`. Die Freigabe dieses Plans gilt als Freigabe dieser Änderungen, nicht weiterer:

- gemeinsame Skala und Datumsachse, Lücken: lesen Linien künftig aus der Vereinsgrafik
- SVG-Anzahl und Textalternative: drei Grafiken je Verein (klein, groß, hoch), ein Label mit den gezeigten Zonen; weiterhin keine Farben im Markup
- „Linie in `--ink`, Endpunkt in `--akzent`“: ersetzt durch Farbe je Zone
- Lead-Wortlaut: „mit dem heutigen Modell nachgerechnet“
- „braucht kein JavaScript“: prüft künftig, dass Grafik und Werte ohne Skript im HTML stehen und nichts nachgeladen wird; `chancen.js` ist erlaubt
- Reihenfolge und Zeileninhalt: nur der Lesehelfer, weil Zonen zusätzlich im Dialog stehen
- Lesehelfer `rc_verein()`, `rc_zeile()`, `rc_pfad()`, `rc_x()`, `rc_y()`

Unverändert bleiben JSON-Schema, Maskierung, Vorsaison und Titel.

**Neue Tests:** jede Zone aller fünf Ligen zugeordnet, je Liga keine doppelte Darstellung; „Relegation“ je nach Lage; Achse mit Saisonstart, Monaten, letztem Stichtag; Endnamen überlappen nicht; nur ein gespielter Stichtag; Nebenlinien ohne Endnamen; `chancen.js` wird kopiert. Mit jsdom (`helper-js.R`): Öffnen, Schließen, Fokus, Hervorheben je Verein; Legende feststellen, wechseln, lösen, und dass Überfahren die Feststellung nicht aufhebt.

## Verifikation

1. `testthat::test_file()` für `test-render_chancen.R` und `test-generate_static_site-chancen.R`, dann ganze Suite und R-Lint.
2. Rust-Server starten, `scripts/verlauf_fixture.R`, `scripts/chancen_fixture.R`, `scripts/preview_site.R`. Alle drei Fixture-Stände im Browser ansehen: breit und 375 px, hell und dunkel, Dialog und Hervorheben. Besonders prüfen: Silber gegen Grau, Kollisionen, Antippen am Handy.
3. Screenshots an Christoph, bevor gepusht wird; Farbtöne lassen sich dort noch nachstellen. Danach Push und PR. Deployment auf Eddie ist ein eigener Schritt nach dem Merge.

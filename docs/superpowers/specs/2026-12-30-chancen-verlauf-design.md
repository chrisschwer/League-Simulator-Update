# Saisonausgänge im Verlauf: Sparklines je Verein und Zone

Entwurf vom 30.12.2026, freigegeben von Christoph. Umsetzung in zwei PRs:
Grundlagen (Seed, Auslöser, Zonen-Einheit), dann Verlauf und Seite.

## Absicht

Die Verlaufsseite (#184) zeigt nur die ELO, die Ligaseite nur den heutigen
Stand der Saisonausgänge. Es fehlt die Antwort auf: „Wie hat sich die
Abstiegsgefahr des HSV entwickelt?“ Zweiter Abnehmer ist ein iPhone-Widget, das
die Seite per GET liest wie ein Browser.

**Nicht-Ziele:** API, Endpunkt, Port, JSON-Datei oder CORS-Freigabe;
Regionalligen (eigener Schritt); frühere Saisons; Ligavergleich; das Widget.

## Erwogene Wege

| Weg | Urteil |
|---|---|
| **Nachrechnen je Stichtag** | gewählt: deckt die ganze Saison ab, braucht keine Persistenz |
| Prognosen ab jetzt speichern | hält die echten damaligen Zahlen fest, beginnt aber mitten in der Saison und braucht eine Persistenzschicht |
| In die ELO-Verlaufsseite einbauen | vermischt Stärke und Saisonausgang |

## Rechnung

- **Stichtag**: Berliner Kalendertag mit mindestens einem feststehenden Ergebnis
  der Hauptrunde, dazu ein Startpunkt (`null`) vor dem ersten Spiel.
- Je Stichtag werden Ergebnisse mit späterem Anstoß ausgeblendet, **vor**
  `transform_data()`. Start-ELO, Tormodell und Berechtigungsmasken sind die des
  Hauptlaufs.
- Der letzte Punkt ist die aktuelle Prognose selbst, bezogen auf die Spieldaten
  der letzten erfolgreichen Simulation.
- **Schlüssel** eines Laufs: Hash über Spielplan, Start-ELO, `elo_neutral`,
  Iterationen, Tormodell und Masken. Daraus folgt der Seed. Auch der Hauptlauf
  der fünf Ligen nutzt ihn: Gleicher Spielstand ergibt dieselbe Prognose, und
  ein letzter Punkt wird unverändert zum historischen.
- `/simulate` bekommt dafür ein optionales `seed`. Ohne Feld bleibt alles gleich.
- Ergebnisse liegen im Prozessspeicher. Der Scheduler startet jeden Abend neu,
  der Kaltstart kommt also täglich. Das erneute `source()` im Loop darf den
  Speicher nicht leeren, damit der Tageslauf den Frühlauf weiternutzt.
- Nachgerechnet wird **nach** dem Rendern, von neu nach alt: 20 s je Runde
  (auch in Leerlaufrunden), 300 s im Frühlauf. Fehlende Punkte sind `null`.

## Auslöser der Simulation

Bisher löst nur eine geänderte ID-Menge von FT/AET/PEN aus. Künftig zählen für
alle zehn Ligen ID, Status und Tore der beendeten Spiele, dazu Wertungen
(AWD/WO) mit beiden Toren. Wertungen ohne Tore zählen auch in
`transform_data()` nicht und lösen weiterhin nichts aus.

## Zonen

Quelle ist `liga_ausgaenge()` (überlappungsfrei, Summe 1, mit „Mittelfeld“), in
eigener Einheit `RCode/saisonausgaenge.R`. Gezeigt werden die drei Zonen mit der
höchsten aktuellen Wahrscheinlichkeit, bei Gleichstand in der Reihenfolge von
`league_views()`; unter 0,5 % entfallen sie. Der Verlauf einer Zone reicht immer
bis zum Saisonstart. „Abstieg gesamt“ und „Aufstieg gesamt“ bleiben außen vor.

## Seite

> Darstellung seit 01.01.2027 überholt (eine farbige Grafik je Verein, Großansicht):
> [Entwurf](2027-01-01-chancen-grafik-design.md). Links, Datenblock und Vorsaison gelten weiter.

- `chancen_slug` in `league_views()` für Bundesliga (`bundesliga-chancen`),
  2. Bundesliga, 3. Liga und beide Frauen-Bundesligen (`<slug>-chancen`).
- Link im Prognoseabschnitt der Ligaseite, Rücklink; die Hauptnavigation wächst
  nicht.
- Eine Zeile je Verein in Tabellenreihenfolge; je Zone Name, Sparkline, Wert,
  Veränderung in Prozentpunkten seit dem letzten Stichtag. Übrige Zonen in
  `<details>`.
- Inline-SVG aus R, ohne JavaScript nutzbar. Skala 0–100 %, x-Achse nach Datum,
  Minimum und Maximum als Zahl. Linie `--ink`, Endpunkt `--akzent`, keine Farbe je
  Zone, keine Fläche. Textalternative je SVG.
- Der Lead-Text sagt: Prognose des heutigen Modells zum damaligen Ergebnisstand.
- Vor Saisonbeginn ein Hinweis statt leerer Sparklines.
- Scheitert eine Liga, bleibt ihre letzte Seite stehen (wie #289).

## Eingebettete Daten (Vertrag mit dem Widget)

`<script type="application/json" id="chancen-daten">`, maskiert wie
`#verlauf-daten`, vollständig im HTML:

- `version` (1; inkompatible Änderungen erhöhen sie), `liga`, `saison`, `stand`
- `zonen`: alle Zonen in Anzeigereihenfolge
- `stichtage`: `null` als Startpunkt, dann ISO-Daten
- `teams`: je Verein `id` (TeamID), `kuerzel`, `name`, `top`, `verlauf`
- `verlauf`: alle Zonen; jede Reihe so lang wie `stichtage`; Werte 0–1 mit vier
  Nachkommastellen, fehlende Punkte `null`
- `top` und alle Reihen sind immer Arrays, auch mit einem Element

## Bewusst hingenommen

- Eine Neuterminierung künftiger Spiele ändert die Reihenfolge im Spielplan und
  damit den Schlüssel: Alle Punkte der Liga werden neu gerechnet und können sich
  im Rahmen der Monte-Carlo-Streuung verschieben.
- Eine Wertung erscheint am Tag des ursprünglichen Anstoßes.

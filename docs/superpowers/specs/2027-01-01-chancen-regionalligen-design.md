# Chancen-Verläufe für die Regionalligen

Ergänzt [2026-12-30-chancen-verlauf-design.md](2026-12-30-chancen-verlauf-design.md),
das die Regionalligen als eigenen Schritt zurückgestellt hatte.

## Anlass

Die Chancen-Seiten gab es für fünf Ligen. Die Zonen der Regionalligen hängen an
anderen Ligen, ein Punkt kostet deshalb mehr als eine Simulation. Bedingung für die
Ergänzung: Laufende Spieltage werden nicht spürbar langsamer. Einige Minuten mehr
nachts und nach einem Deploy sind in Ordnung.

## Was ein Punkt braucht

| Staffel | zusätzlich nötig, auf dem Stand desselben Stichtags |
|---|---|
| alle fünf | 3. Liga (Absteiger je Staffel), 2. Bundesliga und deren Relegation gegen die 3. Liga (Sperre der Reserven) |
| Nord | Bayern und die Aufstiegsspiele gegen Bayern, weil Nords Absteigerzahl am eigenen Aufstieg hängt |

Bayern braucht die Aufstiegsspiele nicht: Die Zone „Aufstiegsspiele“ heißt, sie zu
erreichen, nicht, sie zu gewinnen.

## Entscheidungen

- **Derselbe Rechenweg wie der Update-Loop.** `liga_sim_eingaben()` und
  `rl_kopplung()` wurden aus dem Loop herausgezogen und werden von beiden benutzt.
  Der Loop fällt bei Fehlern auf einfachere Zahlen zurück; im Verlauf scheitert
  stattdessen der Punkt, weil eine still vereinfachte Zahl dort stehen bliebe.
- **Stichtage** sind alle Tage mit Ergebnissen in der Staffel oder einer
  gekoppelten Liga, ab dem ersten eigenen Spiel. Zuerst zählten nur die eigenen
  Spieltage; dann endete die Linie vor dem letzten Spiel mit Einfluss, und dessen
  Wirkung stand unter einem zu frühen Datum. Tage ohne eigenes Spiel kosten keine
  Simulation der Staffel, ihr Lauf wird wiederverwendet.
- **Der letzte Punkt ist die Zahl der Ligaseite.** Der Loop hält ihn nach der
  Kopplung fest, auch wenn sich nur die 2. Bundesliga oder die 3. Liga bewegt hat.
  Die Regionalligen rechnen dafür mit festem Seed.
- **Spalte „zuletzt“** (alle Ligen): Veränderung gegenüber dem Stand vor dem
  zuletzt abgeschlossenen Spieltag, nach derselben Definition wie der Rückblick
  (`letzter_fertiger_spieltag()`); am ersten Spieltag gegenüber der Prognose vor
  der Saison. Vorher zählte der vorige Kalendertag mit Ergebnissen, was mitten im
  Spieltag und nach Spielen nur anderer Ligen oft ±0,0 ergab. Der Vergleichstag
  steht als `vergleich` im Datenblock.
- **Schlüssel.** Der Schlüssel eines Punktes umfasst alle beteiligten Stände. Ein
  späteres Ergebnis der 3. Liga lässt frühere Punkte stehen, eine Korrektur an
  einem früheren rechnet sie neu.
- **Zwischenergebnisse** (Prognose, ELO, Relegation) bleiben je Spielstand im
  Speicher. Jeder Stand der 2. und 3. Liga wird so nur einmal für alle fünf
  Staffeln gerechnet; überholte fallen weg.
- **Zeitbudget:** Frühlauf bis zu 3600 statt 300 s, tagsüber weiter 20 s je Runde.
  Gemessen auf dem Server: rund 0,5 s je Punkt, 499 Punkte am 01.01.2027.

## Darstellung

Neue Zone „Aufstiegsspiele“ für Nord und Bayern, hellgrün gestrichelt wie die
Relegation nach oben. Nur die Seiten der Regionalligen erklären, dass die
Abstiegsgefahr auch von den Absteigern der 3. Liga abhängt.

## Verworfen

- **Gekoppelte Ligen auf heutigem Stand einfrieren.** Billiger, aber die Linie
  zeigte dann nicht, was am jeweiligen Tag galt, und jedes Drittligaspiel
  verschöbe die ganze Vergangenheit.
- **Verlauf ohne Kopplung.** Der letzte Punkt widerspräche der Ligaseite.

## Nicht-Ziele

Datenformat `#chancen-daten`, Prognosemodell, Zonendefinition, Speicherung über den
Neustart hinaus, ein Verlauf für die Seite `rl-aufstieg`.

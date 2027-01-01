/* Chancen-Seiten: Hervorheben und Grossansicht. Gezeichnet ist alles schon im
   HTML (render_chancen.R); dieses Skript schaltet nur Klassen und Dialoge. */
(function () {
  "use strict";
  var seite = document.getElementById("chancen");
  if (!seite) return;

  var fest = null;    // in der Legende festgestellte Zone
  var fluechtig = null; // Zone unter dem Zeiger in der Legende
  var listen = [];

  // Hebt `zone` in `bereich` hervor, null hebt nichts hervor.
  function zeige(bereich, zone) {
    bereich.classList.toggle("wahl", zone !== null);
    bereich.querySelectorAll("[data-zone]").forEach(function (el) {
      el.classList.toggle("an", el.dataset.zone === zone);
    });
  }
  function legendenzone() { return fluechtig !== null ? fluechtig : fest; }
  function alleZeigen() {
    listen.forEach(function (b) { zeige(b, legendenzone()); });
  }

  // Zeile oder Linie unter dem Zeiger; daneben gilt wieder `sonst()`.
  function beobachte(bereich, sonst) {
    function von(ereignis) {
      var el = ereignis.target.closest("[data-zone]");
      zeige(bereich, el ? el.dataset.zone : sonst());
    }
    bereich.addEventListener("mouseover", von);
    bereich.addEventListener("focusin", von);
    bereich.addEventListener("mouseleave", function () { zeige(bereich, sonst()); });
    bereich.addEventListener("focusout", function () { zeige(bereich, sonst()); });
  }

  var knoepfe = seite.querySelectorAll(".chancen-legende button");
  knoepfe.forEach(function (knopf) {
    var zone = knopf.dataset.zone;
    knopf.disabled = false;
    knopf.addEventListener("click", function () {
      fest = fest === zone ? null : zone;
      // Sonst bliebe die Zone nach dem Loesen unter dem Zeiger stehen, am
      // Touchscreen bis zum naechsten Antippen anderswo.
      fluechtig = null;
      knoepfe.forEach(function (k) {
        k.setAttribute("aria-pressed", String(k.dataset.zone === fest));
      });
      alleZeigen();
    });
    knopf.addEventListener("mouseenter", function () { fluechtig = zone; alleZeigen(); });
    knopf.addEventListener("mouseleave", function () { fluechtig = null; alleZeigen(); });
  });

  seite.querySelectorAll(".chancen-verein").forEach(function (verein) {
    var werte = verein.querySelector(".chancen-werte");
    var dialog = verein.querySelector("dialog");
    var knopf = verein.querySelector(".cgross");
    listen.push(werte);
    beobachte(werte, legendenzone);
    if (!dialog || !knopf || typeof dialog.showModal !== "function") return;

    beobachte(dialog, function () { return null; });
    dialog.querySelectorAll("li").forEach(function (zeile) { zeile.tabIndex = 0; });

    function oeffnen() { if (!dialog.open) dialog.showModal(); }
    knopf.hidden = false;
    verein.classList.add("klickbar");
    knopf.addEventListener("click", oeffnen);
    verein.querySelector("h3").addEventListener("click", oeffnen);
    werte.querySelector("svg").addEventListener("click", oeffnen);
    verein.querySelector(".czu").addEventListener("click", function () { dialog.close(); });
    // Der Inhalt fuellt den Dialog aus: Ein Klick auf ihn selbst liegt daneben.
    dialog.addEventListener("click", function (e) { if (e.target === dialog) dialog.close(); });
    dialog.addEventListener("close", function () {
      zeige(dialog, null);
      knopf.focus({ preventScroll: true });
    });
  });

  var hinweis = document.getElementById("chancen-hinweis");
  if (hinweis) hinweis.hidden = false;
})();

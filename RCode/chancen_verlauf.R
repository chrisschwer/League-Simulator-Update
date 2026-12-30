# Chancen-Verlauf: reproduzierbare Simulationslaeufe.
#
# Der Schluessel eines Laufs ist ein Hash ueber alles, was seine Prognose
# bestimmt; der Seed folgt daraus. Gleicher Spielstand ergibt damit dieselbe
# Prognose, auch nach einem Neustart des Schedulers.

# Schluessel eines Laufs. `spielplan` kommt aus transform_data(): vier
# Spielspalten, ab Spalte 5 je Team die Start-ELO in Zeile 1.
#
# Staffel-Zuordnung und verfolgte Teams gehoeren NICHT hinein: Sie werten
# dieselben Laeufe nur aus. Alles wird auf einfache Typen gebracht, damit
# integer/double oder tibble/data.frame keinen Unterschied machen.
sim_schluessel <- function(spielplan, n, tormodell = list(), masken = NULL) {
  spielplan_df <- as.data.frame(spielplan)
  teams <- names(spielplan_df)[5:ncol(spielplan_df)]
  neutral <- attr(spielplan, "elo_neutral")
  if (is.null(neutral)) neutral <- rep(FALSE, nrow(spielplan_df))
  zahl <- function(x) if (is.null(x)) NA_real_ else as.numeric(x)

  digest::digest(list(
    heim = as.character(spielplan_df$TeamHeim),
    gast = as.character(spielplan_df$TeamGast),
    tore_heim = as.numeric(spielplan_df$ToreHeim),
    tore_gast = as.numeric(spielplan_df$ToreGast),
    neutral = as.logical(neutral),
    teams = teams,
    elo = as.numeric(unlist(spielplan_df[1, teams], use.names = FALSE)),
    n = as.numeric(n),
    tormodell = c(zahl(tormodell$tore_slope), zahl(tormodell$tore_intercept)),
    masken = lapply(masken, function(m) as.logical(unname(m)))
  ), algo = "sha256")
}

# Seed aus dem Schluessel: 28 Bit, damit er in einen R-Integer passt und in
# JSON als Ganzzahl steht.
sim_seed <- function(schluessel) {
  strtoi(substr(schluessel, 1L, 7L), base = 16L)
}

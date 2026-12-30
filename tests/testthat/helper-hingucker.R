# Attrappen fuer Saisonausgaenge und Hingucker (test-saisonausgaenge.R,
# test-hingucker.R).

# 18 Teams T1..T18, jede Platzwahrscheinlichkeit 1/18.
hg_gleichverteilt <- function(teams = 18L) {
  as.table(matrix(1 / teams, nrow = teams, ncol = teams,
                  dimnames = list(paste0("T", seq_len(teams)),
                                  as.character(seq_len(teams)))))
}

hg_env_bundesliga <- function() {
  env <- new.env()
  env$Ergebnis <- hg_gleichverteilt(18L)
  env
}

hg_views <- function(...) {
  alle <- unclass(source_module("league_views")$league_views())
  alle[c(...)]
}

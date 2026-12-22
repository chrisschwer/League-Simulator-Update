library(testthat)
source("../../RCode/transform_data.R")

# Datenpruefung der gepflegten TeamList (wie test-staffel_zuordnung.R): Die
# Spalte Aufstiegsverzicht (#320) wird von Hand gepflegt, ein Tippfehler darf
# nicht erst im Betrieb auffallen -- dort bricht die Simulation der Liga ab.

verzicht_teamlist <- function() {
  pfad <- aktuelle_teamlist_pfad()
  list(
    pfad = pfad,
    teams = utils::read.csv(pfad, sep = ";", stringsAsFactors = FALSE)
  )
}

test_that("die Spalte Aufstiegsverzicht ist, wo vorhanden, durchgehend lesbar", {
  tl <- verzicht_teamlist()$teams
  skip_if(is.null(tl$Aufstiegsverzicht), "Die Saison fuehrt die optionale Spalte nicht.")

  expect_no_error(.als_wahrheitswert(tl$Aufstiegsverzicht))
})

test_that("2026/27: Buchbach verzichtet auf den Aufstieg, sonst niemand", {
  quelle <- verzicht_teamlist()
  skip_if_not(grepl("TeamList_2026\\.csv$", quelle$pfad),
              "Die Eintragung gilt nur fuer die Saison 2026/27.")
  tl <- quelle$teams

  expect_false(is.null(tl$Aufstiegsverzicht))
  verzichtet <- tl[.als_wahrheitswert(tl$Aufstiegsverzicht), c("TeamID", "ShortText", "League")]
  expect_equal(verzichtet$TeamID, 9326L)
  expect_equal(verzichtet$ShortText, "BUC")
  expect_equal(verzichtet$League, 83L)
})

test_that("2026/27: Buchbach ist in der Berechtigungsmaske der Regionalliga Bayern ausgeblendet", {
  quelle <- verzicht_teamlist()
  skip_if_not(grepl("TeamList_2026\\.csv$", quelle$pfad),
              "Die Eintragung gilt nur fuer die Saison 2026/27.")
  tl <- quelle$teams

  kurznamen <- tl$ShortText[tl$League == 83L]
  spielplan <- data.frame(TeamHeim = kurznamen[1], TeamGast = kurznamen[2],
                          ToreHeim = 1L, ToreGast = 0L)
  for (k in kurznamen) spielplan[[k]] <- 1500

  maske <- berechtigung_aus_teamlist(spielplan, tl, 83, mit_sperre = FALSE)
  expect_identical(kurznamen[!maske], "BUC")
})

# scripts/chancen_fixture.R: synthetische Daten fuer die Sichtpruefung der
# Chancen-Seiten. Braucht den Rust-Server; ohne ihn skippt der Test.

test_that("chancen_fixture.R schreibt vier Staende: vollstaendig, mit Luecken, vor der Saison, Regionalliga", {
  skip_if_no_rust(source_module("rust_integration"))
  rscript <- Sys.which("Rscript")
  skip_if(!nzchar(rscript), "Rscript nicht im PATH")
  skript <- normalizePath(test_path("..", "..", "scripts", "chancen_fixture.R"), mustWork = TRUE)
  ziel <- withr::local_tempfile(fileext = ".rds")
  ausgabe <- suppressWarnings(system2(rscript, c(shQuote(skript), shQuote(ziel)), stdout = TRUE, stderr = TRUE))
  status <- attr(ausgabe, "status")
  expect_true(is.null(status) || status == 0L, info = paste(ausgabe, collapse = "\n"))

  chancen <- readRDS(ziel)
  expect_setequal(names(chancen), c("bundesliga", "zweite_bundesliga", "dritte_liga", "rl_nord"))
  luecken <- lapply(chancen, function(d) is.na(d$teams[[1]]$verlauf[[1]]))
  expect_gt(length(luecken$bundesliga), 30L)
  expect_false(any(luecken$bundesliga))
  expect_true(any(luecken$zweite_bundesliga) && !all(luecken$zweite_bundesliga))
  expect_identical(chancen$dritte_liga$stichtage, NA_character_)
  expect_identical(chancen$rl_nord$zonen, c("Aufstiegsspiele", "Mittelfeld", "Abstieg"))
  expect_false(any(luecken$rl_nord))
})

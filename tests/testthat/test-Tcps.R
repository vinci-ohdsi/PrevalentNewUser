# ---- helpers ----------------------------------------------------------------

# Compute AUC (Mann-Whitney C-statistic)
computeAuc <- function(treatment, propensityScore) {
  ps1 <- propensityScore[treatment == 1L & !is.na(propensityScore)]
  ps0 <- propensityScore[treatment == 0L & !is.na(propensityScore)]
  if (length(ps1) == 0L || length(ps0) == 0L) {
    return(NA_real_)
  }
  u <- sum(outer(ps1, ps0, ">")) + 0.5 * sum(outer(ps1, ps0, "=="))
  u / (length(ps1) * length(ps0))
}

# Build a minimal test dataset: population data frame + exposureSets tibble +
# a CohortMethodData-compatible Andromeda object.
#
# - population has the columns CohortMethod::createStudyPopulation() produces
# - exposureSets assigns each person to an exposure set (subjectId %% nSets + 1)
# - CohortMethodData has binary covariates with known prevalence difference
makeTestData <- function(nSwitchers = 300L,
                         nComparators = 300L,
                         nSets = 2L,
                         nCovariates = 5L,
                         prevalenceDiff = 0.3,
                         seed = 1L) {
  set.seed(seed)
  nTotal <- nSwitchers + nComparators
  baseDate <- as.Date("2020-01-01")

  population <- data.frame(
    rowId = seq_len(nTotal),
    subjectId = seq_len(nTotal),
    cohortStartDate = baseDate + sample(0:365, nTotal, replace = TRUE),
    treatment = c(rep(1L, nSwitchers), rep(0L, nComparators)),
    stringsAsFactors = FALSE
  )

  exposureSets <- data.frame(
    person_id = as.character(population$subjectId),
    exposure_set = as.integer((population$subjectId %% nSets) + 1L),
    index_date = population$cohortStartDate,
    is_switcher = population$treatment == 1L,
    stringsAsFactors = FALSE
  )

  covRows <- list()
  for (i in seq_len(nCovariates)) {
    prob <- ifelse(population$treatment == 1L,
      0.3 + prevalenceDiff / 2,
      0.3 - prevalenceDiff / 2
    )
    hasCovar <- runif(nTotal) < prob
    rows <- data.frame(
      rowId          = population$rowId[hasCovar],
      covariateId    = as.numeric(i * 1000L + 1L),
      covariateValue = 1.0
    )
    if (nrow(rows) > 0L) covRows[[i]] <- rows
  }
  covariates <- if (length(covRows) > 0L) {
    do.call(rbind, covRows)
  } else {
    data.frame(rowId = integer(0), covariateId = numeric(0), covariateValue = numeric(0))
  }

  covariateRef <- if (nCovariates == 0L) {
    data.frame(
      covariateId   = numeric(0),
      covariateName = character(0),
      analysisId    = integer(0),
      conceptId     = numeric(0)
    )
  } else {
    data.frame(
      covariateId   = as.numeric(seq_len(nCovariates) * 1000L + 1L),
      covariateName = paste0("covariate_", seq_len(nCovariates)),
      analysisId    = 1L,
      conceptId     = as.numeric(seq_len(nCovariates))
    )
  }

  if (!requireNamespace("CohortMethod", quietly = TRUE)) {
    testthat::skip("CohortMethod not installed")
  }
  cmd <- Andromeda::andromeda(covariates = covariates, covariateRef = covariateRef)
  cmd <- methods::as(cmd, "CohortMethodData")

  list(population = population, exposureSets = exposureSets, cohortMethodData = cmd)
}

fastTcpsArgs <- function() {
  createTcpsArgs(
    prior   = Cyclops::createPrior("normal", variance = 0.1),
    control = Cyclops::createControl(noiseLevel = "silent")
  )
}

# ---- createTcpsArgs ---------------------------------------------------------

test_that("createTcpsArgs validates excludedCovariateConceptIds", {
  expect_error(createTcpsArgs(excludedCovariateConceptIds = c(-1L)))
})

test_that("createTcpsArgs validates maxCohortSizeForFitting >= 0", {
  expect_error(createTcpsArgs(maxCohortSizeForFitting = -1L))
})

test_that("createTcpsArgs returns a TcpsArgs object with correct defaults", {
  args <- createTcpsArgs()
  expect_s3_class(args, "TcpsArgs")
  expect_null(args$prior)
  expect_null(args$control)
  expect_equal(args$maxCohortSizeForFitting, 250000L)
  expect_equal(args$seed, 1L)
  expect_length(args$excludedCovariateConceptIds, 0L)
})

test_that("createTcpsArgs stores supplied Cyclops prior and control", {
  skip_if_not_installed("Cyclops")
  pr <- Cyclops::createPrior("normal", variance = 0.5)
  ctl <- Cyclops::createControl(noiseLevel = "silent")
  args <- createTcpsArgs(prior = pr, control = ctl)
  expect_true(inherits(args$prior, "cyclopsPrior"))
  expect_true(inherits(args$control, "cyclopsControl"))
})

test_that("TcpsArgs toJson omits cyclopsPrior/cyclopsControl fields", {
  skip_if_not_installed("Cyclops")
  args <- createTcpsArgs(
    prior = Cyclops::createPrior("normal", variance = 0.1),
    excludedCovariateConceptIds = c(1L, 2L)
  )
  json <- args$toJson()
  parsed <- jsonlite::fromJSON(json)
  expect_false("prior" %in% names(parsed))
  expect_true("excludedCovariateConceptIds" %in% names(parsed))
  expect_equal(parsed$maxCohortSizeForFitting, 250000L)
})

# ---- fitTcps: input validation ----------------------------------------------

test_that("fitTcps errors on non-data-frame population", {
  skip_if_not_installed("Cyclops")
  d <- makeTestData()
  on.exit(Andromeda::close(d$cohortMethodData), add = TRUE)
  expect_error(fitTcps(list(), d$cohortMethodData, d$exposureSets, fastTcpsArgs()))
})

test_that("fitTcps errors on population missing required columns", {
  skip_if_not_installed("Cyclops")
  d <- makeTestData()
  on.exit(Andromeda::close(d$cohortMethodData), add = TRUE)
  bad_pop <- data.frame(x = 1:5)
  expect_error(fitTcps(bad_pop, d$cohortMethodData, d$exposureSets, fastTcpsArgs()))
})

test_that("fitTcps errors when cohortMethodData is not CohortMethodData", {
  skip_if_not_installed("Cyclops")
  d <- makeTestData()
  on.exit(Andromeda::close(d$cohortMethodData), add = TRUE)
  expect_error(fitTcps(d$population, list(), d$exposureSets, fastTcpsArgs()))
})

test_that("fitTcps errors on exposureSets missing required columns", {
  skip_if_not_installed("Cyclops")
  d <- makeTestData()
  on.exit(Andromeda::close(d$cohortMethodData), add = TRUE)
  bad_es <- data.frame(x = 1:5)
  expect_error(fitTcps(d$population, d$cohortMethodData, bad_es, fastTcpsArgs()))
})

# ---- fitTcps: structure -----------------------------------------------------

test_that("fitTcps returns data frame with propensityScore and exposureSet columns", {
  skip_if_not_installed("Cyclops")
  d <- makeTestData()
  on.exit(Andromeda::close(d$cohortMethodData), add = TRUE)
  result <- fitTcps(d$population, d$cohortMethodData, d$exposureSets, fastTcpsArgs())
  expect_true(is.data.frame(result))
  expect_true("propensityScore" %in% names(result))
  expect_true("exposureSet" %in% names(result))
  expect_equal(nrow(result), nrow(d$population))
})

test_that("fitTcps propensityScore is in [0, 1]", {
  skip_if_not_installed("Cyclops")
  d <- makeTestData()
  on.exit(Andromeda::close(d$cohortMethodData), add = TRUE)
  result <- fitTcps(d$population, d$cohortMethodData, d$exposureSets, fastTcpsArgs())
  ps <- result$propensityScore[!is.na(result$propensityScore)]
  expect_true(all(ps >= 0.0 & ps <= 1.0))
})

test_that("fitTcps sets propensityScore = 0.5 when no covariates", {
  skip_if_not_installed("Cyclops")
  d <- makeTestData(nCovariates = 0L)
  on.exit(Andromeda::close(d$cohortMethodData), add = TRUE)
  result <- suppressMessages(
    fitTcps(d$population, d$cohortMethodData, d$exposureSets, fastTcpsArgs())
  )
  expect_true(all(result$propensityScore == 0.5))
})

test_that("fitTcps removes unmatched population rows from result", {
  skip_if_not_installed("Cyclops")
  d <- makeTestData()
  on.exit(Andromeda::close(d$cohortMethodData), add = TRUE)
  # Add a row to population with a date not in exposureSets
  extra_row <- d$population[1L, ]
  extra_row$rowId <- max(d$population$rowId) + 1L
  extra_row$subjectId <- max(d$population$subjectId) + 1L
  extra_row$cohortStartDate <- as.Date("1900-01-01")
  pop_extended <- rbind(d$population, extra_row)
  result <- suppressMessages(
    fitTcps(pop_extended, d$cohortMethodData, d$exposureSets, fastTcpsArgs())
  )
  # Unmatched row must be absent; matched rows must all be present
  expect_equal(nrow(result), nrow(d$population))
  expect_false(extra_row$subjectId %in% result$subjectId)
})

test_that("fitTcps returns no NA propensityScore in result", {
  skip_if_not_installed("Cyclops")
  d <- makeTestData()
  on.exit(Andromeda::close(d$cohortMethodData), add = TRUE)
  result <- fitTcps(d$population, d$cohortMethodData, d$exposureSets, fastTcpsArgs())
  expect_false(any(is.na(result$propensityScore)))
})

test_that("fitTcps exposureSet column matches exposure_set from input", {
  skip_if_not_installed("Cyclops")
  d <- makeTestData(nSets = 2L)
  on.exit(Andromeda::close(d$cohortMethodData), add = TRUE)
  result <- fitTcps(d$population, d$cohortMethodData, d$exposureSets, fastTcpsArgs())
  # makeTestData assigns exposure_set = (subjectId %% nSets) + 1; verify round-trip
  expected <- as.integer((result$subjectId %% 2L) + 1L)
  expect_equal(result$exposureSet, expected)
})

test_that("fitTcps scores all rows when cohort is downsampled for fitting", {
  skip_if_not_installed("Cyclops")
  d <- makeTestData(nSwitchers = 50L, nComparators = 50L)
  on.exit(Andromeda::close(d$cohortMethodData), add = TRUE)
  args <- createTcpsArgs(
    prior = Cyclops::createPrior("normal", variance = 0.1),
    control = Cyclops::createControl(noiseLevel = "silent"),
    maxCohortSizeForFitting = 2L
  )
  result <- fitTcps(d$population, d$cohortMethodData, d$exposureSets, args)
  expect_false(any(is.na(result$propensityScore)))
  expect_equal(nrow(result), nrow(d$population))
})

# ---- fitTcps: exclusion filtering -------------------------------------------

test_that("fitTcps respects excludedCovariateConceptIds (all excluded → PS = 0.5)", {
  skip_if_not_installed("Cyclops")
  d <- makeTestData(nCovariates = 3L)
  on.exit(Andromeda::close(d$cohortMethodData), add = TRUE)
  args <- createTcpsArgs(
    prior = Cyclops::createPrior("normal", variance = 0.1),
    control = Cyclops::createControl(noiseLevel = "silent"),
    excludedCovariateConceptIds = c(1L, 2L, 3L)
  )
  result <- suppressMessages(fitTcps(d$population, d$cohortMethodData, d$exposureSets, args))
  expect_true(all(result$propensityScore == 0.5))
})

# ---- fitTcps: statistical property ------------------------------------------

test_that("fitTcps AUC > 0.6 with known covariate separation", {
  skip_if_not_installed("Cyclops")
  d <- makeTestData(
    nSwitchers     = 400L,
    nComparators   = 400L,
    nSets          = 2L,
    nCovariates    = 5L,
    prevalenceDiff = 0.4,
    seed           = 10L
  )
  on.exit(Andromeda::close(d$cohortMethodData), add = TRUE)
  # Use variance = 1.0 so the prior does not over-shrink log(OR) ≈ 2.2 coefficients
  args <- createTcpsArgs(
    prior   = Cyclops::createPrior("normal", variance = 1.0),
    control = Cyclops::createControl(noiseLevel = "silent")
  )
  result <- fitTcps(d$population, d$cohortMethodData, d$exposureSets, args)
  auc <- computeAuc(result$treatment, result$propensityScore)
  expect_gt(auc, 0.6)
})

# Copyright 2026 Observational Health Data Sciences and Informatics
#
# This file is part of PrevalentNewUser
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

# ---- TcpsArgs ---------------------------------------------------------------

#' Settings for TCPS fitting
#'
#' @description
#' Holds parameters controlling [fitTcps()]. Create with [createTcpsArgs()].
#'
#' The `prior` and `control` fields are Cyclops objects and cannot be
#' round-tripped through JSON. If `toJson()` is called on a `TcpsArgs` object,
#' those fields are omitted and must be re-supplied when recreating the object.
#'
#' @keywords internal
TcpsArgs <- R6::R6Class(
  classname = "TcpsArgs",
  inherit = AbstractSerializableSettings,
  cloneable = FALSE,
  public = list(
    #' @field prior Cyclops prior specification (`cyclopsPrior`), or `NULL` for default.
    prior = NULL,
    #' @field control Cyclops control specification (`cyclopsControl`), or `NULL` for default.
    control = NULL,
    #' @field excludedCovariateConceptIds Concept IDs to exclude from covariate construction.
    excludedCovariateConceptIds = NULL,
    #' @field includedCovariateConceptIds Concept IDs to include (empty = all).
    includedCovariateConceptIds = NULL,
    #' @field maxCohortSizeForFitting Maximum persons per arm for fitting; 0 = no limit.
    maxCohortSizeForFitting = NULL,
    #' @field seed RNG seed for downsampling reproducibility.
    seed = NULL,

    #' @description Construct from named arguments or a JSON string.
    #' @param prior,control,excludedCovariateConceptIds,includedCovariateConceptIds See factory.
    #' @param maxCohortSizeForFitting,seed See factory.
    #' @param json JSON string from `toJson()`. `prior` and `control` are not
    #'   restored from JSON; supply them again via [createTcpsArgs()].
    initialize = function(prior = NULL,
                          control = NULL,
                          excludedCovariateConceptIds = integer(0),
                          includedCovariateConceptIds = integer(0),
                          maxCohortSizeForFitting = 250000L,
                          seed = 1L,
                          json = NULL) {
      self$prior <- prior
      self$control <- control
      self$excludedCovariateConceptIds <- as.integer(excludedCovariateConceptIds)
      self$includedCovariateConceptIds <- as.integer(includedCovariateConceptIds)
      self$maxCohortSizeForFitting <- as.integer(maxCohortSizeForFitting)
      self$seed <- as.integer(seed)
      if (!is.null(json)) {
        super$initialize(json = json)
        self$excludedCovariateConceptIds <- as.integer(unlist(self$excludedCovariateConceptIds))
        self$includedCovariateConceptIds <- as.integer(unlist(self$includedCovariateConceptIds))
      }
      self$validate()
    },

    #' @description Serialise to JSON (prior and control fields are omitted).
    toJson = function() {
      env <- self$.__enclos_env__$self
      nms <- setdiff(ls(env, sorted = TRUE), ".__enclos_env__")
      flds <- Filter(function(nm) {
        v <- env[[nm]]
        !is.function(v) && !inherits(v, c("cyclopsPrior", "cyclopsControl"))
      }, nms)
      result <- stats::setNames(lapply(flds, function(nm) env[[nm]]), flds)
      jsonlite::toJSON(result, pretty = TRUE, auto_unbox = TRUE, null = "null", digits = 15)
    },

    #' @description Validate all fields using checkmate.
    validate = function() {
      errorMessages <- checkmate::makeAssertCollection()
      checkmate::assertIntegerish(
        self$excludedCovariateConceptIds,
        lower = 0L, null.ok = FALSE, add = errorMessages
      )
      checkmate::assertIntegerish(
        self$includedCovariateConceptIds,
        lower = 0L, null.ok = FALSE, add = errorMessages
      )
      checkmate::assertInt(self$maxCohortSizeForFitting, lower = 0L, add = errorMessages)
      checkmate::assertInt(self$seed, add = errorMessages)
      checkmate::reportAssertions(collection = errorMessages)
      invisible(self)
    }
  )
)

# ---- Factory ----------------------------------------------------------------

#' Create TCPS fitting arguments
#'
#' @description
#' Specifies all parameters for [fitTcps()], which fits a conditional logistic
#' regression (CLR) stratified by exposure set.
#'
#' @param prior (`cyclopsPrior`) A Cyclops prior object created with
#'   `Cyclops::createPrior()`. Defaults to a Laplace (LASSO) prior with
#'   cross-validation:
#'   `Cyclops::createPrior("laplace", variance = 0.01, useCrossValidation = TRUE)`.
#' @param control (`cyclopsControl`) A Cyclops control object created with
#'   `Cyclops::createControl()`. Defaults to
#'   `Cyclops::createControl(noiseLevel = "silent", cvType = "auto", fold = 10,
#'   startingVariance = 0.01, seed = 1L)`.
#' @param excludedCovariateConceptIds (`integer`) Concept IDs to exclude from
#'   the CLR (e.g. drugs on the causal pathway). Default: `integer(0)`.
#' @param includedCovariateConceptIds (`integer`) Concept IDs to include.
#'   Empty means all. Default: `integer(0)`.
#' @param maxCohortSizeForFitting (`integer(1)`) Maximum number of persons per
#'   treatment arm used for fitting. Persons beyond this limit are randomly
#'   sampled out. `0` means no limit. Default: `250000`.
#' @param seed (`integer(1)`) RNG seed used when downsampling the cohort.
#'   Default: `1`.
#'
#' @return A `TcpsArgs` R6 object.
#'
#' @references
#' Suissa S, Moodie EE, Dell'Aniello S. Prevalent new-user cohort designs for
#' comparative drug effect studies by time-conditional propensity scores.
#' *Pharmacoepidemiol Drug Saf* 2017;26(4):459-468. \doi{10.1002/pds.4117}
#'
#' @examples
#' \donttest{
#' # Default settings (Laplace prior with cross-validation)
#' tcpsArgs <- createTcpsArgs()
#'
#' # Fast fitting for testing (fixed variance, no cross-validation)
#' tcpsArgs <- createTcpsArgs(
#'   prior   = Cyclops::createPrior("normal", variance = 0.1),
#'   control = Cyclops::createControl(noiseLevel = "silent")
#' )
#' }
#'
#' @export
createTcpsArgs <- function(prior = NULL,
                           control = NULL,
                           excludedCovariateConceptIds = integer(0),
                           includedCovariateConceptIds = integer(0),
                           maxCohortSizeForFitting = 250000L,
                           seed = 1L) {
  TcpsArgs$new(
    prior = prior,
    control = control,
    excludedCovariateConceptIds = as.integer(excludedCovariateConceptIds),
    includedCovariateConceptIds = as.integer(includedCovariateConceptIds),
    maxCohortSizeForFitting = as.integer(maxCohortSizeForFitting),
    seed = as.integer(seed)
  )
}

# ---- fitTcps ----------------------------------------------------------------

#' Fit a time-conditional propensity score model
#'
#' @description
#' Fits a conditional logistic regression (CLR) stratified by exposure set
#' using Cyclops. The exposure-set membership for each row is derived by
#' joining `population` with `exposureSets` on
#' (`subjectId`, `cohortStartDate`).
#'
#' The returned data frame is identical to `population` with an added
#' `propensityScore` column (P(treatment = 1 | covariates) in \[0, 1\]).
#' It can be passed directly to `CohortMethod::matchOnPs()` with
#' `stratificationColumns = "exposureSet"` to enforce within-set matching.
#'
#' Rows that cannot be assigned a propensity score (no matching entry in
#' `exposureSets`, exposure set 0, or a degenerate CLR stratum) are removed
#' from the returned data frame; a message reports how many were dropped and
#' why.
#'
#' @details
#' **No covariates** When the covariate table (after filtering) is empty, no
#' model is fit; all persons receive `propensityScore = 0.5`.
#'
#' **Default prior** A Laplace (LASSO) prior with 10-fold cross-validation is
#' used when `tcpsArgs$prior` is `NULL`.
#'
#' @param population Data frame from `CohortMethod::createStudyPopulation()`.
#'   Must contain columns `rowId`, `subjectId`, `cohortStartDate`, `treatment`.
#' @param cohortMethodData A `CohortMethodData` object from
#'   `CohortMethod::getDbCohortMethodData()`, providing covariates for the CLR.
#' @param exposureSets Tibble from [getDbExposureSets()] with columns
#'   `person_id`, `exposure_set`, `index_date`, `is_switcher`.
#' @param tcpsArgs A `TcpsArgs` object from [createTcpsArgs()].
#'
#' @return The input `population` with two columns added: `propensityScore`
#'   (numeric, in \[0, 1\]) and `exposureSet` (integer exposure-set identifier
#'   matching the `exposure_set` values in `exposureSets`). Rows for which a
#'   propensity score cannot be computed are removed before returning; a message
#'   reports how many rows were dropped and why.
#'
#' @seealso [createTcpsArgs()], [getDbExposureSets()],
#'   `CohortMethod::matchOnPs()`
#'
#' @references
#' Suissa S, Moodie EE, Dell'Aniello S. Prevalent new-user cohort designs for
#' comparative drug effect studies by time-conditional propensity scores.
#' *Pharmacoepidemiol Drug Saf* 2017;26(4):459-468. \doi{10.1002/pds.4117}
#'
#' @examples
#' \dontrun{
#' exposureSets <- getDbExposureSets(...)
#' writeComparatorCohort(...)
#' cmData <- CohortMethod::getDbCohortMethodData(...)
#' population <- CohortMethod::createStudyPopulation(cmData, ...)
#' population <- fitTcps(population, cmData, exposureSets, createTcpsArgs())
#' population <- CohortMethod::matchOnPs(population, ...)
#' }
#'
#' @export
fitTcps <- function(population, cohortMethodData, exposureSets, tcpsArgs) {
  errorMessages <- checkmate::makeAssertCollection()
  checkmate::assertDataFrame(population, add = errorMessages)
  checkmate::assertNames(
    names(population),
    must.include = c("rowId", "subjectId", "cohortStartDate", "treatment"),
    add = errorMessages
  )
  checkmate::assertClass(cohortMethodData, "CohortMethodData", add = errorMessages)
  checkmate::assertDataFrame(exposureSets, add = errorMessages)
  checkmate::assertNames(
    names(exposureSets),
    must.include = c("person_id", "exposure_set", "index_date", "is_switcher"),
    add = errorMessages
  )
  checkmate::assertClass(tcpsArgs, "TcpsArgs", add = errorMessages)
  checkmate::reportAssertions(collection = errorMessages)

  # Join population with exposureSets on (subjectId, cohortStartDate) to
  # assign exposure_set to each row
  esLookup <- dplyr::select(exposureSets, "person_id", "exposure_set", "index_date") |>
    dplyr::mutate(person_id = as.numeric(.data$person_id))

  pop <- dplyr::left_join(
    population,
    esLookup,
    by = c("subjectId" = "person_id", "cohortStartDate" = "index_date")
  )

  # Collect covariates from CohortMethodData for this population
  rowIds <- pop$rowId
  covariates <- dplyr::collect(
    dplyr::filter(cohortMethodData$covariates, .data$rowId %in% rowIds)
  )

  # Apply concept-ID inclusion/exclusion via covariateRef
  excl <- tcpsArgs$excludedCovariateConceptIds
  incl <- tcpsArgs$includedCovariateConceptIds
  if (length(excl) > 0L || length(incl) > 0L) {
    covRef <- dplyr::collect(
      dplyr::select(cohortMethodData$covariateRef, "covariateId", "conceptId")
    )
    covariates <- dplyr::left_join(covariates, covRef, by = "covariateId")
    if (length(excl) > 0L) {
      covariates <- dplyr::filter(covariates, !(.data$conceptId %in% excl))
    }
    if (length(incl) > 0L) {
      covariates <- dplyr::filter(covariates, .data$conceptId %in% incl)
    }
    covariates <- dplyr::select(covariates, "rowId", "covariateId", "covariateValue")
  }

  if (nrow(covariates) == 0L) {
    message("No covariates found; propensityScore set to 0.5 for all persons.")
    population$propensityScore <- 0.5
    stopifnot(nrow(pop) == nrow(population))
    population$exposureSet <- pop$exposure_set
    return(population)
  }

  # Optional downsampling within each arm
  fitPop <- pop
  maxN <- tcpsArgs$maxCohortSizeForFitting
  if (!is.na(maxN) && maxN > 0L) {
    swIdx <- which(fitPop$treatment == 1L)
    coIdx <- which(fitPop$treatment == 0L)
    if (length(swIdx) > maxN || length(coIdx) > maxN) {
      withr::with_seed(tcpsArgs$seed, {
        if (length(swIdx) > maxN) swIdx <- sample(swIdx, maxN)
        if (length(coIdx) > maxN) coIdx <- sample(coIdx, maxN)
      })
      fitPop <- fitPop[c(swIdx, coIdx), ]
    }
  }

  # Defaults for prior and control
  prior <- if (is.null(tcpsArgs$prior)) {
    Cyclops::createPrior("laplace", variance = 0.01, useCrossValidation = TRUE)
  } else {
    tcpsArgs$prior
  }
  control <- if (is.null(tcpsArgs$control)) {
    Cyclops::createControl(
      noiseLevel = "silent", cvType = "auto", fold = 10L,
      startingVariance = 0.01, seed = 1L
    )
  } else {
    tcpsArgs$control
  }

  # Exclude rows with no exposure set from CLR fitting
  fitPop <- fitPop[!is.na(fitPop$exposure_set), ]

  # Build Cyclops CLR inputs: stratumId must appear in both outcomes and
  # covariates data frames, both sorted by stratumId
  outDf <- data.frame(
    stratumId = as.integer(fitPop$exposure_set),
    rowId     = as.integer(fitPop$rowId),
    y         = as.integer(fitPop$treatment)
  )
  outDf <- outDf[order(outDf$stratumId), ]

  stratumMap <- data.frame(
    rowId     = as.integer(fitPop$rowId),
    stratumId = as.integer(fitPop$exposure_set)
  )
  covDf <- data.frame(
    rowId          = as.integer(covariates$rowId),
    covariateId    = as.numeric(covariates$covariateId),
    covariateValue = as.numeric(covariates$covariateValue)
  ) |>
    merge(stratumMap, by = "rowId") |>
    (\(d) d[order(d$stratumId), c("stratumId", "rowId", "covariateId", "covariateValue")])()

  cyclopsData <- Cyclops::convertToCyclopsData(
    outcomes     = outDf,
    covariates   = covDf,
    modelType    = "clr",
    addIntercept = FALSE,
    checkRowIds  = FALSE
  )

  fit <- Cyclops::fitCyclopsModel(cyclopsData, prior = prior, control = control)

  # Use coef(fit) to score every eligible row, not just the downsampled sample,
  # so that maxCohortSizeForFitting does not produce NA propensity scores.
  betaVec <- stats::coef(fit)
  betaDf <- data.frame(
    covariateId = as.numeric(names(betaVec)),
    beta = as.numeric(betaVec),
    stringsAsFactors = FALSE
  )
  betaDf <- betaDf[!is.na(betaDf$beta), , drop = FALSE]

  # Only score rows with a valid, non-zero exposure set; others remain NA.
  eligibleRowIds <- as.integer(pop$rowId[!is.na(pop$exposure_set) & pop$exposure_set > 0L])

  lpDf <- dplyr::inner_join(
    covariates[covariates$rowId %in% eligibleRowIds, , drop = FALSE],
    betaDf,
    by = "covariateId"
  ) |>
    dplyr::mutate(contribution = .data$covariateValue * .data$beta) |>
    dplyr::group_by(.data$rowId) |>
    dplyr::summarise(lp = sum(.data$contribution), .groups = "drop")

  # Rows with no non-zero-coefficient covariates get lp = 0 (ps = 0.5)
  lpAll <- dplyr::left_join(
    data.frame(rowId = eligibleRowIds),
    lpDf,
    by = "rowId"
  )
  lpAll$lp[is.na(lpAll$lp)] <- 0.0

  # Map scores back to original population (NA for ineligible/unmatched persons)
  ps <- rep(NA_real_, nrow(population))
  matchIdx <- match(lpAll$rowId, population$rowId)
  valid <- !is.na(matchIdx)
  ps[matchIdx[valid]] <- 1.0 / (1.0 + exp(-lpAll$lp[valid]))

  population$propensityScore <- ps
  stopifnot(nrow(pop) == nrow(population))
  population$exposureSet <- pop$exposure_set

  # Drop rows with no propensity score and report the breakdown
  naIdx <- is.na(population$propensityScore)
  if (any(naIdx)) {
    nSet0 <- sum(!is.na(pop$exposure_set) & pop$exposure_set == 0L & naIdx)
    nJoinMiss <- sum(is.na(pop$exposure_set))
    nOther <- sum(naIdx) - nSet0 - nJoinMiss
    parts <- character(0)
    if (nSet0 > 0L) {
      parts <- c(parts, sprintf(
        "%d in exposure set 0 (no prior A; excluded from TCPS matching)", nSet0
      ))
    }
    if (nJoinMiss > 0L) {
      parts <- c(parts, sprintf(
        "%d not matched to any exposure set", nJoinMiss
      ))
    }
    if (nOther > 0L) {
      parts <- c(parts, sprintf(
        "%d could not be scored by the model (degenerate stratum or downsampling)", nOther
      ))
    }
    message(sprintf(
      "Removing %d row(s) with NA propensityScore: %s.",
      sum(naIdx), paste(parts, collapse = "; ")
    ))
    population <- population[!naIdx, , drop = FALSE]
  }

  population
}

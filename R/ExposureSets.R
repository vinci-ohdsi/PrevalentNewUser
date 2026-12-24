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

# ---- Internal helpers ----------------------------------------------------

# Total days a person spent on treatment A strictly before `beforeDate`.
# A eras that start on or after `beforeDate` are ignored; eras that extend
# past `beforeDate` are truncated.
.daysOnABeforeDate <- function(aEras, beforeDate) {
  if (nrow(aEras) == 0L) {
    return(0L)
  }
  aEras <- aEras[aEras$cohort_start_date < beforeDate, , drop = FALSE]
  if (nrow(aEras) == 0L) {
    return(0L)
  }
  effectiveEnd <- pmin(aEras$cohort_end_date, beforeDate - 1L)
  as.integer(sum(as.integer(effectiveEnd - aEras$cohort_start_date + 1L)))
}

# Number of treatment-A eras that started strictly before `beforeDate`.
.fillsOnABeforeDate <- function(aEras, beforeDate) {
  as.integer(sum(aEras$cohort_start_date < beforeDate))
}

# Date on which cumulative days on A first equals `targetDays`.
# Returns NA if the person's A history is too short.
.findDateForDaysOnA <- function(aEras, targetDays) {
  if (targetDays == 0L) {
    return(as.Date(NA))
  }
  aEras <- aEras[order(aEras$cohort_start_date), , drop = FALSE]
  cumDays <- 0L
  for (i in seq_len(nrow(aEras))) {
    eraLen <- as.integer(aEras$cohort_end_date[i] - aEras$cohort_start_date[i] + 1L)
    if (cumDays + eraLen >= targetDays) {
      return(aEras$cohort_start_date[i] + (targetDays - cumDays))
    }
    cumDays <- cumDays + eraLen
  }
  as.Date(NA)
}

# Date on which the `targetFills`-th treatment-A era begins.
# Returns NA if the person has fewer than `targetFills` eras.
.findDateForFillCount <- function(aEras, targetFills) {
  if (targetFills == 0L) {
    return(as.Date(NA))
  }
  aEras <- aEras[order(aEras$cohort_start_date), , drop = FALSE]
  if (nrow(aEras) < targetFills) {
    return(as.Date(NA))
  }
  aEras$cohort_start_date[targetFills]
}

# ---- Reference implementation --------------------------------------------

#' Compute exposure sets in pure R (reference implementation)
#'
#' @description
#' Assigns every switcher and every eligible comparator to one or more
#' exposure sets, returning a single data frame that [getDbExposureSets()]
#' must reproduce exactly on the same input.
#'
#' **Switchers** are all persons present in `treatmentB`. Their exposure set
#' is determined by their history of treatment A on the day they started B.
#'
#' **Comparators** are persons present in `treatmentA` who are *not* switchers.
#' For each exposure set E that exists among the switchers, a comparator is
#' eligible if and only if:
#' 1. They reached exposure-set E in their own A history (i.e. a candidate
#'    index date exists), AND
#' 2. They were still on treatment A on that candidate index date, AND
#' 3. They were within their observation period on that date.
#'
#' A comparator can appear in multiple rows (one per exposure set they are
#' eligible for). Exposure set 0 (no prior A) is supported for **switchers**
#' only; comparator identification for set 0 requires calendar-date matching
#' that is handled in the study-population step.
#'
#' @param treatmentA Data frame — treatment A (reference) cohort. Required
#'   columns: `subject_id`, `cohort_start_date`, `cohort_end_date`.
#' @param treatmentB Data frame — treatment B (switcher) cohort. Required
#'   columns: `subject_id`, `cohort_start_date`.
#' @param observationPeriod Data frame — OMOP observation_period. Required
#'   columns: `person_id`, `observation_period_start_date`,
#'   `observation_period_end_date`.
#' @param exposureSetDefinition `"time"` (days on A) or `"fills"` (number of
#'   A eras started before the switch). Default: `"time"`.
#' @param binWidthDays (`integer(1)`) Bin width in days. The raw exposure-set
#'   value is floored to the nearest multiple:
#'   `floor(E / binWidthDays) * binWidthDays`. `1` (the default) reproduces
#'   the exact-day design from Suissa et al. `30` groups patients within the
#'   same 30-day window, reducing the number of distinct sets and improving
#'   scalability. Must be `1` when `exposureSetDefinition = "fills"`. Note
#'   that floor-division indexes comparators at the start of the bin, while
#'   switchers may have up to `binWidthDays - 1` more days on A; on average
#'   the difference is half a bin width.
#'
#' @return A data frame with one row per (person, exposure-set) pair:
#'   \describe{
#'     \item{`person_id`}{Character person identifier.}
#'     \item{`exposure_set`}{Integer exposure-set identifier (0 = no prior A).}
#'     \item{`index_date`}{Date index date for this row.}
#'     \item{`is_switcher`}{Logical — `TRUE` for switchers, `FALSE` for comparators.}
#'     \item{`censor_date`}{Date — for comparator rows, the person's earliest B
#'       start date if they later switch (used to truncate follow-up); `NA` for
#'       switcher rows and for comparators who never switch.}
#'   }
#'
#' @keywords internal
computeExposureSetsInR <- function(treatmentA,
                                   treatmentB,
                                   observationPeriod,
                                   exposureSetDefinition = "time",
                                   binWidthDays = 1L) {
  checkmate::assertDataFrame(treatmentA,
    min.rows = 0,
    col.names = "named"
  )
  checkmate::assertDataFrame(treatmentB,
    min.rows = 0,
    col.names = "named"
  )
  checkmate::assertDataFrame(observationPeriod,
    min.rows = 0,
    col.names = "named"
  )
  checkmate::assertChoice(exposureSetDefinition, c("time", "fills"))
  checkmate::assertInt(binWidthDays, lower = 1L)
  if (exposureSetDefinition == "fills" && binWidthDays != 1L) {
    stop(
      "'binWidthDays' must be 1 when exposureSetDefinition = \"fills\"; ",
      "each fill is already a discrete unit and cannot be meaningfully binned."
    )
  }
  checkmate::assertNames(names(treatmentA),
    must.include = c("subject_id", "cohort_start_date", "cohort_end_date")
  )
  checkmate::assertNames(names(treatmentB),
    must.include = c("subject_id", "cohort_start_date")
  )
  checkmate::assertNames(names(observationPeriod),
    must.include = c(
      "person_id",
      "observation_period_start_date",
      "observation_period_end_date"
    )
  )

  switcherIds <- unique(treatmentB$subject_id)

  # ---- Switcher rows -------------------------------------------------------
  switcherRows <- lapply(switcherIds, function(pid) {
    bEras <- treatmentB[treatmentB$subject_id == pid, , drop = FALSE]
    aEras <- treatmentA[treatmentA$subject_id == pid, , drop = FALSE]
    bStart <- min(bEras$cohort_start_date)

    exposureSet <- if (exposureSetDefinition == "time") {
      .daysOnABeforeDate(aEras, bStart)
    } else {
      .fillsOnABeforeDate(aEras, bStart)
    }
    exposureSet <- as.integer((exposureSet %/% binWidthDays) * binWidthDays)

    data.frame(
      person_id = as.character(pid),
      exposure_set = as.integer(exposureSet),
      index_date = bStart,
      is_switcher = TRUE,
      censor_date = as.Date(NA_character_),
      stringsAsFactors = FALSE
    )
  })
  if (length(switcherRows) == 0L) {
    return(data.frame(
      person_id = character(0),
      exposure_set = integer(0),
      index_date = as.Date(character(0)),
      is_switcher = logical(0),
      censor_date = as.Date(character(0)),
      stringsAsFactors = FALSE
    ))
  }
  switcherData <- do.call(rbind, switcherRows)
  rownames(switcherData) <- NULL

  # ---- Comparator rows -----------------------------------------------------
  # Set 0 has no comparators. Comparator index dates are derived from a
  # person's A treatment history (the date when they reached E days/fills on A).
  # For E = 0 there is no A history to index on, so the comparator pool for
  # set 0 is structurally empty. Only sets > 0 are processed here.
  uniqueSets <- sort(unique(switcherData$exposure_set[switcherData$exposure_set > 0L]))

  # Include ALL A-users as potential comparators; future switchers are filtered
  # per-set below using their earliest B start date, which avoids conditioning
  # on future treatment (the bias the PNU design exists to prevent).
  comparatorIds <- unique(treatmentA$subject_id)

  # Earliest B start date per switcher (used for per-set censoring check)
  bStartByPid <- if (length(switcherIds) > 0L) {
    bRaw <- tapply(
      as.integer(treatmentB$cohort_start_date),
      as.character(treatmentB$subject_id),
      min
    )
    as.Date(bRaw, origin = "1970-01-01")
  } else {
    structure(as.Date(character(0)), names = character(0))
  }

  comparatorRows <- list()
  for (pid in comparatorIds) {
    aEras <- treatmentA[treatmentA$subject_id == pid, , drop = FALSE]
    aEras <- aEras[order(aEras$cohort_start_date), , drop = FALSE]

    obs <- observationPeriod[observationPeriod$person_id == pid, , drop = FALSE]

    pidChar <- as.character(pid)
    idx <- match(pidChar, names(bStartByPid))
    bStart <- if (!is.na(idx)) bStartByPid[[idx]] else as.Date(NA_character_)

    for (E in uniqueSets) {
      indexDate <- if (exposureSetDefinition == "time") {
        .findDateForDaysOnA(aEras, E)
      } else {
        .findDateForFillCount(aEras, E)
      }

      if (is.na(indexDate)) next

      # Exclude if the person has already switched to B by their index date.
      # Using strict < so a person who switches exactly on their index date is
      # excluded (they are the switcher, not a comparator, at that moment).
      if (!is.na(bStart) && indexDate >= bStart) next

      # Must still be on treatment A at index date
      onA <- any(
        aEras$cohort_start_date <= indexDate &
          aEras$cohort_end_date >= indexDate
      )
      if (!onA) next

      # Must be within observation period
      if (nrow(obs) == 0L) next
      inObs <- any(
        obs$observation_period_start_date <= indexDate &
          obs$observation_period_end_date >= indexDate
      )
      if (!inObs) next

      comparatorRows[[length(comparatorRows) + 1L]] <- data.frame(
        person_id = as.character(pid),
        exposure_set = as.integer(E),
        index_date = indexDate,
        is_switcher = FALSE,
        censor_date = bStart,
        stringsAsFactors = FALSE
      )
    }
  }

  comparatorData <- if (length(comparatorRows) == 0L) {
    NULL
  } else {
    d <- do.call(rbind, comparatorRows)
    rownames(d) <- NULL
    d
  }

  result <- rbind(switcherData, comparatorData)
  result[order(result$person_id, result$exposure_set), ]
}

# ---- Database implementation ---------------------------------------------

#' Compute exposure sets on a database server
#'
#' @description
#' Executes `GetExposureSets.sql` against a database cohort table and returns
#' the result as a tibble. The output schema matches [computeExposureSetsInR()].
#'
#' Observation-period eligibility is **not** checked here; that filter is
#' applied in [createStudyPopulation()].
#'
#' @param connection A `DatabaseConnector` connection object.
#' @param cohortDatabaseSchema Schema name that contains `cohortTable`.
#' @param cohortTable Name of the cohort table (without schema prefix).
#' @param targetCohortId (`integer(1)`) Cohort ID for treatment B (the
#'   switchers / new treatment). Aligns with CohortMethod's `targetId`
#'   convention.
#' @param comparatorPoolCohortId (`integer(1)`) Cohort ID for treatment A
#'   (the reference treatment pool from which comparators are drawn).
#' @param tempEmulationSchema Schema for temp-table emulation on databases that
#'   do not support native temp tables (e.g. Oracle, BigQuery). Pass `NULL`
#'   on supported databases.
#' @param exposureSetDefinition `"time"` (days on A) or `"fills"` (A era count).
#'   Default: `"time"`.
#' @param binWidthDays (`integer(1)`) Bin width in days (≥ 1). The raw
#'   exposure-set value is floored to the nearest multiple of this value.
#'   `1` (the default) reproduces the exact-day design. `30` reduces the
#'   number of distinct sets and improves scalability; see
#'   [computeExposureSetsInR()] for details.
#'
#' @return A [dplyr::tibble()] with columns `person_id` (character),
#'   `exposure_set` (integer), `index_date` (Date), `is_switcher` (logical),
#'   and `censor_date` (Date; `NA` for switchers and comparators who never
#'   switch to B).
#'
#' @details
#' Observation-period eligibility is **not** checked here; that filter is
#' applied by `CohortMethod::createStudyPopulation()` after the TCPS step.
#'
#' When `binWidthDays > 1`, floor-division indexes comparators at exactly the
#' bin floor, while switchers may have up to `binWidthDays - 1` more days on A
#' (average half a bin width). This systematic difference is small relative to
#' typical bin widths (≤ 15 days with 30-day bins) but should be noted when
#' reporting.
#'
#' @references
#' Suissa S, Moodie EE, Dell'Aniello S. Prevalent new-user cohort designs for
#' comparative drug effect studies by time-conditional propensity scores.
#' *Pharmacoepidemiol Drug Saf* 2017;26(4):459-468. \doi{10.1002/pds.4117}
#'
#' @examples
#' \dontrun{
#' connectionDetails <- DatabaseConnector::createConnectionDetails(
#'   dbms = "sqlite",
#'   server = ":memory:"
#' )
#' conn <- DatabaseConnector::connect(connectionDetails)
#' es <- getDbExposureSets(
#'   connection             = conn,
#'   cohortDatabaseSchema   = "main",
#'   cohortTable            = "cohort",
#'   targetCohortId         = 2L, # B-starters (switchers)
#'   comparatorPoolCohortId = 1L # A-users (comparator pool)
#' )
#' DatabaseConnector::disconnect(conn)
#' }
#'
#' @export
getDbExposureSets <- function(connection,
                              cohortDatabaseSchema,
                              cohortTable,
                              targetCohortId,
                              comparatorPoolCohortId,
                              tempEmulationSchema = NULL,
                              exposureSetDefinition = "time",
                              binWidthDays = 1L) {
  errorMessages <- checkmate::makeAssertCollection()
  checkmate::assertClass(connection, "DatabaseConnectorConnection", add = errorMessages)
  checkmate::assertCharacter(cohortDatabaseSchema, len = 1, add = errorMessages)
  checkmate::assertCharacter(cohortTable, len = 1, add = errorMessages)
  checkmate::assertInt(targetCohortId, lower = 1, add = errorMessages)
  checkmate::assertInt(comparatorPoolCohortId, lower = 1, add = errorMessages)
  checkmate::assertCharacter(tempEmulationSchema, len = 1, null.ok = TRUE, add = errorMessages)
  checkmate::assertChoice(exposureSetDefinition, c("time", "fills"), add = errorMessages)
  checkmate::assertInt(binWidthDays, lower = 1L, add = errorMessages)
  checkmate::reportAssertions(collection = errorMessages)
  if (exposureSetDefinition == "fills" && binWidthDays != 1L) {
    stop(
      "'binWidthDays' must be 1 when exposureSetDefinition = \"fills\"; ",
      "each fill is already a discrete unit and cannot be meaningfully binned."
    )
  }

  ParallelLogger::logInfo("Computing exposure sets on database")

  on.exit(
    SqlRender::loadRenderTranslateSql(
      sqlFilename = "DropExposureSets.sql",
      packageName = "PrevalentNewUser",
      dbms = connection@dbms,
      tempEmulationSchema = tempEmulationSchema
    ) |>
      DatabaseConnector::executeSql(
        connection = connection, progressBar = FALSE,
        reportOverallTime = FALSE
      ),
    add = TRUE
  )

  sql <- SqlRender::loadRenderTranslateSql(
    sqlFilename = "GetExposureSets.sql",
    packageName = "PrevalentNewUser",
    dbms = connection@dbms,
    tempEmulationSchema = tempEmulationSchema,
    cohort_database_schema = cohortDatabaseSchema,
    cohort_table = cohortTable,
    target_cohort_id = targetCohortId,
    comparator_pool_cohort_id = comparatorPoolCohortId,
    exposure_set_definition = exposureSetDefinition,
    bin_width_days = binWidthDays
  )
  DatabaseConnector::executeSql(connection, sql,
    progressBar = FALSE,
    reportOverallTime = FALSE
  )

  result <- DatabaseConnector::querySql(
    connection,
    sql = SqlRender::translate(
      "SELECT person_id, exposure_set, index_date, is_switcher, censor_date
       FROM #exposure_sets
       ORDER BY person_id, exposure_set;",
      targetDialect = connection@dbms,
      tempEmulationSchema = tempEmulationSchema
    ),
    snakeCaseToCamelCase = FALSE
  )

  # Normalise column names (DB returns upper-case) and coerce types
  dplyr::tibble(
    person_id    = as.character(result$PERSON_ID),
    exposure_set = as.integer(result$EXPOSURE_SET),
    index_date   = as.Date(result$INDEX_DATE),
    is_switcher  = as.logical(result$IS_SWITCHER),
    censor_date  = as.Date(result$CENSOR_DATE)
  )
}

# ---- writeComparatorCohort -----------------------------------------------

#' Write PNU-derived comparator cohort rows to the cohort table
#'
#' @description
#' Inserts one row per comparator-exposure-set pair (from the tibble returned
#' by [getDbExposureSets()]) into the cohort table, tagged with
#' `comparatorCohortId`. After this call, `CohortMethod::getDbCohortMethodData()`
#' can load the target (switcher) cohort and this comparator cohort together.
#'
#' A person who is eligible as a comparator in multiple exposure sets receives
#' one row per set, each with a different `cohort_start_date` (their
#' exposure-set-specific index date). CohortMethod assigns distinct `rowId`
#' values to each row, which [fitTcps()] uses to associate each row with its
#' exposure set.
#'
#' Any pre-existing rows with `cohort_definition_id = comparatorCohortId` are
#' deleted before the new rows are inserted, so the function is safe to call
#' repeatedly.
#'
#' @details
#' When `exposureSets` contains a `censor_date` column (produced by
#' [getDbExposureSets()]), `cohort_end_date` is set to `censor_date - 1` for
#' rows where it is non-`NA` (i.e. the comparator later switched to B). Using
#' the day *before* the switch date truncates the comparator's follow-up
#' without double-counting an outcome that occurs on the switch day itself,
#' preventing an immortal-time artefact. For rows with no `censor_date` or
#' where it is `NA`, `cohort_end_date` defaults to `index_date + 36500` days
#' (~100 years) as an open-ended placeholder. CohortMethod censors follow-up
#' at the CDM observation period end date when building the study population,
#' so the placeholder does not inflate follow-up time.
#'
#' @param connection A `DatabaseConnector` connection object.
#' @param cohortDatabaseSchema Schema name that contains `cohortTable`.
#' @param cohortTable Name of the cohort table (without schema prefix).
#' @param exposureSets Tibble returned by [getDbExposureSets()]. Must contain
#'   columns `person_id`, `exposure_set`, `index_date`, `is_switcher`.
#' @param comparatorCohortId (`integer(1)`) Cohort definition ID to assign to
#'   the written comparator rows. Must not already be in use for another cohort.
#' @param tempEmulationSchema Schema for temp-table emulation. Pass `NULL` on
#'   databases that support native temp tables.
#'
#' @return Invisibly, the number of rows written.
#'
#' @seealso [getDbExposureSets()], [fitTcps()]
#'
#' @references
#' Suissa S, Moodie EE, Dell'Aniello S. Prevalent new-user cohort designs for
#' comparative drug effect studies by time-conditional propensity scores.
#' *Pharmacoepidemiol Drug Saf* 2017;26(4):459-468. \doi{10.1002/pds.4117}
#'
#' @examples
#' \dontrun{
#' exposureSets <- getDbExposureSets(
#'   connection             = conn,
#'   cohortDatabaseSchema   = "scratch",
#'   cohortTable            = "cohort",
#'   targetCohortId         = 2L,
#'   comparatorPoolCohortId = 1L
#' )
#' writeComparatorCohort(
#'   connection           = conn,
#'   cohortDatabaseSchema = "scratch",
#'   cohortTable          = "cohort",
#'   exposureSets         = exposureSets,
#'   comparatorCohortId   = 9999L
#' )
#' }
#'
#' @export
writeComparatorCohort <- function(connection,
                                  cohortDatabaseSchema,
                                  cohortTable,
                                  exposureSets,
                                  comparatorCohortId,
                                  tempEmulationSchema = NULL) {
  errorMessages <- checkmate::makeAssertCollection()
  checkmate::assertClass(connection, "DatabaseConnectorConnection", add = errorMessages)
  checkmate::assertCharacter(cohortDatabaseSchema, len = 1, add = errorMessages)
  checkmate::assertCharacter(cohortTable, len = 1, add = errorMessages)
  checkmate::assertDataFrame(exposureSets, add = errorMessages)
  checkmate::assertNames(
    names(exposureSets),
    must.include = c("person_id", "exposure_set", "index_date", "is_switcher"),
    add = errorMessages
  )
  checkmate::assertInt(comparatorCohortId, lower = 1, add = errorMessages)
  checkmate::assertCharacter(tempEmulationSchema, len = 1, null.ok = TRUE, add = errorMessages)
  checkmate::reportAssertions(collection = errorMessages)

  comparators <- exposureSets[!exposureSets$is_switcher, ]

  if (nrow(comparators) == 0L) {
    message("No comparator rows in exposureSets; nothing written.")
    return(invisible(0L))
  }

  cohortEndDate <- as.Date(comparators$index_date) + 36500L
  if ("censor_date" %in% names(comparators)) {
    hasCensor <- !is.na(comparators$censor_date)
    cohortEndDate[hasCensor] <- as.Date(comparators$censor_date[hasCensor]) - 1L
  }

  # numeric (64-bit IEEE double) is exact for integers up to 2^53 and avoids
  # the silent NA overflow that as.integer() produces for IDs > 2,147,483,647.
  # DatabaseConnector maps numeric to FLOAT/DOUBLE; for BIGINT columns the
  # value is preserved without truncation.
  cohortRows <- data.frame(
    cohort_definition_id = as.integer(comparatorCohortId),
    subject_id           = as.numeric(comparators$person_id),
    cohort_start_date    = as.Date(comparators$index_date),
    cohort_end_date      = cohortEndDate,
    stringsAsFactors     = FALSE
  )

  # Delete any pre-existing rows for this cohort ID before inserting
  deleteSql <- SqlRender::translate(
    SqlRender::render(
      "DELETE FROM @cohort_database_schema.@cohort_table
       WHERE cohort_definition_id = @comparator_cohort_id;",
      cohort_database_schema = cohortDatabaseSchema,
      cohort_table = cohortTable,
      comparator_cohort_id = comparatorCohortId
    ),
    targetDialect = connection@dbms,
    tempEmulationSchema = tempEmulationSchema
  )
  DatabaseConnector::executeSql(connection, deleteSql,
    progressBar = FALSE, reportOverallTime = FALSE
  )

  DatabaseConnector::insertTable(
    connection        = connection,
    databaseSchema    = cohortDatabaseSchema,
    tableName         = cohortTable,
    data              = cohortRows,
    createTable       = FALSE,
    dropTableIfExists = FALSE
  )

  ParallelLogger::logInfo(sprintf(
    "Wrote %d comparator rows to %s.%s as cohort_definition_id = %d",
    nrow(cohortRows), cohortDatabaseSchema, cohortTable, comparatorCohortId
  ))
  invisible(nrow(cohortRows))
}

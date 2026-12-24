test_that("computeExposureSetsInR produces correct switcher rows for six-patient fixture", {
  f <- makeSixPatientFixture()

  result <- computeExposureSetsInR(
    treatmentA = f$treatmentA,
    treatmentB = f$treatmentB,
    observationPeriod = f$observationPeriod,
    exposureSetDefinition = "time"
  )

  switchers <- result[result$is_switcher, ]

  # Three switchers
  expect_equal(nrow(switchers), 3L)

  # Persons 1 & 2 in set 120
  sw12 <- switchers[switchers$person_id %in% c("1", "2"), ]
  expect_equal(nrow(sw12), 2L)
  expect_true(all(sw12$exposure_set == f$daysAt4m))
  expect_true(all(sw12$index_date == f$switch4m))

  # Person 3 in set 270
  sw3 <- switchers[switchers$person_id == "3", ]
  expect_equal(nrow(sw3), 1L)
  expect_equal(sw3$exposure_set, f$daysAt9m)
  expect_equal(sw3$index_date, f$switch9m)
})

test_that("computeExposureSetsInR produces correct comparator rows for six-patient fixture", {
  f <- makeSixPatientFixture()

  result <- computeExposureSetsInR(
    treatmentA = f$treatmentA,
    treatmentB = f$treatmentB,
    observationPeriod = f$observationPeriod,
    exposureSetDefinition = "time"
  )

  comparators <- result[!result$is_switcher, ]

  # Person 3 (future switcher at set 270) is now a valid comparator in set 120
  # only — their censor_date truncates follow-up at their own B start date.
  # Persons 4-6 (never switch) each appear in both sets = 7 rows total.
  expect_equal(nrow(comparators), 7L)
  expect_setequal(comparators$person_id, c("3", "4", "5", "6"))

  # Person 3 appears only in set 120, with censor_date = switch9m
  p3rows <- comparators[comparators$person_id == "3", ]
  expect_equal(nrow(p3rows), 1L)
  expect_equal(p3rows$exposure_set, f$daysAt4m)
  expect_equal(p3rows$censor_date, f$switch9m)

  # Persons 4-6 each appear twice (once per set), with no censor_date
  for (pid in c("4", "5", "6")) {
    rows <- comparators[comparators$person_id == pid, ]
    expect_equal(nrow(rows), 2L, info = paste("person", pid))
    expect_setequal(rows$exposure_set, c(f$daysAt4m, f$daysAt9m))
    expect_true(all(is.na(rows$censor_date)), info = paste("person", pid, "censor_date"))
  }

  # Comparator index dates are determined by their own A history, not calendar time
  comp120 <- comparators[comparators$exposure_set == f$daysAt4m, ]
  expect_true(all(comp120$index_date == f$switch4m))

  comp270 <- comparators[comparators$exposure_set == f$daysAt9m, ]
  expect_true(all(comp270$index_date == f$switch9m))
})

test_that("computeExposureSetsInR: switcher with no prior A gets exposure_set = 0", {
  # Person 99 is in treatmentB only (never on A)
  treatmentA <- data.frame(
    cohort_definition_id = 1L,
    subject_id = 1L,
    cohort_start_date = as.Date("2020-01-01"),
    cohort_end_date = as.Date("2022-12-31"),
    stringsAsFactors = FALSE
  )
  treatmentB <- data.frame(
    cohort_definition_id = 2L,
    subject_id = 99L,
    cohort_start_date = as.Date("2020-06-01"),
    cohort_end_date = as.Date("2022-12-31"),
    stringsAsFactors = FALSE
  )
  observationPeriod <- data.frame(
    person_id = c(1L, 99L),
    observation_period_start_date = rep(as.Date("2019-01-01"), 2L),
    observation_period_end_date = rep(as.Date("2022-12-31"), 2L),
    stringsAsFactors = FALSE
  )

  result <- computeExposureSetsInR(treatmentA, treatmentB, observationPeriod)

  set0 <- result[result$person_id == "99", ]
  expect_equal(nrow(set0), 1L)
  expect_equal(set0$exposure_set, 0L)
  expect_equal(set0$is_switcher, TRUE)
  expect_equal(set0$index_date, as.Date("2020-06-01"))
})

test_that("computeExposureSetsInR: switcher partway through first era gets correct days count", {
  # Person 1 starts A on Jan 1, switches to B on day 50 (Feb 19, 2020)
  switchDate <- as.Date("2020-01-01") + 50L
  treatmentA <- data.frame(
    cohort_definition_id = 1L,
    subject_id = 1L,
    cohort_start_date = as.Date("2020-01-01"),
    cohort_end_date = switchDate - 1L,
    stringsAsFactors = FALSE
  )
  treatmentB <- data.frame(
    cohort_definition_id = 2L,
    subject_id = 1L,
    cohort_start_date = switchDate,
    cohort_end_date = as.Date("2022-12-31"),
    stringsAsFactors = FALSE
  )
  observationPeriod <- data.frame(
    person_id = 1L,
    observation_period_start_date = as.Date("2019-01-01"),
    observation_period_end_date = as.Date("2022-12-31"),
    stringsAsFactors = FALSE
  )

  result <- computeExposureSetsInR(treatmentA, treatmentB, observationPeriod)

  sw <- result[result$is_switcher, ]
  expect_equal(sw$exposure_set, 50L)
  expect_equal(sw$index_date, switchDate)
})

test_that("computeExposureSetsInR: comparator not on A at candidate index date is excluded", {
  # Switcher (person 1) has 30 days on A, switches on day 30.
  # Person 2 only has A era from day 0 to day 20 — too short.
  switchDate <- as.Date("2020-01-01") + 30L
  treatmentA <- data.frame(
    cohort_definition_id = 1L,
    subject_id = c(1L, 2L),
    cohort_start_date = c(as.Date("2020-01-01"), as.Date("2020-01-01")),
    cohort_end_date = c(switchDate - 1L, as.Date("2020-01-01") + 20L),
    stringsAsFactors = FALSE
  )
  treatmentB <- data.frame(
    cohort_definition_id = 2L,
    subject_id = 1L,
    cohort_start_date = switchDate,
    cohort_end_date = as.Date("2022-12-31"),
    stringsAsFactors = FALSE
  )
  observationPeriod <- data.frame(
    person_id = c(1L, 2L),
    observation_period_start_date = rep(as.Date("2019-01-01"), 2L),
    observation_period_end_date = rep(as.Date("2022-12-31"), 2L),
    stringsAsFactors = FALSE
  )

  result <- computeExposureSetsInR(treatmentA, treatmentB, observationPeriod)

  # Person 2's A era ends on day 20; they are NOT on A at day 30 → not a comparator
  expect_equal(nrow(result), 1L)
  expect_equal(result$person_id, "1")
  expect_true(result$is_switcher)
})

test_that("computeExposureSetsInR handles fills definition", {
  # Person 1: 2 fills of A, switches to B at start of 3rd fill
  # Person 2: only 1 fill → eligible comparator for fills set 1, not 2
  # Person 3: 3 fills → eligible for both sets 1 and 2
  fill1Start <- as.Date("2020-01-01")
  fill2Start <- as.Date("2020-04-01")
  fill3Start <- as.Date("2020-07-01")
  switchDate <- fill3Start  # switches exactly when 3rd fill starts

  treatmentA <- data.frame(
    cohort_definition_id = 1L,
    subject_id = c(1L, 1L, 2L, 3L, 3L, 3L),
    cohort_start_date = c(fill1Start, fill2Start, fill1Start, fill1Start, fill2Start, fill3Start),
    cohort_end_date = c(
      fill2Start - 1L, switchDate - 1L,  # person 1 eras
      as.Date("2022-12-31"),             # person 2 (one long era)
      fill2Start - 1L, fill3Start - 1L, as.Date("2022-12-31")  # person 3 eras
    ),
    stringsAsFactors = FALSE
  )
  treatmentB <- data.frame(
    cohort_definition_id = 2L,
    subject_id = 1L,
    cohort_start_date = switchDate,
    cohort_end_date = as.Date("2022-12-31"),
    stringsAsFactors = FALSE
  )
  observationPeriod <- data.frame(
    person_id = c(1L, 2L, 3L),
    observation_period_start_date = rep(as.Date("2019-01-01"), 3L),
    observation_period_end_date = rep(as.Date("2022-12-31"), 3L),
    stringsAsFactors = FALSE
  )

  result <- computeExposureSetsInR(
    treatmentA, treatmentB, observationPeriod,
    exposureSetDefinition = "fills"
  )

  # Switcher: person 1 started 2 fills before switching → set 2
  sw <- result[result$is_switcher, ]
  expect_equal(sw$exposure_set, 2L)

  comparators <- result[!result$is_switcher, ]
  # Person 2 has 1 fill (long era, but only 1 era) → eligible for set 1, not set 2
  comp2 <- comparators[comparators$person_id == "2", ]
  expect_equal(nrow(comp2), 0L)  # only set 2 exists (from switcher), person 2 has only 1 fill

  # Person 3 has 3 fills → fill 2 starts fill2Start
  comp3 <- comparators[comparators$person_id == "3", ]
  expect_equal(nrow(comp3), 1L)
  expect_equal(comp3$exposure_set, 2L)
  expect_equal(comp3$index_date, fill2Start)
})

test_that("computeExposureSetsInR returns empty data frame when no switchers", {
  f <- makeSixPatientFixture()
  result <- computeExposureSetsInR(
    treatmentA = f$treatmentA,
    treatmentB = f$treatmentB[integer(0), ],
    observationPeriod = f$observationPeriod
  )
  expect_equal(nrow(result), 0L)
  expect_named(result, c("person_id", "exposure_set", "index_date", "is_switcher", "censor_date"))
})

test_that("computeExposureSetsInR errors on wrong exposureSetDefinition", {
  f <- makeSixPatientFixture()
  expect_error(
    computeExposureSetsInR(f$treatmentA, f$treatmentB, f$observationPeriod,
      exposureSetDefinition = "bad"
    )
  )
})

# ---- Set 0: B-starters with no prior A -------------------------------------
#
# When a B-starter has zero prior A their exposure_set is 0. Set 0 has no
# comparators: comparator index dates are derived from a person's A treatment
# history (the date they reached E days/fills on A), and for E = 0 there is
# no A history to index on. The set-0 comparator pool is structurally empty.
# Only switcher rows are returned for set-0 patients.

test_that("set-0: all switchers labelled is_switcher=TRUE with exposure_set=0", {
  b_starts <- as.Date(c("2020-03-01", "2020-07-01", "2020-11-01"))

  # Persons 1-3 start B with zero prior A.
  treatmentA <- data.frame(
    cohort_definition_id = 1L,
    subject_id           = c(4L, 5L),
    cohort_start_date    = as.Date(c("2020-01-01", "2020-01-01")),
    cohort_end_date      = as.Date(c("2022-12-31", "2022-12-31")),
    stringsAsFactors     = FALSE
  )
  treatmentB <- data.frame(
    cohort_definition_id = 2L,
    subject_id           = c(1L, 2L, 3L),
    cohort_start_date    = b_starts,
    cohort_end_date      = rep(as.Date("2022-12-31"), 3L),
    stringsAsFactors     = FALSE
  )
  observationPeriod <- data.frame(
    person_id                     = c(1L, 2L, 3L, 4L, 5L),
    observation_period_start_date = rep(as.Date("2019-01-01"), 5L),
    observation_period_end_date   = rep(as.Date("2022-12-31"), 5L),
    stringsAsFactors              = FALSE
  )

  result <- computeExposureSetsInR(treatmentA, treatmentB, observationPeriod)

  # Only the three B-starters appear; all in set 0, all marked as switchers.
  expect_equal(nrow(result), 3L)
  expect_setequal(result$person_id, c("1", "2", "3"))
  expect_true(all(result$exposure_set == 0L))
  expect_true(all(result$is_switcher))

  # Index dates are the B start dates.
  result_sorted <- result[order(result$person_id), ]
  expect_equal(result_sorted$index_date, sort(b_starts))

  # A-only persons 4 and 5 produce no rows: set-0 comparator pool is empty.
  expect_false(any(result$person_id %in% c("4", "5")))
})

test_that("set-0: fills definition also assigns exposure_set=0 for no-prior-A switchers", {
  treatmentB <- data.frame(
    cohort_definition_id = 2L,
    subject_id           = 1L,
    cohort_start_date    = as.Date("2020-06-01"),
    cohort_end_date      = as.Date("2022-12-31"),
    stringsAsFactors     = FALSE
  )
  observationPeriod <- data.frame(
    person_id                     = 1L,
    observation_period_start_date = as.Date("2019-01-01"),
    observation_period_end_date   = as.Date("2022-12-31"),
    stringsAsFactors              = FALSE
  )

  result <- computeExposureSetsInR(
    treatmentA        = data.frame(
      cohort_definition_id = integer(0), subject_id = integer(0),
      cohort_start_date    = as.Date(character(0)),
      cohort_end_date      = as.Date(character(0))
    ),
    treatmentB        = treatmentB,
    observationPeriod = observationPeriod,
    exposureSetDefinition = "fills"
  )

  expect_equal(nrow(result), 1L)
  expect_equal(result$exposure_set, 0L)
  expect_true(result$is_switcher)
})

# ---- SQL translation tests (no database required) ------------------------

test_that("GetExposureSets.sql translates without error for all target dialects", {
  sqlFile <- system.file("sql", "sql_server", "GetExposureSets.sql",
    package = "PrevalentNewUser"
  )
  sql <- SqlRender::readSql(sqlFile)
  rendered <- SqlRender::render(sql,
    cohort_database_schema    = "scratch",
    cohort_table              = "cohort",
    target_cohort_id          = 2L,
    comparator_pool_cohort_id = 1L,
    exposure_set_definition   = "time"
  )
  dialects <- c(
    "sql server", "postgresql", "redshift",
    "oracle", "snowflake", "spark", "bigquery", "sqlite"
  )
  for (d in dialects) {
    out <- try(SqlRender::translate(rendered, targetDialect = d), silent = TRUE)
    expect_false(inherits(out, "try-error"), label = paste("dialect:", d))
  }
})

test_that("DropExposureSets.sql translates without error for all target dialects", {
  sqlFile <- system.file("sql", "sql_server", "DropExposureSets.sql",
    package = "PrevalentNewUser"
  )
  sql <- SqlRender::readSql(sqlFile)
  rendered <- SqlRender::render(sql)
  for (d in c("sql server", "postgresql", "redshift",
               "oracle", "snowflake", "spark", "bigquery", "sqlite")) {
    out <- try(SqlRender::translate(rendered, targetDialect = d), silent = TRUE)
    expect_false(inherits(out, "try-error"), label = paste("dialect:", d))
  }
})

test_that("GetExposureSets.sql renders with fills definition without error", {
  sqlFile <- system.file("sql", "sql_server", "GetExposureSets.sql",
    package = "PrevalentNewUser"
  )
  rendered <- SqlRender::render(
    SqlRender::readSql(sqlFile),
    cohort_database_schema    = "scratch",
    cohort_table              = "cohort",
    target_cohort_id          = 2L,
    comparator_pool_cohort_id = 1L,
    exposure_set_definition   = "fills"
  )
  expect_no_error(SqlRender::translate(rendered, targetDialect = "postgresql"))
})

# ---- Eunomia comparison test (skipped if Eunomia not available) ----------

test_that("getDbExposureSets matches computeExposureSetsInR on six-patient fixture", {
  skip_if(!eunomiaAvailable(), "Eunomia not installed")

  f <- makeSixPatientFixture()

  # Set up a clean in-memory Eunomia database
  connectionDetails <- Eunomia::getEunomiaConnectionDetails()
  conn <- DatabaseConnector::connect(connectionDetails)
  on.exit(DatabaseConnector::disconnect(conn), add = TRUE)

  # Insert the six-patient fixture into a cohort table
  cohortData <- rbind(f$treatmentA, f$treatmentB)
  DatabaseConnector::insertTable(
    connection = conn,
    tableName = "main.cohort",
    data = cohortData,
    createTable = TRUE,
    dropTableIfExists = TRUE
  )

  # Insert observation period
  DatabaseConnector::insertTable(
    connection = conn,
    tableName = "main.observation_period",
    data = f$observationPeriod[, c(
      "person_id",
      "observation_period_start_date",
      "observation_period_end_date"
    )],
    createTable = FALSE,
    dropTableIfExists = FALSE
  )

  # SQL result
  sqlResult <- getDbExposureSets(
    connection             = conn,
    cohortDatabaseSchema   = "main",
    cohortTable            = "cohort",
    targetCohortId         = 2L,  # B cohort (switchers)
    comparatorPoolCohortId = 1L,  # A cohort (pool)
    exposureSetDefinition  = "time"
  )

  # R reference result
  rResult <- computeExposureSetsInR(
    treatmentA = f$treatmentA,
    treatmentB = f$treatmentB,
    observationPeriod = f$observationPeriod,
    exposureSetDefinition = "time"
  )

  # Normalise both to the same sort order for comparison
  normSort <- function(df) {
    df[order(df$person_id, df$exposure_set), ]
  }
  sqlNorm <- normSort(as.data.frame(sqlResult))
  rNorm <- normSort(rResult)

  expect_equal(nrow(sqlNorm), nrow(rNorm))
  expect_equal(sqlNorm$person_id, rNorm$person_id)
  expect_equal(sqlNorm$exposure_set, rNorm$exposure_set)
  expect_equal(sqlNorm$index_date, rNorm$index_date)
  expect_equal(sqlNorm$is_switcher, rNorm$is_switcher)
  expect_equal(sqlNorm$censor_date, rNorm$censor_date)
})

# ---- writeComparatorCohort: validation -------------------------------------

test_that("writeComparatorCohort errors on missing required columns", {
  skip_if(!eunomiaAvailable(), "Eunomia not installed")
  conn <- DatabaseConnector::connect(Eunomia::getEunomiaConnectionDetails())
  on.exit(DatabaseConnector::disconnect(conn), add = TRUE)

  bad <- data.frame(person_id = "1", wrong_col = 1L)
  expect_error(
    writeComparatorCohort(conn, "main", "cohort", bad, 9999L),
    regexp = "must.include"
  )
})

test_that("writeComparatorCohort returns 0 invisibly when no comparator rows", {
  skip_if(!eunomiaAvailable(), "Eunomia not installed")
  conn <- DatabaseConnector::connect(Eunomia::getEunomiaConnectionDetails())
  on.exit(DatabaseConnector::disconnect(conn), add = TRUE)

  switchers_only <- data.frame(
    person_id    = c("1", "2"),
    exposure_set = c(120L, 270L),
    index_date   = as.Date(c("2020-05-01", "2020-10-01")),
    is_switcher  = c(TRUE, TRUE),
    stringsAsFactors = FALSE
  )
  result <- suppressMessages(
    writeComparatorCohort(conn, "main", "cohort", switchers_only, 9999L)
  )
  expect_equal(result, 0L)
})

# ---- writeComparatorCohort: behaviour (Eunomia) ----------------------------

test_that("writeComparatorCohort writes correct rows for six-patient fixture", {
  skip_if(!eunomiaAvailable(), "Eunomia not installed")

  f <- makeSixPatientFixture()
  connectionDetails <- Eunomia::getEunomiaConnectionDetails()
  conn <- DatabaseConnector::connect(connectionDetails)
  on.exit(DatabaseConnector::disconnect(conn), add = TRUE)

  cohortData <- rbind(f$treatmentA, f$treatmentB)
  DatabaseConnector::insertTable(
    connection = conn, tableName = "main.cohort", data = cohortData,
    createTable = TRUE, dropTableIfExists = TRUE
  )

  exposureSets <- getDbExposureSets(
    connection             = conn,
    cohortDatabaseSchema   = "main",
    cohortTable            = "cohort",
    targetCohortId         = 2L,
    comparatorPoolCohortId = 1L
  )

  nWritten <- writeComparatorCohort(
    connection           = conn,
    cohortDatabaseSchema = "main",
    cohortTable          = "cohort",
    exposureSets         = exposureSets,
    comparatorCohortId   = 9999L
  )

  # Person 3 (comparator in set 120 only) + persons 4-6 (each in both sets) = 7 rows
  expect_equal(nWritten, 7L)

  written <- DatabaseConnector::querySql(
    conn,
    "SELECT cohort_definition_id, subject_id, cohort_start_date, cohort_end_date
     FROM main.cohort
     WHERE cohort_definition_id = 9999
     ORDER BY subject_id, cohort_start_date;",
    snakeCaseToCamelCase = FALSE
  )

  expect_equal(nrow(written), 7L)
  expect_true(all(written$COHORT_DEFINITION_ID == 9999L))
  # Persons 3 (once), 4, 5, 6 (each twice)
  expect_setequal(written$SUBJECT_ID, c(3L, 4L, 4L, 5L, 5L, 6L, 6L))
  # Person 3's cohort_end_date must equal switch9m - 1 (day before their switch)
  p3row <- written[written$SUBJECT_ID == 3L, ]
  expect_equal(as.Date(p3row$COHORT_END_DATE), f$switch9m - 1L)
  # Index dates are the two switcher dates
  expect_setequal(
    unique(as.Date(written$COHORT_START_DATE)),
    c(f$switch4m, f$switch9m)
  )
})

# ---- Future-switcher censor_date test ----------------------------------------

test_that("computeExposureSetsInR: future-switcher is comparator before but not at switch date", {
  # Person 1 starts A on day 0, A era spans days 0 to 2022-12-31, switches to
  # B on day 548. Three other switchers create sets 120, 547, and 548 by having
  # exactly that many days of A before they switch.
  #
  # Expected behaviour for person 1 as comparator:
  #   set 120: index day 120 < bStart day 548 → valid, censor_date = bStart
  #   set 547: index day 547 < bStart day 548 → valid
  #   set 548: index day 548 == bStart        → excluded
  aStart <- as.Date("2020-01-01")
  bStart <- aStart + 548L

  treatmentA <- data.frame(
    cohort_definition_id = 1L,
    subject_id           = c(1L, 2L, 3L, 4L),
    cohort_start_date    = rep(aStart, 4L),
    cohort_end_date      = c(
      as.Date("2022-12-31"),  # person 1 stays on A
      aStart + 119L,          # person 2: 120 days on A, then switches
      aStart + 546L,          # person 3: 547 days on A, then switches
      aStart + 547L           # person 4: 548 days on A, then switches
    ),
    stringsAsFactors = FALSE
  )
  treatmentB <- data.frame(
    cohort_definition_id = 2L,
    subject_id           = c(1L, 2L, 3L, 4L),
    cohort_start_date    = c(bStart, aStart + 120L, aStart + 547L, aStart + 548L),
    cohort_end_date      = rep(as.Date("2022-12-31"), 4L),
    stringsAsFactors     = FALSE
  )
  observationPeriod <- data.frame(
    person_id                     = c(1L, 2L, 3L, 4L),
    observation_period_start_date = rep(as.Date("2019-01-01"), 4L),
    observation_period_end_date   = rep(as.Date("2022-12-31"), 4L),
    stringsAsFactors              = FALSE
  )

  result <- computeExposureSetsInR(treatmentA, treatmentB, observationPeriod)

  comp1 <- result[!result$is_switcher & result$person_id == "1", ]

  # Person 1 is a valid comparator in set 120 and set 547 (index < bStart)
  expect_true(any(comp1$exposure_set == 120L))
  expect_true(any(comp1$exposure_set == 547L))

  set120row <- comp1[comp1$exposure_set == 120L, ]
  expect_equal(set120row$censor_date, bStart)

  # Person 1 must NOT be a comparator in set 548 (index date == bStart)
  expect_false(any(comp1$exposure_set == 548L))
})

# ---- Era-boundary comparator exclusion (Step 4.5) --------------------------

test_that("computeExposureSetsInR: comparator whose era exactly spans set E is excluded", {
  # Comparator (person 2) has a single A era that is exactly 120 days long.
  # Their index date for set 120 would fall on era_end + 1 (they are off A
  # that day), so they must NOT appear as a comparator in set 120.
  # The R reference handles this via the onA check.
  aStart <- as.Date("2020-01-01")
  bStart <- aStart + 120L  # switcher has exactly 120 days on A

  treatmentA <- data.frame(
    cohort_definition_id = 1L,
    subject_id           = c(1L, 2L),
    cohort_start_date    = c(aStart, aStart),
    cohort_end_date      = c(as.Date("2022-12-31"), aStart + 119L),
    stringsAsFactors = FALSE
  )
  treatmentB <- data.frame(
    cohort_definition_id = 2L,
    subject_id           = 1L,
    cohort_start_date    = bStart,
    cohort_end_date      = as.Date("2022-12-31"),
    stringsAsFactors     = FALSE
  )
  observationPeriod <- data.frame(
    person_id                     = c(1L, 2L),
    observation_period_start_date = rep(as.Date("2019-01-01"), 2L),
    observation_period_end_date   = rep(as.Date("2022-12-31"), 2L),
    stringsAsFactors              = FALSE
  )

  result <- computeExposureSetsInR(treatmentA, treatmentB, observationPeriod)
  comp2 <- result[!result$is_switcher & result$person_id == "2", ]
  expect_equal(nrow(comp2), 0L)
})

test_that("getDbExposureSets: era-boundary comparator excluded; SQL and R reference agree", {
  skip_if(!eunomiaAvailable(), "Eunomia not installed")

  aStart <- as.Date("2020-01-01")
  bStart <- aStart + 120L

  treatmentA <- data.frame(
    cohort_definition_id = 1L,
    subject_id           = c(1L, 2L),
    cohort_start_date    = c(aStart, aStart),
    cohort_end_date      = c(as.Date("2022-12-31"), aStart + 119L),
    stringsAsFactors = FALSE
  )
  treatmentB <- data.frame(
    cohort_definition_id = 2L,
    subject_id           = 1L,
    cohort_start_date    = bStart,
    cohort_end_date      = as.Date("2022-12-31"),
    stringsAsFactors     = FALSE
  )
  observationPeriod <- data.frame(
    person_id                     = c(1L, 2L),
    observation_period_start_date = rep(as.Date("2019-01-01"), 2L),
    observation_period_end_date   = rep(as.Date("2022-12-31"), 2L),
    stringsAsFactors              = FALSE
  )

  conn <- DatabaseConnector::connect(Eunomia::getEunomiaConnectionDetails())
  on.exit(DatabaseConnector::disconnect(conn), add = TRUE)

  DatabaseConnector::insertTable(
    connection = conn, tableName = "main.cohort",
    data = rbind(treatmentA, treatmentB),
    createTable = TRUE, dropTableIfExists = TRUE
  )

  sqlResult <- getDbExposureSets(
    connection = conn, cohortDatabaseSchema = "main", cohortTable = "cohort",
    targetCohortId = 2L, comparatorPoolCohortId = 1L
  )

  rResult <- computeExposureSetsInR(treatmentA, treatmentB, observationPeriod)

  comp2_sql <- sqlResult[!sqlResult$is_switcher & sqlResult$person_id == "2", ]
  comp2_r   <- rResult[!rResult$is_switcher & rResult$person_id == "2", ]
  expect_equal(nrow(comp2_sql), 0L)
  expect_equal(nrow(comp2_r), 0L)
})

# ---- Person ID overflow (Step 4.6) -----------------------------------------

test_that("writeComparatorCohort does not overflow person_id > 2^31", {
  skip_if(!eunomiaAvailable(), "Eunomia not installed")

  conn <- DatabaseConnector::connect(Eunomia::getEunomiaConnectionDetails())
  on.exit(DatabaseConnector::disconnect(conn), add = TRUE)

  # Create cohort table with BIGINT subject_id so the large ID survives storage
  DatabaseConnector::executeSql(
    conn,
    "DROP TABLE IF EXISTS main.cohort;
     CREATE TABLE main.cohort (
       cohort_definition_id INTEGER,
       subject_id           BIGINT,
       cohort_start_date    DATE,
       cohort_end_date      DATE
     );",
    progressBar = FALSE, reportOverallTime = FALSE
  )

  bigId <- "3000000000"
  exposureSets <- data.frame(
    person_id    = bigId,
    exposure_set = 120L,
    index_date   = as.Date("2020-05-01"),
    is_switcher  = FALSE,
    censor_date  = as.Date(NA_character_),
    stringsAsFactors = FALSE
  )

  suppressMessages(
    writeComparatorCohort(conn, "main", "cohort", exposureSets, 9999L)
  )

  written <- DatabaseConnector::querySql(
    conn,
    "SELECT subject_id FROM main.cohort WHERE cohort_definition_id = 9999;",
    snakeCaseToCamelCase = FALSE
  )
  expect_equal(nrow(written), 1L)
  expect_false(is.na(written$SUBJECT_ID))
  expect_equal(as.numeric(written$SUBJECT_ID), as.numeric(bigId))
})

test_that("writeComparatorCohort is idempotent (no duplicates on rerun)", {
  skip_if(!eunomiaAvailable(), "Eunomia not installed")

  f <- makeSixPatientFixture()
  conn <- DatabaseConnector::connect(Eunomia::getEunomiaConnectionDetails())
  on.exit(DatabaseConnector::disconnect(conn), add = TRUE)

  cohortData <- rbind(f$treatmentA, f$treatmentB)
  DatabaseConnector::insertTable(
    connection = conn, tableName = "main.cohort", data = cohortData,
    createTable = TRUE, dropTableIfExists = TRUE
  )

  exposureSets <- getDbExposureSets(
    connection = conn, cohortDatabaseSchema = "main", cohortTable = "cohort",
    targetCohortId = 2L, comparatorPoolCohortId = 1L
  )

  writeComparatorCohort(conn, "main", "cohort", exposureSets, 9999L)
  writeComparatorCohort(conn, "main", "cohort", exposureSets, 9999L)

  count <- DatabaseConnector::querySql(
    conn,
    "SELECT COUNT(*) AS n FROM main.cohort WHERE cohort_definition_id = 9999;",
    snakeCaseToCamelCase = FALSE
  )
  expect_equal(count$N, 7L)
})

# ---- Exposure-set binning (Step 5.1) ----------------------------------------

test_that("computeExposureSetsInR bins exposure sets with binWidthDays = 30", {
  # Switcher has 50 raw days on A → bin 30 (floor(50/30)*30 = 30).
  # Comparator (person 2) has a long era; their index date for set 30 is
  # aStart + 30 (the day they reach the bin lower bound).
  aStart <- as.Date("2020-01-01")
  bStart <- aStart + 50L

  treatmentA <- data.frame(
    cohort_definition_id = 1L,
    subject_id           = c(1L, 2L),
    cohort_start_date    = c(aStart, aStart),
    cohort_end_date      = c(aStart + 49L, as.Date("2022-12-31")),
    stringsAsFactors     = FALSE
  )
  treatmentB <- data.frame(
    cohort_definition_id = 2L,
    subject_id           = 1L,
    cohort_start_date    = bStart,
    cohort_end_date      = as.Date("2022-12-31"),
    stringsAsFactors     = FALSE
  )
  observationPeriod <- data.frame(
    person_id                     = c(1L, 2L),
    observation_period_start_date = rep(as.Date("2019-01-01"), 2L),
    observation_period_end_date   = rep(as.Date("2022-12-31"), 2L),
    stringsAsFactors              = FALSE
  )

  result <- computeExposureSetsInR(
    treatmentA, treatmentB, observationPeriod,
    binWidthDays = 30L
  )

  sw <- result[result$is_switcher, ]
  expect_equal(sw$exposure_set, 30L)   # 50 raw → bin 30
  expect_equal(sw$index_date, bStart)

  # Person 1 (future switcher, A era ends day 49) is also a valid comparator
  # in set 30 (day 30 < bStart day 50); they carry censor_date = bStart.
  # Person 2 (never switches) is a comparator with no censor_date.
  comp <- result[!result$is_switcher, ]
  expect_equal(nrow(comp), 2L)
  expect_true(all(comp$exposure_set == 30L))
  expect_true(all(comp$index_date == aStart + 30L))  # indexed at bin lower bound

  expect_equal(comp[comp$person_id == "1", ]$censor_date, bStart)
  expect_true(is.na(comp[comp$person_id == "2", ]$censor_date))
})

test_that("computeExposureSetsInR with binWidthDays = 1 reproduces default (exact-day)", {
  f <- makeSixPatientFixture()

  result_default <- computeExposureSetsInR(
    f$treatmentA, f$treatmentB, f$observationPeriod
  )
  result_bin1 <- computeExposureSetsInR(
    f$treatmentA, f$treatmentB, f$observationPeriod,
    binWidthDays = 1L
  )

  expect_equal(result_default, result_bin1)
})

test_that("getDbExposureSets SQL and R reference agree with binWidthDays = 30", {
  skip_if(!eunomiaAvailable(), "Eunomia not installed")

  aStart <- as.Date("2020-01-01")
  bStart <- aStart + 50L

  treatmentA <- data.frame(
    cohort_definition_id = 1L,
    subject_id           = c(1L, 2L),
    cohort_start_date    = c(aStart, aStart),
    cohort_end_date      = c(aStart + 49L, as.Date("2022-12-31")),
    stringsAsFactors     = FALSE
  )
  treatmentB <- data.frame(
    cohort_definition_id = 2L,
    subject_id           = 1L,
    cohort_start_date    = bStart,
    cohort_end_date      = as.Date("2022-12-31"),
    stringsAsFactors     = FALSE
  )
  observationPeriod <- data.frame(
    person_id                     = c(1L, 2L),
    observation_period_start_date = rep(as.Date("2019-01-01"), 2L),
    observation_period_end_date   = rep(as.Date("2022-12-31"), 2L),
    stringsAsFactors              = FALSE
  )

  conn <- DatabaseConnector::connect(Eunomia::getEunomiaConnectionDetails())
  on.exit(DatabaseConnector::disconnect(conn), add = TRUE)

  DatabaseConnector::insertTable(
    connection = conn, tableName = "main.cohort",
    data = rbind(treatmentA, treatmentB),
    createTable = TRUE, dropTableIfExists = TRUE
  )

  sqlResult <- getDbExposureSets(
    connection = conn, cohortDatabaseSchema = "main", cohortTable = "cohort",
    targetCohortId = 2L, comparatorPoolCohortId = 1L,
    binWidthDays = 30L
  )
  rResult <- computeExposureSetsInR(
    treatmentA, treatmentB, observationPeriod,
    binWidthDays = 30L
  )

  norm <- function(df) df[order(df$person_id, df$exposure_set), ]
  sqlNorm <- norm(as.data.frame(sqlResult))
  rNorm   <- norm(rResult)

  expect_equal(nrow(sqlNorm), nrow(rNorm))
  expect_equal(sqlNorm$exposure_set, rNorm$exposure_set)
  expect_equal(sqlNorm$index_date,   rNorm$index_date)
  expect_equal(sqlNorm$is_switcher,  rNorm$is_switcher)
})

test_that("getDbExposureSets SQL and R reference agree with exposureSetDefinition = 'fills'", {
  skip_if(!eunomiaAvailable(), "Eunomia not installed")

  # Three-person fills fixture (matches the R-only test at line ~165):
  #   Person 1: 2 A fills, switches to B on the 3rd fill start (is_switcher, set 2)
  #   Person 2: 1 A fill (long era) → eligible comparator in set 1 only; set 1
  #             does not exist (only switcher is in set 2), so no comparator rows
  #   Person 3: 3 A fills → comparator in set 2 (the only set), indexed at fill 2
  fill1Start <- as.Date("2020-01-01")
  fill2Start <- as.Date("2020-04-01")
  fill3Start <- as.Date("2020-07-01")
  switchDate <- fill3Start

  treatmentA <- data.frame(
    cohort_definition_id = 1L,
    subject_id = c(1L, 1L, 2L, 3L, 3L, 3L),
    cohort_start_date = c(
      fill1Start, fill2Start,
      fill1Start,
      fill1Start, fill2Start, fill3Start
    ),
    cohort_end_date = c(
      fill2Start - 1L, switchDate - 1L,
      as.Date("2022-12-31"),
      fill2Start - 1L, fill3Start - 1L, as.Date("2022-12-31")
    ),
    stringsAsFactors = FALSE
  )
  treatmentB <- data.frame(
    cohort_definition_id = 2L,
    subject_id = 1L,
    cohort_start_date = switchDate,
    cohort_end_date = as.Date("2022-12-31"),
    stringsAsFactors = FALSE
  )
  observationPeriod <- data.frame(
    person_id = c(1L, 2L, 3L),
    observation_period_start_date = rep(as.Date("2019-01-01"), 3L),
    observation_period_end_date   = rep(as.Date("2022-12-31"), 3L),
    stringsAsFactors = FALSE
  )

  connectionDetails <- Eunomia::getEunomiaConnectionDetails()
  conn <- DatabaseConnector::connect(connectionDetails)
  on.exit(DatabaseConnector::disconnect(conn), add = TRUE)

  DatabaseConnector::insertTable(
    connection = conn,
    tableName = "main.cohort",
    data = rbind(treatmentA, treatmentB),
    createTable = TRUE,
    dropTableIfExists = TRUE
  )
  DatabaseConnector::insertTable(
    connection = conn,
    tableName = "main.observation_period",
    data = observationPeriod[, c(
      "person_id",
      "observation_period_start_date",
      "observation_period_end_date"
    )],
    createTable = FALSE,
    dropTableIfExists = FALSE
  )

  sqlResult <- getDbExposureSets(
    connection             = conn,
    cohortDatabaseSchema   = "main",
    cohortTable            = "cohort",
    targetCohortId         = 2L,
    comparatorPoolCohortId = 1L,
    exposureSetDefinition  = "fills"
  )

  rResult <- computeExposureSetsInR(
    treatmentA        = treatmentA,
    treatmentB        = treatmentB,
    observationPeriod = observationPeriod,
    exposureSetDefinition = "fills"
  )

  norm <- function(df) df[order(df$person_id, df$exposure_set), ]
  sqlNorm <- norm(as.data.frame(sqlResult))
  rNorm   <- norm(rResult)

  # Both should return exactly two rows: switcher (person 1) and comparator
  # (person 3, indexed at fill2Start).
  expect_equal(nrow(sqlNorm), nrow(rNorm))
  expect_equal(sqlNorm$person_id,    rNorm$person_id)
  expect_equal(sqlNorm$exposure_set, rNorm$exposure_set)
  expect_equal(sqlNorm$index_date,   rNorm$index_date)
  expect_equal(sqlNorm$is_switcher,  rNorm$is_switcher)
})

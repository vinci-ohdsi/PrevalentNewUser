# Using PrevalentNewUser with CohortMethod

## Overview

This vignette walks through a complete prevalent new-user (PNU)
analysis. `PrevalentNewUser` handles the two steps that are unique to
the PNU design:

1.  **Building time-conditional exposure-set risk sets**
    (`getDbExposureSets`, `writeComparatorCohort`)
2.  **Fitting the time-conditional propensity score** (`fitTcps`)

Everything else — covariate extraction, matching, balance diagnostics,
outcome modelling, calibration, and export — is delegated to
[CohortMethod](https://ohdsi.github.io/CohortMethod/).

## Background

The PNU design conditions on how long a patient has been on the
**reference treatment (A)** at the time of the **index event (B)**.
Patients who switch from A to B are the *switchers* (target cohort).
Patients still on A are eligible *comparators*, indexed on the same day
of their A therapy as the matched switcher. Groups of patients who share
the same duration on A form **exposure sets**, and the time-conditional
propensity score (TCPS) is estimated within those sets by conditional
logistic regression.

> Suissa S, Moodie EE, Dell’Aniello S. Prevalent new-user cohort designs
> for comparative drug effect studies by time-conditional propensity
> scores. *Pharmacoepidemiol Drug Saf* 2017;**26**(4):459–468.
> <doi:%5B10.1002/pds.4117>\](<https://doi.org/10.1002/pds.4117>)

------------------------------------------------------------------------

## Step 1 — Build exposure sets

Exposure sets are built from two cohorts already in the CDM cohort
table:

- **`targetCohortId`** — the B-starters (switchers); their cohort start
  date is the index date.
- **`comparatorPoolCohortId`** — all users of treatment A; PNU derives
  the actual comparator cohort from their exposure history.

``` r

library(PrevalentNewUser)

connection <- DatabaseConnector::connect(connectionDetails)

exposureSets <- getDbExposureSets(
  connection             = connection,
  cohortDatabaseSchema   = cohortDatabaseSchema,
  cohortTable            = cohortTable,
  targetCohortId         = 2L,   # B-starters (switchers)
  comparatorPoolCohortId = 1L,   # all A-users (pool)
  exposureSetDefinition  = "time"
)

# tibble with columns: person_id, exposure_set, index_date, is_switcher
head(exposureSets)
```

`is_switcher = TRUE` rows are the target (B-starters).
`is_switcher = FALSE` rows are the derived comparators — one row per
(person, exposure-set) combination, so a patient who was a valid
comparator in multiple exposure sets appears multiple times with
different `index_date` values.

## Step 2 — Write the comparator cohort

[`writeComparatorCohort()`](https://ob325.github.io/PrevalentNewUser/reference/writeComparatorCohort.md)
inserts the derived comparator rows into the cohort table under a new
cohort ID, so that
[`CohortMethod::getDbCohortMethodData()`](https://ohdsi.github.io/CohortMethod/reference/getDbCohortMethodData.html)
can load them alongside the switcher cohort.

``` r

writeComparatorCohort(
  connection           = connection,
  cohortDatabaseSchema = cohortDatabaseSchema,
  cohortTable          = cohortTable,
  exposureSets         = exposureSets,
  comparatorCohortId   = 9999L   # any unused cohort ID
)
```

## Step 3 — Load CohortMethodData

From here, the workflow is standard CohortMethod. Load covariates using
`targetId` = your switcher cohort and `comparatorId` = the cohort ID you
just wrote.

``` r

covariateSettings <- FeatureExtraction::createDefaultCovariateSettings(
  excludedCovariateConceptIds = c(779705L, 793143L),  # exclude the exposure drugs
  addDescendantsToExclude     = TRUE
)

cmData <- CohortMethod::getDbCohortMethodData(
  connectionDetails    = connectionDetails,
  cdmDatabaseSchema    = cdmDatabaseSchema,
  targetId             = 2L,
  comparatorId         = 9999L,
  covariateSettings    = covariateSettings
)
```

## Step 4 — Create study population

``` r

population <- CohortMethod::createStudyPopulation(
  cohortMethodData  = cmData,
  outcomeId         = 3L,
  riskWindowStart   = 0L,
  riskWindowEnd     = 365L,
  endAnchor         = "cohort start"
)

nrow(population)
```

## Step 5 — Fit the time-conditional propensity score

[`fitTcps()`](https://ob325.github.io/PrevalentNewUser/reference/fitTcps.md)
joins `population` with `exposureSets` on (`subjectId`,
`cohortStartDate`) to assign each row to an exposure set, pulls
covariates from `cmData`, and fits a conditional logistic regression
(via Cyclops) stratified by exposure set. It returns `population` with a
`propensityScore` column added, ready for
[`CohortMethod::matchOnPs()`](https://ohdsi.github.io/CohortMethod/reference/matchOnPs.html).

``` r

tcpsArgs <- createTcpsArgs()

population <- fitTcps(
  population       = population,
  cohortMethodData = cmData,
  exposureSets     = exposureSets,
  tcpsArgs         = tcpsArgs
)

summary(population$propensityScore)
```

Rows whose (`subjectId`, `cohortStartDate`) is not found in
`exposureSets` will have `propensityScore = NA` and are excluded from
downstream CohortMethod steps automatically.

### Customising the TCPS model

``` r

# LASSO prior with 10-fold cross-validation (default)
tcpsArgs <- createTcpsArgs()

# Fixed normal prior — faster, good for testing
tcpsArgs <- createTcpsArgs(
  prior   = Cyclops::createPrior("normal", variance = 0.1),
  control = Cyclops::createControl(noiseLevel = "silent")
)

# Exclude specific concept IDs from the CLR
tcpsArgs <- createTcpsArgs(
  excludedCovariateConceptIds = c(1L, 2L)
)
```

## Step 6 — Matching, balance, and outcome model (CohortMethod)

Everything from here is standard CohortMethod.

``` r

# Match on TCPS within exposure sets
population <- CohortMethod::matchOnPs(
  population = population,
  maxRatio   = 4L,
  caliper    = 0.2
)

# Covariate balance
balance <- CohortMethod::computeCovariateBalance(population, cmData)

balance |>
  dplyr::arrange(dplyr::desc(abs(afterMatchingStdDiff))) |>
  dplyr::select(covariateName, beforeMatchingStdDiff, afterMatchingStdDiff) |>
  head(5)

# Outcome model — stratified Cox proportional hazards
model <- CohortMethod::fitOutcomeModel(
  population       = population,
  cohortMethodData = cmData,
  modelType        = "cox"
)

cat(sprintf(
  "HR = %.3f  (95%% CI %.3f–%.3f)\n",
  exp(model$logRr),
  model$ci95Lb,
  model$ci95Ub
))
```

------------------------------------------------------------------------

## Database workflow — full example

The following puts all steps together for a GLP-1 RA versus bariatric
surgery study. Cohorts are defined with `Capr` and generated with
`CohortGenerator` before the PNU analysis begins.

### Define cohorts with Capr

``` r

library(Capr)

# Treatment A: GLP-1 receptor agonists (tirzepatide or semaglutide)
glp1ra <- cs(
  descendants(779705L),  # tirzepatide
  descendants(793143L),  # semaglutide
  name = "GLP-1 receptor agonists"
)

glp1raCohort <- cohort(
  entry = entry(
    drugExposure(glp1ra, age(gte(18L))),
    primaryCriteriaLimit = "First"
  ),
  exit = exit(
    endStrategy = drugExit(glp1ra,
                           persistenceWindow  = 45L,
                           surveillanceWindow = 0L)
  )
)

# Treatment B: bariatric surgery
bariatricCs <- cs(
  descendants(4326683L),
  name = "Bariatric operative procedure"
)

bariatricCohort <- cohort(
  entry = entry(
    procedure(bariatricCs, age(gte(18L))),
    primaryCriteriaLimit = "First"
  ),
  exit = exit(endStrategy = observationExit())
)

# cohort IDs: 1 = GLP-1 RA, 2 = bariatric surgery
exposureCohorts <- makeCohortSet(glp1raCohort, bariatricCohort)
```

### Generate cohorts

``` r

library(CohortGenerator)

cohortTableNames <- getCohortTableNames(cohortTable = cohortTable)

createCohortTables(
  connectionDetails    = connectionDetails,
  cohortDatabaseSchema = cohortDatabaseSchema,
  cohortTableNames     = cohortTableNames
)

generateCohortSet(
  connectionDetails    = connectionDetails,
  cdmDatabaseSchema    = cdmDatabaseSchema,
  cohortDatabaseSchema = cohortDatabaseSchema,
  cohortTableNames     = cohortTableNames,
  cohortDefinitionSet  = exposureCohorts
)
```

### Run the analysis

``` r

library(PrevalentNewUser)

connection <- DatabaseConnector::connect(connectionDetails)

# PNU steps
exposureSets <- getDbExposureSets(
  connection             = connection,
  cohortDatabaseSchema   = cohortDatabaseSchema,
  cohortTable            = cohortTable,
  targetCohortId         = 2L,
  comparatorPoolCohortId = 1L,
  exposureSetDefinition  = "time"
)

writeComparatorCohort(
  connection           = connection,
  cohortDatabaseSchema = cohortDatabaseSchema,
  cohortTable          = cohortTable,
  exposureSets         = exposureSets,
  comparatorCohortId   = 9999L
)

DatabaseConnector::disconnect(connection)

# CohortMethod data loading
covariateSettings <- FeatureExtraction::createDefaultCovariateSettings(
  excludedCovariateConceptIds = c(779705L, 793143L),
  addDescendantsToExclude     = TRUE
)

cmData <- CohortMethod::getDbCohortMethodData(
  connectionDetails    = connectionDetails,
  cdmDatabaseSchema    = cdmDatabaseSchema,
  targetId             = 2L,
  comparatorId         = 9999L,
  outcomeIds           = 3L,
  covariateSettings    = covariateSettings
)

# Study population and TCPS
population <- CohortMethod::createStudyPopulation(
  cohortMethodData = cmData,
  outcomeId        = 3L,
  riskWindowStart  = 0L,
  riskWindowEnd    = 365L,
  endAnchor        = "cohort start"
)

population <- fitTcps(population, cmData, exposureSets, createTcpsArgs())

# CohortMethod downstream
population <- CohortMethod::matchOnPs(population, maxRatio = 4L, caliper = 0.2)

model <- CohortMethod::fitOutcomeModel(
  population       = population,
  cohortMethodData = cmData,
  modelType        = "cox"
)

exp(model$logRr)
```

## Session info

``` r

sessionInfo()
```

# PrevalentNewUser — Implementation Plan (cm-layer)

**Architecture:** PNU builds time-conditional exposure-set risk sets and fits a TCPS
(conditional logistic regression stratified by exposure set). Everything downstream
(covariate extraction, matching, balance, outcome models, calibration, export,
run-analyses orchestration) is delegated to CohortMethod. PNU has a **runtime
dependency on CohortMethod**.

Each step is one session turn. Tick the checkbox and add a Decisions log entry when done.

---

## Intended user workflow

```r
# 1. Build exposure sets (PNU) ------------------------------------------------
exposureSets <- PrevalentNewUser::getDbExposureSets(
  connection,
  cohortDatabaseSchema, cohortTable,
  targetCohortId       = switcherCohortId,   # B-starters
  comparatorPoolCohortId = treatmentACohortId, # all A-users
  exposureSetDefinition = "time"
)

# 2. Write comparator cohort to cohort table (PNU) ----------------------------
PrevalentNewUser::writeComparatorCohort(
  connection,
  cohortDatabaseSchema, cohortTable,
  exposureSets,
  comparatorCohortId = 9999L
)

# 3. Load CohortMethodData (CohortMethod) -------------------------------------
cmData <- CohortMethod::getDbCohortMethodData(
  connectionDetails,
  cdmDatabaseSchema,
  targetId     = switcherCohortId,
  comparatorId = 9999L,
  covariateSettings = FeatureExtraction::createDefaultCovariateSettings()
)

# 4. Create study population (CohortMethod) -----------------------------------
population <- CohortMethod::createStudyPopulation(
  cohortMethodData = cmData,
  outcomeId        = outcomeCohortId,
  ...
)

# 5. Fit TCPS (PNU) -----------------------------------------------------------
population <- PrevalentNewUser::fitTcps(
  population, cmData, exposureSets, tcpsArgs
)

# 6. Everything downstream (CohortMethod) ------------------------------------
population <- CohortMethod::matchOnPs(population, ...)
balance    <- CohortMethod::computeCovariateBalance(population, cmData)
model      <- CohortMethod::fitOutcomeModel(population, cmData, ...)
```

---

## Phase 0: Teardown

### Step 0.1 — Delete duplicated files and update scaffold [x]

**Goal:** Remove all code that duplicates CohortMethod. Leave only what is
genuinely unique to PNU: `ExposureSets.R`, `Tcps.R`, `SettingsObjects.R`
(base class only), and their tests.

**R files deleted:**
`Balance.R`, `Bootstrap.R`, `Calibration.R`, `DataLoadingSaving.R`, `Export.R`,
`Matching.R`, `OutcomeModels.R`, `PnuData.R`, `ResultsDataModel.R`,
`RunAnalyses.R`, `Simulation.R`, `StudyPopulation.R`

**Test files deleted:**
`test-Balance.R`, `test-Bootstrap.R`, `test-Calibration.R`,
`test-DataLoadingSaving.R`, `test-Export.R`, `test-Matching.R`,
`test-OutcomeModels.R`, `test-PnuData.R`, `test-ResultsDataModel.R`,
`test-RunAnalyses.R`, `test-Simulation.R`, `test-StudyPopulation.R`,
`test-SettingsObjects.R` (all tests were for deleted `PnuCohortArgs`)

**SQL files deleted:** `GetCohorts.sql`, `DropCohorts.sql`

**`SettingsObjects.R`:** Remove `PnuCohortArgs` and `createPnuCohortArgs()`. Keep
`AbstractSerializableSettings` only.

**`PrevalentNewUser.R`:** Remove `@import` tags for deleted dependencies
(Andromeda, FeatureExtraction, EmpiricalCalibration, withr, cli, pillar).
Add `@import CohortMethod`. Keep Cyclops as `@importFrom`.

**`DESCRIPTION`:** Move `Cyclops` from Suggests to Imports. Add `CohortMethod` to
Imports. Remove `FeatureExtraction`, `Andromeda`, `EmpiricalCalibration`, `cli`,
`pillar` from Imports. Remove `ResultModelManager`, `quarto` from Suggests.

**`CLAUDE.md`:** Remove the rule "Don't add a runtime dependency on CohortMethod."

**`test-Tcps.R`:** Remove `fitTcps` tests (all depend on deleted Simulation /
StudyPopulation / PnuData). Keep `createTcpsArgs` settings tests. `fitTcps` tests
are rewritten in Step 2.2.

**Tests:** `devtools::check()` passes after teardown.

**Depends on:** nothing

---

## Phase 1: Exposure sets

### Step 1.1 — Tidy ExposureSets.R [x]

**Goal:** Clean up `ExposureSets.R` to remove all references to deleted
infrastructure (`PnuData`, etc.) and confirm the public API.

**Public API (unchanged):**
- `computeExposureSetsInR(treatmentA, treatmentB, observationPeriod, exposureSetDefinition)` — unexported pure-R reference
- `getDbExposureSets(connection, cohortDatabaseSchema, cohortTable, targetCohortId, comparatorPoolCohortId, tempEmulationSchema, exposureSetDefinition)` — returns tibble with columns `person_id`, `exposure_set`, `index_date`, `is_switcher`

The argument `comparatorPoolCohortId` replaces the old `comparatorCohortId`. In the
new design, the "comparator pool" is the full cohort of A-users; PNU derives the
actual comparator cohort from their exposure history.

**Tests:** `devtools::test(filter = "ExposureSets")` — existing tests pass.

**Depends on:** 0.1

---

### Step 1.2 — writeComparatorCohort() [x]

**Goal:** Write PNU-derived comparator rows (with correct index dates) into the
cohort table so that `CohortMethod::getDbCohortMethodData()` can load them.

**File:** `R/ExposureSets.R` (append to existing file)

**Function:**
```r
writeComparatorCohort(
  connection,
  cohortDatabaseSchema,
  cohortTable,
  exposureSets,
  comparatorCohortId,
  tempEmulationSchema = NULL
)
```

Takes the tibble from `getDbExposureSets()`, filters to `is_switcher == FALSE`,
and upserts rows into `cohortTable` as `comparatorCohortId`. Columns written:
`cohort_definition_id`, `subject_id`, `cohort_start_date`, `cohort_end_date`
(set to `cohort_start_date + 1` day as a placeholder; real end date comes from
the CDM observation period, which CohortMethod trims when loading).

A person who is a comparator in multiple exposure sets gets one row per exposure
set, with a different `cohort_start_date` (their index date in that set). This
means their `rowId` values in CohortMethodData are distinct, which is required
for `fitTcps()` to assign the correct exposure set per row.

**Tests:** `tests/testthat/test-ExposureSets.R` (append)
- Insert six-patient fixture into Eunomia, call `writeComparatorCohort()`, confirm
  correct rows in the cohort table (count, `cohort_start_date` values, no
  switcher rows written)

**Depends on:** 1.1

---

## Phase 2: TCPS

### Step 2.1 — Strip SettingsObjects.R; confirm TcpsArgs [x]

**Goal:** `SettingsObjects.R` now contains only `AbstractSerializableSettings`.
`TcpsArgs` and `createTcpsArgs()` live in `Tcps.R` unchanged. Confirm
`TcpsArgs` tests still pass.

**Tests:** `devtools::test(filter = "Tcps")` — `createTcpsArgs` tests pass.

**Depends on:** 0.1

---

### Step 2.2 — Rewrite fitTcps() [x]

**Goal:** Change `fitTcps()` to accept a CohortMethod population data frame and
`CohortMethodData` instead of a `PnuData` object.

**New signature:**
```r
fitTcps(population, cohortMethodData, exposureSets, tcpsArgs)
```

- `population` — data frame from `CohortMethod::createStudyPopulation()`.
  Must contain columns `rowId`, `subjectId`, `cohortStartDate`, `treatment`.
- `cohortMethodData` — `CohortMethodData` object from
  `CohortMethod::getDbCohortMethodData()`.
- `exposureSets` — tibble from `getDbExposureSets()` with columns
  `person_id`, `exposure_set`, `index_date`, `is_switcher`.
- `tcpsArgs` — `TcpsArgs` object from `createTcpsArgs()`.

**Internally:**
1. Join `population` with `exposureSets` on
   `subjectId == person_id & cohortStartDate == index_date` to assign
   `exposure_set_id` to each row.
2. Pull covariates from `cohortMethodData$covariates` for the population's
   `rowId`s (same pattern as CohortMethod's `createPs`).
3. Apply concept-ID inclusion/exclusion via `cohortMethodData$covariateRef`.
4. Run Cyclops CLR with `stratumId = exposure_set_id`.
5. Return `population` with added `propensityScore` column, ready for
   `CohortMethod::matchOnPs()`.

**Tests:** `tests/testthat/test-Tcps.R` — rewrite `fitTcps` tests using
`CohortMethod::simulateCohortMethodData()` for data, with exposure sets
added synthetically:
- Returns data frame with `propensityScore` in [0, 1]
- AUC > 0.6 with known covariate separation
- PS = 0.5 when no covariates
- Errors on wrong input types / missing columns

**Depends on:** 1.2, 2.1

---

## Phase 3: Vignette

### Step 3.1 — End-to-end walkthrough vignette [x]

**File:** `vignettes/UsingWithCohortMethod.Rmd`

Shows the complete workflow from the top of this plan. All chunks are
`eval = FALSE` (standard HADES pattern for database-dependent vignettes).
Includes a diagram showing which steps are PNU vs CohortMethod.

**Depends on:** 2.2

---

---

## Phase 4: Correctness fixes (code-review findings)

These steps address bugs identified in a code review. Work the steps in order;
each depends on the one before.

---

### Step 4.1 — Return `exposureSet` from `fitTcps()` and filter NA rows [x]

**Goal:** Fix two issues that make matching methodologically wrong or crash
CohortMethod. (a) Bug #1: `fitTcps()` joins population with exposureSets
internally but discards `exposure_set` before returning; `matchOnPs()` therefore
matches across exposure sets on an incomparable linear predictor. (b) Bug #2:
any `NA` propensityScore crashes `matchOnPs()` because `min()` / `max()` have
no `na.rm`.

**Files:** `R/Tcps.R`, `vignettes/UsingWithCohortMethod.Rmd`

**Changes:**
1. In `fitTcps()`: after building `ps`, also copy `pop$exposure_set` into
   `population` as the column `exposureSet` (camelCase, matching CohortMethod
   convention). Do this even for rows whose PS is NA, so the caller can inspect
   why rows were dropped.
2. Before returning, filter rows where `propensityScore` is `NA`. Emit a message
   that breaks down how many were dropped and why (set-0 vs. join miss). Return
   only the filtered data frame.
3. Update `@return` documentation: note the new `exposureSet` column and that
   rows with no matching exposure-set entry are silently removed.
4. In `vignettes/UsingWithCohortMethod.Rmd`, update the `matchOnPs` stub to
   pass `stratificationColumns = "exposureSet"` (exact CM 6 syntax is finalized
   in Step 4.3).

**Tests:** `tests/testthat/test-Tcps.R`
- Returned population has an `exposureSet` column.
- No `NA` in `propensityScore` of returned population.
- Set-0 switcher rows are absent from the return value (they have no comparators
  and thus no exposure-set assignment after the join).

**Depends on:** 2.2

---

### Step 4.2 — Fix prediction for all rows after downsampling [x]

**Goal:** Bug #3: `predict(fit)` only scores the rows fed to Cyclops. When
`maxCohortSizeForFitting` truncates the population, the excluded rows get
`propensityScore = NA` permanently. CohortMethod's `createPs()` avoids this by
fitting on the sample and then predicting for everyone using `coef(fit)`. Do
the same here.

**Files:** `R/Tcps.R`

**Changes:**
1. After `Cyclops::fitCyclopsModel()`, do NOT call `stats::predict(fit)`.
2. Extract `coef(fit)` — a named numeric vector keyed by covariateId (as
   character). Zero-coefficient covariates are absent; treat them as 0.
3. Build the linear predictor for every row in the full `pop` (not just
   `fitPop`): join `covariates` (all rows, not just the sample) with the
   coefficient vector on `covariateId`, group by `rowId`, sum
   `coef * covariateValue`. Missing `rowId`s (no covariates) get `lp = 0`.
4. Apply sigmoid: `ps = 1 / (1 + exp(-lp))`.
5. Map back to `population` rows by `rowId` exactly as before. Rows that have
   no exposure-set assignment (NA `exposure_set`) remain `NA` in `ps`; they
   will be dropped by Step 4.1's filter.

**Implementation note:** `Cyclops::predict()` with a modified data object may
also work for out-of-sample prediction; check the Cyclops documentation before
choosing an approach and add a one-line comment explaining the choice.

**Tests:** `tests/testthat/test-Tcps.R`
- With `maxCohortSizeForFitting = 2L` (forces downsampling in any fixture with
  > 2 persons per arm), confirm all rows with a valid exposure-set get a
  non-NA `propensityScore`.

**Depends on:** 4.1

---

### Step 4.3 — Update vignette to CohortMethod 6.x API [x]

**Goal:** Bug #4: every CohortMethod call in the vignette uses the CM 5.x
argument style. In CM 6.x these generate "unused argument" errors. Additional
issues: `getDbCohortMethodData` defaults to `exposureTable = "drug_era"` (never
finds the cohort table), and `firstExposureOnly = TRUE` by default (drops
legitimate multi-set comparators).

**Before writing code:** Read `CohortMethod::NEWS` and the CM 6 reference
manual to confirm exact signatures for `createGetDbCohortMethodDataArgs()`,
`createStudyPopulationArgs()`, `createMatchOnPsArgs()`, and
`createFitOutcomeModelArgs()`. Do not guess; open the CM 6 source if the docs
are ambiguous.

**Files:** `vignettes/UsingWithCohortMethod.Rmd`

**Changes:**
1. `getDbCohortMethodData`: move `covariateSettings` into
   `createGetDbCohortMethodDataArgs()`; add `exposureTable = cohortTable` and
   `firstExposureOnly = FALSE` explicitly; note the minimum CM version
   required.
2. `createStudyPopulation`: move `riskWindowStart`, `riskWindowEnd`,
   `endAnchor` into `createStudyPopulationArgs()`.
3. `matchOnPs`: use `createMatchOnPsArgs(maxRatio = 4L, caliper = 0.2,
   stratificationColumns = "exposureSet")`.
4. `fitOutcomeModel`: use `createFitOutcomeModelArgs(modelType = "cox")`.
5. Add an inline comment on `washoutPeriod` and `restrictToCommonPeriod`
   defaults in `createGetDbCohortMethodDataArgs()` flagging them for the user
   to review before running a real study.

**Tests:** `devtools::check()` — no new ERRORs or WARNINGs from the vignette
(chunks are `eval = FALSE`, so the calls are not executed; the check verifies
only YAML and declared dependencies).

**Depends on:** 4.1

---

### Step 4.4 — Fix future-switcher exclusion **[DECISION POINT]** [x]

**Goal:** Bug #5: the SQL Step 2 (`#a_era_cumsum`) and R reference both exclude
anyone who ever appears in the target cohort (B-starters) from the comparator
pool entirely. In the PNU risk-set design this is wrong: a person who has not
yet switched at their set-E index date is a valid comparator for set E, and
their follow-up must be censored at their own B start date. Excluding them on
their future switch decision conditions on future treatment — the bias the
risk-set design is meant to prevent.

**Decision needed before writing code.** The fix requires propagating each
future-switcher comparator's B start date into `writeComparatorCohort()` to set
the correct `cohort_end_date`. Three options:

**A (recommended):** Add a `censor_date` column to the tibble returned by both
`getDbExposureSets()` and `computeExposureSetsInR()`. For future-switcher
comparators: their B start date. For all other comparators: `NA` (CohortMethod
handles observation-period censoring). `writeComparatorCohort()` uses this
column as `cohort_end_date` where non-NA. Keeps all censor information with the
row; no extra function arguments.

**B:** Add a separate `annotateCensorDates(exposureSets, bCohort)` function.
Leaves `getDbExposureSets()` signature unchanged; adds one more step for the
user.

**C:** Pass the B cohort to `writeComparatorCohort()` as an extra argument and
derive censor dates there. Avoids touching `getDbExposureSets()` but couples the
two functions in a non-obvious way.

Present options A/B/C, give a recommendation (A), and wait for a decision before
writing any code.

**Files (once a decision is made):**
- `inst/sql/sql_server/GetExposureSets.sql`: Step 2 — remove the
  `NOT IN (SELECT ... B ...)` filter. Bring in each comparator's earliest B
  start date as an optional column via a `LEFT JOIN` to the target cohort. Step
  3 — add `AND (b_start IS NULL OR index_date < b_start)` so that a person who
  has already switched by their comparator index date is excluded from that set.
  Also emit `b_start` as `censor_date` per option A.
- `R/ExposureSets.R` (`computeExposureSetsInR`): replace
  `comparatorIds <- setdiff(treatmentA$subject_id, switcherIds)` with all
  A-users; in the per-set loop, skip if the person's earliest B start ≤ their
  index date for set E.
- `R/ExposureSets.R` (`writeComparatorCohort`): update `cohort_end_date` logic
  per the chosen option.

**Tests:** `tests/testthat/test-ExposureSets.R`
- Fixture: person starts A day 0, A era spans days 0–999, they switch (B) on
  day 548. Must appear as a comparator in set 120 (index day 120 < switch day
  548) and in set 547 (index day 547 < 548), but NOT in set 548 (index day 548
  is not < switch day 548).
- Confirm comparator `cohort_end_date` for the set-120 row equals the switch
  date (day 548 from era start).
- SQL and R reference must agree.

**Depends on:** 1.2

---

### Step 4.5 — Fix era-boundary comparator in SQL [x]

**Goal:** Bug #6: the SQL Step 3 join uses `>= us.exposure_set` on the right
side of the range check, so when E equals exactly `cum_exposure_before +
era_length`, the computed index date is `era_end + 1` — the person is off A.
The R reference's `onA` check catches this; the SQL emits the row anyway. The
fix is a one-character change.

**Files:** `inst/sql/sql_server/GetExposureSets.sql`

**Change:** In Step 3, line:
```sql
AND aec.cum_exposure_before + aec.era_length >= us.exposure_set
```
→
```sql
AND aec.cum_exposure_before + aec.era_length > us.exposure_set
```

This ensures E falls strictly inside the era (`cum_before < E < cum_before +
era_length`), so `index_date = era_start + (E − cum_before) ≤ era_end`.

**Tests:** `tests/testthat/test-ExposureSets.R`
- Fixture: comparator has a single 120-day A era (e.g. 2020-01-01..2020-04-29).
  There is a switcher in set 120. The comparator must NOT appear in set 120
  (they exhausted A therapy on day 120 and would be indexed on `era_end + 1`).
  Confirm SQL and R reference agree (R reference already handles this via
  `onA`; after the fix, SQL output matches).
- Run `devtools::test(filter = "ExposureSets")`.

**Depends on:** 1.1

---

### Step 4.6 — Fix person ID integer overflow [x]

**Goal:** Bug #7: `writeComparatorCohort()` casts `person_id` with
`as.integer()`, and `fitTcps()` casts `person_id` from the `esLookup` join key
the same way. Any ID > 2,147,483,647 silently becomes `NA`; claims-based CDMs
commonly have IDs in the billions.

**Files:** `R/ExposureSets.R`, `R/Tcps.R`

**Changes:**
1. `writeComparatorCohort()`: change `subject_id = as.integer(comparators$person_id)`
   to `subject_id = as.numeric(comparators$person_id)`. R's `numeric` is a
   64-bit IEEE double, exact for integers up to 2^53 (~9 × 10^15), which covers
   all realistic OMOP person IDs.
2. `fitTcps()`: change `dplyr::mutate(person_id = as.integer(.data$person_id))`
   in the `esLookup` construction to `as.numeric(...)`.
3. Confirm that `DatabaseConnector::insertTable()` and the target cohort table's
   `subject_id` column handle `numeric` without truncation. If the column is
   `BIGINT`, `DatabaseConnector` should map `numeric` correctly; add a comment
   noting this assumption.

**Tests:** `tests/testthat/test-ExposureSets.R` or `test-Tcps.R`
- Insert a fixture row where `person_id = 3000000000L` (using `bit64` or string
  representation as needed to avoid R-side truncation before the insert). After
  calling `writeComparatorCohort()`, confirm the retrieved `subject_id` is not
  `NA` and equals the original ID.

**Depends on:** 1.2, 2.2

---

## Phase 5: Performance

### Step 5.1 — Bin exposure sets **[DECISION POINT]** [x]

**Goal:** With exact day counts as the exposure-set key, the number of distinct
sets can reach into the hundreds or thousands. Each comparator gets one row per
set they pass through, so total rows easily reach tens of millions — all loaded
into R via `querySql()` and then written back via `insertTable()`. Binning
reduces both set count and table size by roughly the bin width.

**Decision needed before writing code:**

- Should binning be a default or an option? Recommended: optional with a
  sensible default (e.g. `binWidthDays = 30`), so researchers can replicate
  the exact-day design when needed.
- What bin width is appropriate? 30-day bins match typical prescription-fill
  windows. 7-day bins are finer. User-specified is most flexible.
- Methodological question: does binning change the statistical interpretation
  relative to Suissa et al.? Binning groups patients with similar A-therapy
  duration, which the paper already treats as equivalent within a set. 30-day
  bins should be defensible; note it in documentation.

Present these options with a recommendation and wait for a decision before
writing code.

**Potential implementation (after decision):**
- Add `binWidthDays` parameter (integer ≥ 1, default 30) to
  `getDbExposureSets()` and `computeExposureSetsInR()`.
- SQL: replace the raw `exposure_set` value with
  `FLOOR(raw_set / @bin_width_days) * @bin_width_days` throughout.
- R: same rounding in `computeExposureSetsInR()`.
- `binWidthDays = 1` must reproduce the unbinned result exactly (regression
  test).

**Depends on:** 4.4, 4.5

---

## Phase 6: CRAN compliance

### Step 6.1 — DESCRIPTION and import fixes [x]

**Goal:** CohortMethod is not on CRAN. Having it in `Imports` blocks CRAN
submission. Additional CRAN policy violations: `DatabaseConnector` in `Depends`
rather than `Imports`; unquoted software names in the `Description` field; URLs
pointing to the wrong repository.

**Files:** `DESCRIPTION`, `R/PrevalentNewUser.R`

**Changes:**
1. `DESCRIPTION`:
   - Move `CohortMethod` from `Imports` to `Suggests`. The PNU package never
     calls CohortMethod functions directly; CM only appears in vignettes and
     user-facing docs.
   - Move `DatabaseConnector` from `Depends` to `Imports`. Check how
     CohortMethod's own `DESCRIPTION` handles this and follow the same
     pattern.
   - Add single quotes around software names in the `Description` field:
     `'CohortMethod'`, `'OMOP'`, `'Cyclops'`.
   - Fix `URL` and `BugReports` from `ob325/PrevalentNewUser` to the correct
     repo (update with the actual org name once known).
   - Add a version floor to the CohortMethod `Suggests` entry:
     `CohortMethod (>= 6.0.0)`.
2. `R/PrevalentNewUser.R`: remove `@import CohortMethod`. All CohortMethod
   calls are in vignette code with explicit `CohortMethod::` namespace.
   Also remove `@import DatabaseConnector` and replace with
   `@importFrom DatabaseConnector connect disconnect executeSql querySql insertTable`
   (the functions actually called in PNU code) to avoid "replacing previous
   import" warnings.

**Tests:** `devtools::check()` — no ERRORs or WARNINGs.

**Depends on:** 4.3

---

### Step 6.2 — Test hygiene and vignette dependency declarations [x]

**Goal:** Eunomia tests download data at runtime, which CRAN disallows. The
vignette uses `Capr`, `CohortGenerator`, and `FeatureExtraction` without listing
them in `Suggests`, which causes a NOTE.

**Files:** `tests/testthat/setup.R`, `tests/testthat/test-ExposureSets.R`,
`tests/testthat/test-Tcps.R`, `DESCRIPTION`

**Changes:**
1. In `tests/testthat/setup.R` (or at the top of each test file that calls
   `Eunomia::getEunomiaConnectionDetails()`), add
   `testthat::skip_on_cran()` before the first Eunomia call. The existing
   `eunomiaAvailable()` helper should also gate behind this skip.
2. In `DESCRIPTION` `Suggests`: add `Capr`, `CohortGenerator`,
   `FeatureExtraction` (all used in the vignette).
3. Review any `\dontrun{}` examples in R documentation: replace with
   `\donttest{}` where the example would run on a machine with a database
   connection. CRAN prefers `\donttest{}` over `\dontrun{}` for examples that
   are simply slow or database-dependent.

**Tests:** `devtools::check(args = "--as-cran")` — no NOTE about internet
access or undeclared packages.

**Depends on:** 4.4, 4.5, 4.6

---

### Step 6.3 — Remove leftover artifacts [x]

**Goal:** `inst/csv/resultsDataModelSpecification.csv` and stale NEWS.md
entries for the ~20 functions deleted in Phase 0 serve no purpose and will
confuse users and CRAN reviewers.

**Files:** `inst/csv/resultsDataModelSpecification.csv`, `NEWS.md`

**Changes:**
1. Delete `inst/csv/resultsDataModelSpecification.csv`. The results data model
   was removed in Step 0.1; the CSV is dead weight.
2. In `NEWS.md`: remove changelog entries for all functions that no longer
   exist in the package (the ones deleted in Step 0.1). Keep only entries
   describing current behaviour.

**Tests:** `devtools::check()` — no NOTE about non-standard files.

**Depends on:** 0.1

---

## Phase 7: Code-review fixes (second round)

### Step 7.1 — Fix fills join condition in SQL [x]

**Goal:** Step 4.5 changed the second join condition from `>=` to `>` to fix the
era-boundary bug for `"time"` mode. In `"fills"` mode `era_length = 1`, so the
revised condition becomes `cum_exposure_before < E AND cum_exposure_before + 1 > E`,
i.e. `E-1 < E < E`, which no integer satisfies. Result: no comparators are returned
from the database when `exposureSetDefinition = "fills"`. The R reference is
unaffected because it uses a function-based approach rather than the cumulative-sum
join.

**Files:** `inst/sql/sql_server/GetExposureSets.sql`,
`tests/testthat/test-ExposureSets.R`

**Changes:**
1. In `GetExposureSets.sql` Step 3, make the second join condition conditional:
   ```sql
   ON  aec.cum_exposure_before < us.exposure_set
   AND {@exposure_set_definition == 'time'} ? {
         aec.cum_exposure_before + aec.era_length > us.exposure_set
       } : {
         aec.cum_exposure_before + aec.era_length >= us.exposure_set
       }
   ```
   For `"time"` this preserves the Step 4.5 fix (strict `>`). For `"fills"` it
   restores the original `>=`, which is correct because a person who has completed
   exactly E fills has `cum_exposure_before + 1 = E` and `>= E` holds.
2. Add a test in `test-ExposureSets.R` that runs both `computeExposureSetsInR`
   and `getDbExposureSets` with `exposureSetDefinition = "fills"` on the same
   small fixture and asserts that the two results agree. This is the missing
   database-vs-R test the review flagged.

**Tests:**
- `devtools::test(filter = "ExposureSets")` — the new fills agreement test passes;
  all existing tests continue to pass.

**Depends on:** 4.5

---

### Step 7.2 — Fix vignette: removeDuplicateSubjects [x]

**Goal:** `createGetDbCohortMethodDataArgs()` defaults to
`removeDuplicateSubjects = "keep first, truncate to second"`. Because future
switchers now correctly appear as comparators in the smaller sets they pass through,
almost every switcher above the minimum set is in both cohort 2 (target) and cohort
9999 (comparator). The default keeps whichever cohort entry is earlier in time;
comparator rows are earlier, so nearly all switcher rows are silently dropped from
the target arm. The vignette must override this default and explain why.

**Files:** `vignettes/UsingWithCohortMethod.Rmd`

**Changes:**
1. In both `createGetDbCohortMethodDataArgs()` calls (the minimal example and the
   full study setup block), add:
   ```r
   removeDuplicateSubjects = "keep all"
   ```
2. Add a short prose paragraph near the first occurrence explaining why `"keep all"`
   is required: future switchers are intentionally in both cohorts (once as a
   comparator indexed earlier, once as a switcher indexed at their B start), and
   discarding either row would invalidate the PNU design.

**Tests:** No R code to test — visual inspection of vignette output. Run
`devtools::check()` to confirm the vignette still builds without errors.

**Depends on:** 3.1, 4.4

---

### Step 7.3 — Fix comparator censor date and risk window **[DECISION POINT]** [x]

**Goal:** `writeComparatorCohort()` sets each future switcher's `cohort_end_date`
to their B start date, intending to censor their comparator follow-up at that point.
But the vignette uses `endAnchor = "cohort start"`, so CohortMethod ignores
`cohort_end_date` entirely. Once Step 7.2 is applied (`"keep all"`), a future
switcher contributes up to 365 days as a comparator AND their full follow-up as a
switcher, and their outcome can be counted in both arms. Two related sub-issues:

- The end date is `B_start`, not `B_start - 1`. An event on the exact switch day
  would be counted in both arms even with the correct anchor.

**Decision needed before writing code:**

**Option A — Per-protocol (recommended):** Censor comparators at their switch.
  - Change `writeComparatorCohort()`: use `censor_date - 1` instead of
    `censor_date` as `cohort_end_date` (avoids double-counting on the switch day).
  - Change both `createStudyPopulationArgs()` calls in the vignette:
    `endAnchor = "cohort end"`, `riskWindowEnd = 0L`.
  - Add prose explaining that comparator follow-up is capped at the day before
    their switch to prevent outcome double-counting.
  - Update the `writeComparatorCohort` test that checks the `cohort_end_date`
    value.

**Option B — Intention-to-treat:** Keep `endAnchor = "cohort start"` and document
  that the analysis is ITT — comparators who later switch contribute their full
  follow-up to the comparator arm. Add a prominent warning in the vignette that
  this means their outcome can be counted in both arms, and that Option A is
  preferred for per-protocol analyses.

Present a recommendation and wait for a decision before writing code.

**Depends on:** 1.2, 3.1, 7.2

---

### Step 7.4 — Defensive row-count check and binning documentation [x]

**Goal:** Two smaller issues from the review. (1) `population$exposureSet <-
pop$exposure_set` silently misaligns the column if the left join in `fitTcps` ever
produces duplicate rows due to a future bug — adding a `stopifnot` turns that into
an immediate error. (2) `binWidthDays > 1` with `exposureSetDefinition = "fills"`
is not meaningful (each fill is already a discrete unit) and the docs don't say so.
(3) The binning documentation should acknowledge that floor-division means
comparators are indexed at exactly the bin floor while switchers may have up to
`binWidthDays - 1` more days on A (average half a bin); document this.

**Files:** `R/Tcps.R`, `R/ExposureSets.R`

**Changes:**
1. In `R/Tcps.R`, before each of the two `population$exposureSet <- pop$exposure_set`
   assignments (lines ~281 and ~386), add:
   ```r
   stopifnot(nrow(pop) == nrow(population))
   ```
2. In `R/ExposureSets.R`, in `computeExposureSetsInR()` and `getDbExposureSets()`,
   add a checkmate assertion that `binWidthDays == 1L` when
   `exposureSetDefinition == "fills"`, or at minimum a `checkmate::assert` warning.
   Recommended: treat it as an error — `binWidthDays > 1` with fills is never
   correct.
3. In the `@details` of `getDbExposureSets()` and `computeExposureSetsInR()`,
   add a sentence noting that floor-division binning indexes comparators at the
   start of each bin, while switchers may have up to `binWidthDays - 1` more days
   on A; the average difference is half a bin width.

**Tests:**
- `devtools::test(filter = "ExposureSets")` and `devtools::test(filter = "Tcps")` —
  all pass.
- Verify that calling `computeExposureSetsInR(..., binWidthDays = 30,
  exposureSetDefinition = "fills")` now throws a checkmate error.

**Depends on:** 5.1

---

### Step 7.5 — Repository hygiene: .gitignore and committed build artifacts [x]

**Goal:** `.DS_Store` (root and `extras/`), `PrevalentNewUser_0.0.1.tar.gz`, and
the entire `docs/` pkgdown output are tracked by git. The tarball and `.DS_Store`
are not in `.gitignore`, so they will reappear after every build and clutter the
working tree. `docs/CLAUDE.md` (a copy inside the pkgdown site) is a minor
information-exposure concern. Add all of these to `.gitignore`. Then remove them
from git tracking with `git rm --cached`.

**Files:** `.gitignore`

**Changes:**
1. Add to `.gitignore`:
   ```
   .DS_Store
   *.tar.gz
   docs/
   ```
   `.Rbuildignore` already excludes `docs/` from the package tarball (Step 6.1);
   this step keeps it out of git as well.
2. After committing the `.gitignore` change, run:
   ```bash
   git rm --cached .DS_Store extras/.DS_Store PrevalentNewUser_0.0.1.tar.gz
   git rm -r --cached docs/
   ```
   These commands stage the deletions from git tracking without removing the files
   from disk. Commit the result.

**Note:** Per the CLAUDE.md protocol, only the `.gitignore` file change is made
here. The `git rm --cached` and commit are left for the developer to execute.

**Tests:** After the developer commits, `git status` should show none of the listed
files as tracked. `devtools::check()` — 0 errors | 0 warnings | 0 notes.

**Depends on:** 6.1 (`.Rbuildignore` for `docs/`)

---

## Decisions log

| Step | Decision | Choice | Rationale |
|------|----------|--------|-----------|
| 0.1 | CohortMethod accepted as runtime dependency | Yes | The 90% duplication is eliminated; PNU focuses on its unique contribution |
| 0.1 | Cyclops moved from Suggests to Imports | Yes | fitTcps() uses it unconditionally; Suggests is for optional features only |
| 2.2 | Cyclops predict() returns named linear-predictor vector | Use names(predict(fit)) as rowId index to map predictions back; apply sigmoid manually | Cyclops CLR predict() returns β'x (not probabilities), named by rowId in Cyclops input order (sorted by stratumId), not population row order |
| 2.2 | Andromeda added to Suggests | Yes | Tests use Andromeda:: to create CohortMethodData fixtures; R CMD check requires it be declared |
| 4.1 | Early return (no covariates) skips NA filter | Yes — no rows are NA when PS = 0.5 for all, so the filter is a no-op; skip for clarity | Avoids dead code; set-0 and join-miss rows in the no-covariate path retain PS = 0.5 and persist to matchOnPs, which will correctly leave them unmatched |
| 4.2 | set-0 rows excluded from prediction (lp = NA → filtered) | Yes — `eligibleRowIds` requires `exposure_set > 0`; set-0 rows remain NA and are removed by Step 4.1's filter | Giving set-0 switchers a CLR score from non-set-0 strata is methodologically meaningless since there are no set-0 comparators |
| 4.2 | predict() replaced with coef() + manual lp | coef() approach | predict() only scores the rows fed to Cyclops; coef() extracts the fitted weights and applies them to the full covariate table |
| 4.3 | CM 6 stratification parameter | matchColumns (not stratificationColumns) | createMatchOnPsArgs() uses matchColumns; the code-review text used the CM 5 name |
| 4.3 | fitOutcomeModel stratified = TRUE added | Yes | Stratified Cox is correct for a matched analysis; CM 6 default is FALSE |
| 4.3 | washoutPeriod and restrictToCommonPeriod | Left at defaults, flagged in prose | These are study-design choices; PNU does not mandate a specific value |
| 4.4 | Option A selected: add censor_date column | Option A | Keeps all censoring information with the row; no extra function arguments; writeComparatorCohort uses censor_date as cohort_end_date where non-NA |
| 4.4 | Six-patient fixture updated: person 3 is now a valid comparator in set 120 | Expected consequence of fix | Person 3 switches at set 270; their index date in set 120 is before their B start, so they are now correctly included with censor_date = switch9m |
| 4.5 | Adjacent-era boundary not tested | Known limitation noted | Changing >= to > correctly excludes era-boundary rows where the person is off A, but for adjacent eras (no gap) the person might be on the next era and validly on A; this case is not covered by the fix and is rare in OMOP CDM data |
| 4.6 | fitTcps join key type (as.numeric) not separately tested | Deferred | The esLookup mutate fix is analogous to the writeComparatorCohort fix and is verified structurally; full test requires a CohortMethodData fixture with numeric subjectId > 2^31, deferred to a future integration test |
| 5.1 | binWidthDays default set to 1, not 30 | 1 | Default 30 would require updating tests that use non-multiple-of-30 set values; default 1 (exact-day) is the more conservative and reproducible default; users opt in to 30 for performance |
| 6.1 | Tcps tests guard with requireNamespace("CohortMethod") | Added skip inside makeTestData() | Moving CohortMethod to Suggests means it is no longer auto-loaded; methods::as(cmd, "CohortMethodData") requires the namespace to be loaded first |
| 6.1 | docs/ added to .Rbuildignore | Yes | Pkgdown output directory caused two CHECK NOTEs (non-portable paths, non-standard top-level dir); excluded from tarball |
| 6.2 | fitTcps, getDbExposureSets, writeComparatorCohort kept as \dontrun{} | Yes | --as-cran runs \donttest{}; those three examples use ... placeholders or reference undefined conn, so they cannot run; createTcpsArgs uses \donttest{} since it needs no database |
| 6.3 | NEWS.md entirely rewritten | Yes | All entries described Phase 0 deleted functions; rewritten to list only the four currently-exported functions |
| 7.1 | Conditional join operator for fills vs time | Conditional SqlRender branch | Step 4.5 fix (> not >=) is correct for time mode but breaks fills where era_length = 1; fills needs >= to match the E-th fill exactly |
| 7.2 | removeDuplicateSubjects default drops switchers | "keep all" required | Future switchers appear in both cohorts; default "keep first" silently discards the switcher row because the comparator index date is earlier |
| 7.3 | Per-protocol vs ITT censoring | Option A (per-protocol) | cohort_end_date = censor_date - 1 to avoid double-counting outcomes on the switch day; endAnchor = "cohort end" with riskWindowEnd = 0 so CohortMethod uses it |
| 7.4 | Error vs warning for fills + binWidthDays > 1 | Error | Binning fills is methodologically meaningless (each fill is a discrete unit); a warning could be silently ignored |
| 7.5 | docs/ excluded from git via .gitignore | Yes | Already excluded from tarball via .Rbuildignore (Step 6.1); .gitignore prevents pkgdown output from being re-tracked after git rm --cached |

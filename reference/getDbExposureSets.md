# Compute exposure sets on a database server

Executes \`GetExposureSets.sql\` against a database cohort table and
returns the result as a tibble. The output schema matches
\[computeExposureSetsInR()\].

Observation-period eligibility is \*\*not\*\* checked here; that filter
is applied in \[createStudyPopulation()\].

## Usage

``` r
getDbExposureSets(
  connection,
  cohortDatabaseSchema,
  cohortTable,
  targetCohortId,
  comparatorPoolCohortId,
  tempEmulationSchema = NULL,
  exposureSetDefinition = "time",
  binWidthDays = 1L
)
```

## Arguments

- connection:

  A \`DatabaseConnector\` connection object.

- cohortDatabaseSchema:

  Schema name that contains \`cohortTable\`.

- cohortTable:

  Name of the cohort table (without schema prefix).

- targetCohortId:

  (\`integer(1)\`) Cohort ID for treatment B (the switchers / new
  treatment). Aligns with CohortMethod's \`targetId\` convention.

- comparatorPoolCohortId:

  (\`integer(1)\`) Cohort ID for treatment A (the reference treatment
  pool from which comparators are drawn).

- tempEmulationSchema:

  Schema for temp-table emulation on databases that do not support
  native temp tables (e.g. Oracle, BigQuery). Pass \`NULL\` on supported
  databases.

- exposureSetDefinition:

  \`"time"\` (days on A) or \`"fills"\` (A era count). Default:
  \`"time"\`.

- binWidthDays:

  (\`integer(1)\`) Bin width in days (≥ 1). The raw exposure-set value
  is floored to the nearest multiple of this value. \`1\` (the default)
  reproduces the exact-day design. \`30\` reduces the number of distinct
  sets and improves scalability; see \[computeExposureSetsInR()\] for
  details.

## Value

A \[dplyr::tibble()\] with columns \`person_id\` (character),
\`exposure_set\` (integer), \`index_date\` (Date), \`is_switcher\`
(logical), and \`censor_date\` (Date; \`NA\` for switchers and
comparators who never switch to B).

## Details

Observation-period eligibility is \*\*not\*\* checked here; that filter
is applied by \`CohortMethod::createStudyPopulation()\` after the TCPS
step.

When \`binWidthDays \> 1\`, floor-division indexes comparators at
exactly the bin floor, while switchers may have up to \`binWidthDays -
1\` more days on A (average half a bin width). This systematic
difference is small relative to typical bin widths (≤ 15 days with
30-day bins) but should be noted when reporting.

## References

Suissa S, Moodie EE, Dell'Aniello S. Prevalent new-user cohort designs
for comparative drug effect studies by time-conditional propensity
scores. \*Pharmacoepidemiol Drug Saf\* 2017;26(4):459-468.
[doi:10.1002/pds.4117](https://doi.org/10.1002/pds.4117)

## Examples

``` r
if (FALSE) { # \dontrun{
connectionDetails <- DatabaseConnector::createConnectionDetails(
  dbms = "sqlite",
  server = ":memory:"
)
conn <- DatabaseConnector::connect(connectionDetails)
es <- getDbExposureSets(
  connection             = conn,
  cohortDatabaseSchema   = "main",
  cohortTable            = "cohort",
  targetCohortId         = 2L, # B-starters (switchers)
  comparatorPoolCohortId = 1L # A-users (comparator pool)
)
DatabaseConnector::disconnect(conn)
} # }
```

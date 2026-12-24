# Write PNU-derived comparator cohort rows to the cohort table

Inserts one row per comparator-exposure-set pair (from the tibble
returned by \[getDbExposureSets()\]) into the cohort table, tagged with
\`comparatorCohortId\`. After this call,
\`CohortMethod::getDbCohortMethodData()\` can load the target (switcher)
cohort and this comparator cohort together.

A person who is eligible as a comparator in multiple exposure sets
receives one row per set, each with a different \`cohort_start_date\`
(their exposure-set-specific index date). CohortMethod assigns distinct
\`rowId\` values to each row, which \[fitTcps()\] uses to associate each
row with its exposure set.

Any pre-existing rows with \`cohort_definition_id = comparatorCohortId\`
are deleted before the new rows are inserted, so the function is safe to
call repeatedly.

## Usage

``` r
writeComparatorCohort(
  connection,
  cohortDatabaseSchema,
  cohortTable,
  exposureSets,
  comparatorCohortId,
  tempEmulationSchema = NULL
)
```

## Arguments

- connection:

  A \`DatabaseConnector\` connection object.

- cohortDatabaseSchema:

  Schema name that contains \`cohortTable\`.

- cohortTable:

  Name of the cohort table (without schema prefix).

- exposureSets:

  Tibble returned by \[getDbExposureSets()\]. Must contain columns
  \`person_id\`, \`exposure_set\`, \`index_date\`, \`is_switcher\`.

- comparatorCohortId:

  (\`integer(1)\`) Cohort definition ID to assign to the written
  comparator rows. Must not already be in use for another cohort.

- tempEmulationSchema:

  Schema for temp-table emulation. Pass \`NULL\` on databases that
  support native temp tables.

## Value

Invisibly, the number of rows written.

## Details

When \`exposureSets\` contains a \`censor_date\` column (produced by
\[getDbExposureSets()\]), \`cohort_end_date\` is set to \`censor_date -
1\` for rows where it is non-\`NA\` (i.e. the comparator later switched
to B). Using the day \*before\* the switch date truncates the
comparator's follow-up without double-counting an outcome that occurs on
the switch day itself, preventing an immortal-time artefact. For rows
with no \`censor_date\` or where it is \`NA\`, \`cohort_end_date\`
defaults to \`index_date + 36500\` days (~100 years) as an open-ended
placeholder. CohortMethod censors follow-up at the CDM observation
period end date when building the study population, so the placeholder
does not inflate follow-up time.

## References

Suissa S, Moodie EE, Dell'Aniello S. Prevalent new-user cohort designs
for comparative drug effect studies by time-conditional propensity
scores. \*Pharmacoepidemiol Drug Saf\* 2017;26(4):459-468.
[doi:10.1002/pds.4117](https://doi.org/10.1002/pds.4117)

## See also

\[getDbExposureSets()\], \[fitTcps()\]

## Examples

``` r
if (FALSE) { # \dontrun{
exposureSets <- getDbExposureSets(
  connection             = conn,
  cohortDatabaseSchema   = "scratch",
  cohortTable            = "cohort",
  targetCohortId         = 2L,
  comparatorPoolCohortId = 1L
)
writeComparatorCohort(
  connection           = conn,
  cohortDatabaseSchema = "scratch",
  cohortTable          = "cohort",
  exposureSets         = exposureSets,
  comparatorCohortId   = 9999L
)
} # }
```

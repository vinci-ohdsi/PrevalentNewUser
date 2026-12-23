# Package index

## Exposure sets

Build time-conditional exposure-set risk sets from cohorts in the OMOP
CDM, and write the derived comparator cohort back to the cohort table.

- [`getDbExposureSets()`](https://ob325.github.io/PrevalentNewUser/reference/getDbExposureSets.md)
  : Compute exposure sets on a database server
- [`writeComparatorCohort()`](https://ob325.github.io/PrevalentNewUser/reference/writeComparatorCohort.md)
  : Write PNU-derived comparator cohort rows to the cohort table

## Time-conditional propensity score

Fit a conditional logistic regression (CLR) stratified by exposure set
to produce a time-conditional propensity score (TCPS).

- [`createTcpsArgs()`](https://ob325.github.io/PrevalentNewUser/reference/createTcpsArgs.md)
  : Create TCPS fitting arguments
- [`fitTcps()`](https://ob325.github.io/PrevalentNewUser/reference/fitTcps.md)
  : Fit a time-conditional propensity score model

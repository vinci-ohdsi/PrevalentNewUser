# PrevalentNewUser 0.0.1

Initial release implementing the prevalent new-user (PNU) cohort design
(Suissa et al. 2017) for data in the OMOP Common Data Model.
Estimation (matching, balance, outcome models) is delegated to 'CohortMethod'.

## New functions

**Exposure sets**

- `getDbExposureSets()` — compute time-conditional exposure-set risk sets from
  a CDM cohort table; returns a tibble with one row per (person, exposure-set)
  pair for switchers and eligible comparators.
- `writeComparatorCohort()` — insert PNU-derived comparator rows into the cohort
  table so that `CohortMethod::getDbCohortMethodData()` can load them.

**Time-conditional propensity score**

- `createTcpsArgs()` — specify prior, control, and covariate-filter parameters
  for TCPS fitting.
- `fitTcps()` — fit a Cyclops conditional logistic regression stratified by
  exposure set; returns the population data frame with added `propensityScore`
  and `exposureSet` columns, ready for `CohortMethod::matchOnPs()`.

# Changelog

## PrevalentNewUser 0.0.1

Initial release implementing the prevalent new-user (PNU) cohort design
(Suissa et al. 2017) for data in the OMOP Common Data Model. Estimation
(matching, balance, outcome models) is delegated to ‘CohortMethod’.

### New functions

**Exposure sets**

- [`getDbExposureSets()`](https://ob325.github.io/PrevalentNewUser/reference/getDbExposureSets.md)
  — compute time-conditional exposure-set risk sets from a CDM cohort
  table; returns a tibble with one row per (person, exposure-set) pair
  for switchers and eligible comparators.
- [`writeComparatorCohort()`](https://ob325.github.io/PrevalentNewUser/reference/writeComparatorCohort.md)
  — insert PNU-derived comparator rows into the cohort table so that
  [`CohortMethod::getDbCohortMethodData()`](https://ohdsi.github.io/CohortMethod/reference/getDbCohortMethodData.html)
  can load them.

**Time-conditional propensity score**

- [`createTcpsArgs()`](https://ob325.github.io/PrevalentNewUser/reference/createTcpsArgs.md)
  — specify prior, control, and covariate-filter parameters for TCPS
  fitting.
- [`fitTcps()`](https://ob325.github.io/PrevalentNewUser/reference/fitTcps.md)
  — fit a Cyclops conditional logistic regression stratified by exposure
  set; returns the population data frame with added `propensityScore`
  and `exposureSet` columns, ready for
  [`CohortMethod::matchOnPs()`](https://ohdsi.github.io/CohortMethod/reference/matchOnPs.html).

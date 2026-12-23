# Fit a time-conditional propensity score model

Fits a conditional logistic regression (CLR) stratified by exposure set
using Cyclops. The exposure-set membership for each row is derived by
joining \`population\` with \`exposureSets\` on (\`subjectId\`,
\`cohortStartDate\`).

The returned data frame is identical to \`population\` with an added
\`propensityScore\` column (P(treatment = 1 \| covariates) in \\0, 1\\).
It can be passed directly to \`CohortMethod::matchOnPs()\` with
\`stratificationColumns = "exposureSet"\` to enforce within-set
matching.

Rows that cannot be assigned a propensity score (no matching entry in
\`exposureSets\`, exposure set 0, or a degenerate CLR stratum) are
removed from the returned data frame; a message reports how many were
dropped and why.

## Usage

``` r
fitTcps(population, cohortMethodData, exposureSets, tcpsArgs)
```

## Arguments

- population:

  Data frame from \`CohortMethod::createStudyPopulation()\`. Must
  contain columns \`rowId\`, \`subjectId\`, \`cohortStartDate\`,
  \`treatment\`.

- cohortMethodData:

  A \`CohortMethodData\` object from
  \`CohortMethod::getDbCohortMethodData()\`, providing covariates for
  the CLR.

- exposureSets:

  Tibble from \[getDbExposureSets()\] with columns \`person_id\`,
  \`exposure_set\`, \`index_date\`, \`is_switcher\`.

- tcpsArgs:

  A \`TcpsArgs\` object from \[createTcpsArgs()\].

## Value

The input \`population\` with two columns added: \`propensityScore\`
(numeric, in \\0, 1\\) and \`exposureSet\` (integer exposure-set
identifier matching the \`exposure_set\` values in \`exposureSets\`).
Rows for which a propensity score cannot be computed are removed before
returning; a message reports how many rows were dropped and why.

## Details

\*\*No covariates\*\* When the covariate table (after filtering) is
empty, no model is fit; all persons receive \`propensityScore = 0.5\`.

\*\*Default prior\*\* A Laplace (LASSO) prior with 10-fold
cross-validation is used when \`tcpsArgs\$prior\` is \`NULL\`.

## References

Suissa S, Moodie EE, Dell'Aniello S. Prevalent new-user cohort designs
for comparative drug effect studies by time-conditional propensity
scores. \*Pharmacoepidemiol Drug Saf\* 2017;26(4):459-468.
[doi:10.1002/pds.4117](https://doi.org/10.1002/pds.4117)

## See also

\[createTcpsArgs()\], \[getDbExposureSets()\],
\`CohortMethod::matchOnPs()\`

## Examples

``` r
if (FALSE) { # \dontrun{
exposureSets <- getDbExposureSets(...)
writeComparatorCohort(...)
cmData <- CohortMethod::getDbCohortMethodData(...)
population <- CohortMethod::createStudyPopulation(cmData, ...)
population <- fitTcps(population, cmData, exposureSets, createTcpsArgs())
population <- CohortMethod::matchOnPs(population, ...)
} # }
```

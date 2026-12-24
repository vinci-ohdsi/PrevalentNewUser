# PrevalentNewUser: Prevalent New-User Cohort Design for OMOP CDM Data

Implements the prevalent new-user (PNU) cohort design (Suissa et al.
2017 [doi:10.1002/pds.4117](https://doi.org/10.1002/pds.4117) ) for data
in the 'OMOP' Common Data Model. Builds time-conditional exposure-set
risk sets and fits a time-conditional propensity score (TCPS) via
conditional logistic regression. Downstream estimation (matching,
balance, outcome models, export) is delegated to 'CohortMethod'.

## See also

Useful links:

- <https://vinci-ohdsi.github.io/PrevalentNewUser>

- <https://github.com/vinci-ohdsi/PrevalentNewUser>

- Report bugs at
  <https://github.com/vinci-ohdsi/PrevalentNewUser/issues>

## Author

**Maintainer**: William O'Brien <wobrien@its.jnj.com>

Authors:

- William O'Brien <wobrien@its.jnj.com>

- Marc Suchard <msuchard@ucla.edu>

Other contributors:

- Observational Health Data Science and Informatics \[copyright holder\]

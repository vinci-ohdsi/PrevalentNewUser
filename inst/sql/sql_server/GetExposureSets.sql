/*
 * Copyright 2026 Observational Health Data Sciences and Informatics
 *
 * This file is part of PrevalentNewUser
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *     http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

/* Default parameter values */
{DEFAULT @cohort_database_schema = 'main'}
{DEFAULT @cohort_table = 'cohort'}
{DEFAULT @target_cohort_id = 2}
{DEFAULT @comparator_pool_cohort_id = 1}
{DEFAULT @exposure_set_definition = 'time'}
{DEFAULT @bin_width_days = 1}

/*****************************************************************************
 * Step 1 — Switcher rows
 *
 * For each person in the target cohort (treatment B / switchers), compute
 * their prior exposure to treatment A before their B start date.
 *   "time"  → total days on A before B start
 *   "fills" → number of A eras (fills) started before B start
 *****************************************************************************/
DROP TABLE IF EXISTS #switcher_sets;

SELECT
  CAST(b.subject_id AS VARCHAR(30)) AS person_id,
  b.cohort_start_date                AS index_date,
  {@exposure_set_definition == 'time'} ? {
    CAST(
      FLOOR(
        1.0 * COALESCE(SUM(
          DATEDIFF(
            DAY,
            a.cohort_start_date,
            CASE
              WHEN a.cohort_end_date < b.cohort_start_date
                THEN a.cohort_end_date
              ELSE DATEADD(DAY, -1, b.cohort_start_date)
            END
          ) + 1
        ), 0) / @bin_width_days
      ) * @bin_width_days
    AS INT)
  } : {
    CAST(
      FLOOR(1.0 * COALESCE(COUNT(a.cohort_start_date), 0) / @bin_width_days)
      * @bin_width_days
    AS INT)
  } AS exposure_set,
  CAST(1 AS INT) AS is_switcher
INTO #switcher_sets
FROM @cohort_database_schema.@cohort_table b
LEFT JOIN @cohort_database_schema.@cohort_table a
  ON  a.subject_id            = b.subject_id
  AND a.cohort_definition_id  = @comparator_pool_cohort_id
  AND a.cohort_start_date     < b.cohort_start_date
WHERE b.cohort_definition_id = @target_cohort_id
GROUP BY
  b.subject_id,
  b.cohort_start_date;

/*****************************************************************************
 * Step 2 — Treatment-A eras for all A-users, with running exposure totals
 *
 * Include ALL persons in the comparator pool (treatment A), including those
 * who later switch to B. Future switchers are filtered in Step 3 by comparing
 * their candidate index date to their B start date, ensuring we do not
 * condition on the future.
 *
 *   "time"  → cum_exposure_before = total days on A before this era begins
 *             era_length          = days in this era
 *   "fills" → cum_exposure_before = number of A eras started before this era
 *             era_length          = 1  (each era = one fill)
 *****************************************************************************/
DROP TABLE IF EXISTS #a_era_cumsum;

SELECT
  CAST(a.subject_id AS VARCHAR(30)) AS person_id,
  a.cohort_start_date                AS era_start,
  a.cohort_end_date                  AS era_end,
  {@exposure_set_definition == 'time'} ? {
    DATEDIFF(DAY, a.cohort_start_date, a.cohort_end_date) + 1 AS era_length,
    COALESCE(
      SUM(DATEDIFF(DAY, a.cohort_start_date, a.cohort_end_date) + 1)
        OVER (
          PARTITION BY a.subject_id
          ORDER BY a.cohort_start_date
          ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING
        ),
      0
    ) AS cum_exposure_before
  } : {
    1 AS era_length,
    ROW_NUMBER()
      OVER (PARTITION BY a.subject_id ORDER BY a.cohort_start_date) - 1
      AS cum_exposure_before
  }
INTO #a_era_cumsum
FROM @cohort_database_schema.@cohort_table a
WHERE a.cohort_definition_id = @comparator_pool_cohort_id;

/*****************************************************************************
 * Step 3 — Comparator index dates
 *
 * For each unique exposure set E > 0 (from switchers), find every A-user
 * whose cumulative A-exposure reaches E inside one of their A eras.
 * The index date is the day within that era when E is first reached.
 *
 * A person who starts treatment B on or before their candidate index date is
 * excluded from that set (conditioning on future treatment is the bias the
 * PNU design exists to avoid). Their earliest B start date is returned as
 * censor_date to allow downstream follow-up truncation.
 *
 * Join condition: cum_exposure_before < E <= cum_exposure_before + era_length
 *   → the E-th day of A exposure falls within this era
 *
 * Index date:
 *   "time"  → era_start + (E − cum_exposure_before) days
 *   "fills" → era_start  (the start of the E-th fill)
 *****************************************************************************/
DROP TABLE IF EXISTS #comparator_sets;

SELECT
  cs.person_id,
  cs.exposure_set,
  cs.index_date,
  cs.is_switcher,
  cs.censor_date
INTO #comparator_sets
FROM (
  SELECT
    aec.person_id,
    us.exposure_set,
    {@exposure_set_definition == 'time'} ? {
      DATEADD(DAY, us.exposure_set - aec.cum_exposure_before, aec.era_start)
    } : {
      aec.era_start
    } AS index_date,
    CAST(0 AS INT) AS is_switcher,
    b_start.min_b_start AS censor_date
  FROM #a_era_cumsum aec
  INNER JOIN (
    SELECT DISTINCT exposure_set
    FROM #switcher_sets
    WHERE exposure_set > 0
  ) us
    ON  aec.cum_exposure_before < us.exposure_set
    AND {@exposure_set_definition == 'time'} ? {
          aec.cum_exposure_before + aec.era_length >  us.exposure_set
        } : {
          aec.cum_exposure_before + aec.era_length >= us.exposure_set
        }
  LEFT JOIN (
    SELECT
      CAST(subject_id AS VARCHAR(30)) AS person_id,
      MIN(cohort_start_date)          AS min_b_start
    FROM @cohort_database_schema.@cohort_table
    WHERE cohort_definition_id = @target_cohort_id
    GROUP BY subject_id
  ) b_start
    ON b_start.person_id = aec.person_id
) cs
WHERE cs.censor_date IS NULL
   OR cs.index_date < cs.censor_date;

/*****************************************************************************
 * Step 4 — Final output table
 *****************************************************************************/
DROP TABLE IF EXISTS #exposure_sets;

SELECT person_id, exposure_set, index_date, is_switcher,
       CAST(NULL AS DATE) AS censor_date
INTO #exposure_sets
FROM #switcher_sets

UNION ALL

SELECT person_id, exposure_set, index_date, is_switcher, censor_date
FROM #comparator_sets;

/*****************************************************************************
 * Step 5 — Drop intermediate temp tables
 *****************************************************************************/
DROP TABLE IF EXISTS #switcher_sets;
DROP TABLE IF EXISTS #a_era_cumsum;
DROP TABLE IF EXISTS #comparator_sets;

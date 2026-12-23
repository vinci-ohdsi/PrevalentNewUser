# AI Lessons Learned

A running log of cases where the AI made a wrong assumption, the human caught it,
and the correction led to a substantive improvement in the codebase or manuscript.
Each entry records what was assumed, why, how the error surfaced, and what changed.

---

## 2026-10-29: Set-0 Equivalence to ACNU Was Not a Real Property of the Package

### What was assumed

The implementation plan (CLAUDE.md and `extras/ImplementationPlan.md`) stated that
a PNU analysis restricted to exposure set 0 is equivalent to an active-comparator
new-user (ACNU) analysis and should reproduce CohortMethod results under identical
settings. This claim was carried forward into the manuscript as Background section 2.3
("Set-0 Equivalence to the ACNU Design") and into the validation section as
Experiment 1, which described running PrevalentNewUser in set-0 mode and comparing
output to CohortMethod.

### Why the assumption was made

The claim originated in the initial design specification and was never challenged
during the implementation phases. It has surface plausibility: if switchers in set 0
have no prior A exposure, they look structurally similar to the "new users of B" in
an ACNU study. The AI accepted this framing from the plan without checking whether
the comparator side of the analysis was also handled. The Background section that
was written to explain the equivalence even added what seemed like a rigorous
argument: set-0 comparators are indexed at day 0 of A (their A start date), so both
groups are treatment-naive, and the conditional logistic regression with a single
stratum collapses to ordinary logistic regression.

### How the error surfaced

The human asked a direct clarifying question: "In ACNU we'd have new users of A and
new users of B. But in PNU set 0, people only use A." This forced a closer reading
of the actual code. The comparator-generation loop in `computeExposureSetsInR()`
explicitly skips set 0 (`uniqueSets <- sort(unique(...[... > 0L]))`), and the
underlying helper `.findDateForDaysOnA()` returns `NA` immediately when called with
`targetDays == 0`. There was a comment in the code saying set-0 comparators were
"deferred to calendar matching in `createStudyPopulation()`," but `StudyPopulation.R`
contains no such logic. The deferred implementation had never been built.

The deeper reason for the gap is conceptual: in the PNU design, comparator index
dates are derived from each person's A treatment history (the calendar date when
they accumulated E days or fills on A). For E = 0 there is no A history to index
on. Set-0 patients who start B without any prior A are outside the design's intended
population, which assumes everyone starts on A before being eligible to switch.
Set 0 is therefore structurally empty on the comparator side, not a special case
that collapses to ACNU.

### What changed

Seven files were corrected:

- `R/ExposureSets.R`: the misleading comment "set 0 comparators require calendar
  matching" was replaced with an explanation of why set 0 has no comparators.
- `tests/testthat/test-ExposureSets.R`: the block comment and two inline comments
  that framed the set-0 tests as ACNU-equivalence tests were rewritten. The test
  logic itself was correct; only its framing was wrong.
- `CLAUDE.md`: removed the "Set 0 equivalence" row from the terms table and the
  sentence describing CohortMethod as a reference implementation for tests.
- `extras/ImplementationPlan.md`: Step 2.3 goal rewritten; two decisions-log entries
  corrected.
- `extras/manuscript/manuscript.qmd` (four locations): the Abstract, Background 2.3,
  and Validation Experiment 1 were all revised. Background 2.3 became "Relationship
  to the Active-Comparator New-User Design," correctly describing the two designs as
  complementary rather than nested. Validation Experiment 1 became a null-recovery
  simulation (true HR = 1.0, no confounding), which is a genuine internal consistency
  check that the package can actually perform.

### The broader lesson

Plausible-sounding design claims in specification documents can persist through an
entire implementation without being tested if no step explicitly tries to run the
scenario end to end. The AI propagated the claim through code comments, test
framing, and manuscript prose without ever asking: does the comparator side of this
analysis actually work? A single pointed question from the human -- "but where do
the comparators come from?" -- was enough to unravel several layers of accumulated
incorrect framing. The fix required changes in six files across the codebase and
manuscript.

The lesson is not that specification documents should be distrusted, but that any
claim described as a validation target deserves an explicit attempt to run it. If the
scenario cannot be executed, that is the first signal that something is wrong with
the claim itself.

---

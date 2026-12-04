# Unresolved failures on candidate

The failures from [failures.md](failures.md) that are still open: not fixed on `candidate-1.5.4`, `gcp-bug-fixes`,
`treatment-optimization-bug-fixes` or `mtp-bug-fixes`. Four bugs are open, with 7 failing tests. One more known bug is
left as is on purpose and has no test.

Checked on 2026-11-02, by reading the code on the branches and running the tests:

| Branch | Commit | What was run |
|---|---|---|
| `candidate-1.5.4` | `2e8a7719` | Code only (the branches below are built on it) |
| `gcp-bug-fixes` | `07101331` | Unit tier. Its GCP regression tests passed 21 of 21 on 2026-10-29 at this commit. |
| `treatment-optimization-bug-fixes` | `137ff8c1` | Unit and parsing tiers; NCP and Design Optimization regression tests |
| `mtp-bug-fixes` | `ffb1b026` plus uncommitted B5 fix | MTP unit, parsing and regression tests; unit and parsing tiers and NCP regression tests for B4 |

JMP, Tracking and Verification regression tests were not rerun for this list.

**Summary**

| Bug | Tool | Failing tests | Where it acts | Size of fix | Status |
|---|---|---|---|---|---|
| [B3](#b3-a-shared-electromechanical-delay-does-not-work-with-per-muscle-emg) | MTP | 1 | Optimization | Small; dev has it | Ready to port |
| [B30](#b30-absolute-metabolic-goals-see-the-metabolic-cost-in-gpops-iis-scaled-time) | Design Optimization | 1 | Optimization | Small; a few files | Open |
| [B31](#b31-grouped-activation-similarity-crashes-when-the-first-group-has-one-muscle) | MTP | 2 | Optimization | Small; two lines | Open |

---

## Open bugs

### B3. A shared electromechanical delay does not work with per-muscle EMG

- **Test:** `MuscleModelTest/commonDelayShiftsEmgLater`
- **What happens:** with one delay for all muscles, the EMG is not shifted correctly when each muscle has its own
  EMG spline, which is the form MTP's parser builds.
- **Why:** `calcEmgDataWithCommonTimeDelay.m` (`src/MuscleTendonPersonalization/Modeling/`) evaluates one spline per
  trial, `ppval(interpTime - timeDelay, emgSplines{trial})`. `makeEmgSplines` builds one spline per trial and muscle.
- **Who it affects:** runs with a shared delay. MTP on candidate always uses per-muscle delays, so the tool does not
  reach this on candidate; it matters once the shared delay is used.
- **Fix:** bring `matlab-gui-dev`'s version over, which loops over the muscles:
  ```matlab
  for muscle = 1:size(emgSplines, 2)
      emg(trial, muscle, :) = ppval(interpTime - timeDelay, ...
          emgSplines{trial, muscle})';
  end
  ```
- **On `matlab-gui-dev`:** fixed.

### B30. Absolute metabolic goals see the metabolic cost in GPOPS-II's scaled time

- **Test:** `DesignOptimizationMetabolicRegressionTest/higherGoalRaisesTheMetabolicCost(goal=absolute)`
- **What happens:** an absolute metabolic goal aims at a target off by a factor of 1 / (maxTime − minTime). In the
  synergy tutorial problem (final time range up to 0.36 s) the term sees 2384 where the metabolic cost per unit time
  is 858. Targets of 600 and 1200 both pull the cost down: the runs end at 564 and 540.
- **Why:** GPOPS-II solves in scaled time, so the integral the endpoint function reads
  (`setup.phase.integral(end - counter)` in `computeGpopsEndpointFunction.m`, line 57) is the energy divided by
  (maxTime − minTime): 739 instead of 266 J here. `calcAbsoluteMetabolicCostPerTimeGoalDiscrete` divides that by the
  real final time as if it were the energy. Relative goals are not affected, because they divide by the initial
  guess's integral, which is scaled the same way.
- **Fix:** multiply by (maxTime − minTime) where the endpoint function reads the integral, and where the initial
  guess's integral is stored (`computeCollocationPointTimes`, `convertToGpopsInputs`), so the relative goals stay
  consistent.
- **Check while fixing:** `calcAbsoluteMetabolicCostPerDistanceGoalDiscrete` has the same scale. The braking and
  propulsive impulse goals read their integrals the same way and probably need the same correction (not checked: the
  fixtures have no contact surfaces).
- **On `matlab-gui-dev`:** the same line is still there.
- **Note:** only `treatment-optimization-bug-fixes` has B26's fix. Without it, the absolute goals have no effect at
  all, and `lowerGoalLowersTheMetabolicCost(goal=absolute)` fails too.

### B31. Grouped activation similarity crashes when the first group has one muscle

- **Tests:** `MtpCostTermsTest/groupedActivationAllowsOneMuscleGroupFirst`, `MtpTermSmokeTest/termGivesOneFiniteCost(type=grouped_activation_similarity)`
- **What happens:** MTP stops with "Unable to perform assignment ..." when the first of the
  `<activation_muscle_groups>` has one muscle and a later one has more (the tutorial's group list does).
- **Why:** `calcActivationSimilarityCost.m` (`src/MuscleTendonPersonalization/Optimization/CostTerms/`) does not
  preallocate `activationShapeDeviation`, so the first group's one-muscle block creates it frames-by-1.
- **Fix:** preallocate both deviation arrays before the loop (see `docs/failures.md`). The same pattern is in
  `calcNormalizedFiberLengthGroupedSimilarityCost`.
- **On `matlab-gui-dev`:** the same code.

---

## Left as is

**B29. Metabolic cost goals fail to set up unless the initial guess was solved on the same grid.** No test. Decided
on 2026-10-30: the initial guess for a metabolic goal is in practice a previous run's output on the same grid, so the
case is not expected to come up. If it does, the error is `Unrecognized field name "initialMetabolicCost"`, which
does not name the cause. An `assert` with a clear message in `checkInitialGuess` would be the cheap improvement.

**B10. Passive moment tracking only works for 101-frame trials.** No test (removed). Decided on 2026-11-12: MTLI
works with 101 points per trial by design, so this is a limit of the current version, not a bug.
`calcPassiveMomentTrackingCost.m` builds its masks with `repmat(~columnsWithAllZeros, 1, 1, 101)`. Since 2026-11-30
the term stops with a clear error ("The passive_joint_moment cost term needs passive trials with 101 time points
...") instead of crashing with fewer points or silently tracking only the first 101 with more. If MTLI is extended
to other trial lengths, use `size(experimentalData.passiveData.inverseDynamicsMoments, 3)` in place of 101 and
remove the check.

---

## Test suite issues

Found on 2026-12-02 and 2026-12-03 while checking the OpenSim 4.6 support (`05e5136b`, `ae278275`, cherry-picked
onto `candidate-1.5.4` at `21f36115`) on OpenSim 4.5.0, 4.5.2 and 4.6. These are problems with the tests, not with
nmsm-core, and nothing has been changed for them.

**`JmpFixtureTest/markerFileWasGeneratedFromTruthModel` errors on OpenSim 4.5.2 and 4.6.** Its helper
`computeMarkerErrors` calls `InverseKinematicsSolver.computeCurrentMarkerError(int)`, which 4.5.0 has but 4.5.2
and 4.6 do not (4.5.1 not checked). They only have `computeCurrentMarkerError(String)` and
`computeCurrentMarkerErrors(SimTKArrayDouble)`. The test stops with "No method 'computeCurrentMarkerError' with
matching signature found" before it checks anything. With the 4.6 support, nmsm-core only uses
`computeCurrentMarkerErrors`. `candidate-1.5.4` without it still calls the by-index method in
`reportDistanceErrorByMarker.m` (line 45), so JMP's marker error report should fail the same way on 4.5.2 and 4.6
(not run). That is an nmsm-core issue, which `05e5136b` fixes. To fix the test, read all the errors at once with
`computeCurrentMarkerErrors`, which every one of these versions has.

**GCP's `tutorial` and `neighbor` nominal comparisons are off by up to about 2e-7 relative.**
`GroundContactPersonalizationRegressionTest/matchesNominalResult(nominalRun=tutorial)` and
`(nominalRun=neighbor)`:

- *Size:* the spring constants differ from the nominal by up to 6.7e-4 N/m (2.5e-7 relative, against a tolerance of
  1e-9). The tutorial's optimized ground reactions differ by about 3e-6 N, against a tolerance of 1e-6 N.
- *Same in every run:* all seven runs gave the same values to 15 digits. That includes `candidate-1.5.4` on 4.5.0 and
  the 4.6 support on 4.5.0, 4.5.2 and 4.6, with single- and 20-thread point kinematics. So the OpenSim version does
  not change the result, and GCP still repeats exactly on the machine that ran them.
- *Why only these two cases:* the other four converge to their known truth, which hides a difference this small.
  `tutorial` (5 iterations) and `neighbor` stop before converging, so tiny rounding differences carry through to
  the result.
- *Cause, not looked into:* the nominal files were made on 2026-10-29 from `gcp-bug-fixes` at `07101331`. Either
  the code changed since then, or the machine or MATLAB differs. Running these tests at `07101331` on the same
  machine would tell: if they match the nominal, the code changed.

---

## Open questions

These are not test failures, but they are unresolved on all of these branches. The first one comes from reading the
code and has not been run.

- **MTP's fiber length limits are only set with synergy extrapolation.** `MuscleTendonPersonalization.m` (lines 60 to
  63) copies `maxNormalizedMuscleFiberLength` and `minNormalizedMuscleFiberLength` into `taskParams` only in the
  synergy extrapolation branch, but `calcMtpCost` uses them in both. With synergy extrapolation off, enabling either
  term should crash with `Unrecognized field name`. `MtpTermSmokeTest` runs with it on, so it does not catch this.
- **Which muscles count as crossing a coordinate.** `getMusclesFromCoordinates` keeps a muscle if one of its path points
  is on a body that the listed coordinate moves, not if it spans that joint. In the MTP fixture, `<coordinate_list>` of
  `ankle_angle_r` alone gives no muscles, and `knee_angle_r` includes `soleus_r` and `tibant_r` but not `gasmed_r`.
- **Metabolic and angular momentum flags are Windows-only.** In `parseTreatmentOptimizationInputs.m`,
  `calculateMetabolicCost`, `calculateAngularMomentum` and the impulse flags are only set inside
  `if isequal(mexext, 'mexw64')`. On macOS and Linux those terms never get their values computed.
- **GCP needs `nmsm-core` in its install path.** `copyMexFunction` in `prepareGroundContactPersonalizationInputs.m`
  finds the MEX folder by looking for a path component containing `nmsm-core`. In a folder named anything else, GCP
  fails with "Array indices must be positive integers or logical values." Found on 2026-11-02 by running the tests
  on a copy in a differently named folder.
- **`<is_enabled>` is not read for `<RCNLParameterTerm>`.** Every parameter term is a design variable.
- **Model functions and parameters** (`<model_functions>`, `<RCNLParameterTermSet>`) are to be reviewed by the team,
  along with `calcGoalBeltSpeedDiscrete`, which is not in the cost term registry.

---

## Resolved, for reference

These fixes are on the branches below. `gcp-bug-fixes`, `treatment-optimization-bug-fixes` and `mtp-bug-fixes` are not merged into
`candidate-1.5.4` or each other, so until they are, each branch still fails the others' tests. For example,
`gcp-bug-fixes` fails the Design Optimization tests, and `treatment-optimization-bug-fixes` fails B14 and B18.

| Branch | Bugs |
|---|---|
| `candidate-1.5.4` | B1, B2, B6, B7, B8, B9, B11, B13, B15, B16, B23, B24; B12 (`4a97e538`, 2026-11-12) |
| `gcp-bug-fixes` | B14, B17, B18, B27 |
| `treatment-optimization-bug-fixes` | B19, B20, B21, B22, B25, B26, B28 |
| `mtp-bug-fixes` | B4, and B5 (uncommitted) |

Also resolved: **NCP's grouped terms indexed by model position** (an open question here until 2026-11-16).
`calcGroupedActivationCost` and `calcGroupedNormalizedFiberLengthCost` index NCP's activations, which are in synergy
group order, with the `params` groups. Since `e783ae3a` (2026-11-16) the parser passes NCP's muscle names to
`groupNamesToGroups`, so the groups are NCP columns, and a grouped muscle that NCP does not model is an error. No
test covers a case where the two orders differ (for example NCP on the left leg only).

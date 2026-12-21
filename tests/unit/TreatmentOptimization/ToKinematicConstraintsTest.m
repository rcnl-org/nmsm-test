% Tests of how Treatment Optimization enforces the model's kinematic
% constraints (src/TreatmentOptimization: makeKinematicConstraints,
% evaluateCouplerFunction, applyCoordinateCouplers, foldCoupledLoads):
%   - a clamped coordinate's range is read so the position bounds can be
%     limited to it;
%   - each CoordinateCouplerConstraint sets its dependent coordinate from
%     the independent one, f(q) times the scale factor, with velocity,
%     acceleration and jerk by the chain rule;
%   - the dependent coordinate's load is moved onto the independent one,
%     tau_i + f'(q_i) tau_d, as the constraint's Lagrange multiplier does.
%
% The model is the torque kicking model (tests/data/to/torque). Its two
% couplers set knee_angle_r_beta = knee_angle_r and knee_angle_l_beta =
% knee_angle_l (LinearFunction, slope 1, intercept 0, scale factor 1), and
% the knees are clamped to [0, 2.0944] rad (120 degrees). Some tests
% change the right coupler to a curved SimmSpline with scale factor 1.5,
% so the non-linear path is used.
%
% Expected values come from OpenSim itself (the coupler function's value
% and derivatives, and the constraint Jacobian G), from finite
% differences, or by hand.
%
% Only on branches that enforce kinematic constraints (see
% assumeKinematicConstraintsSupported); elsewhere reported as not run.

classdef (TestTags = {'Unit'}) ToKinematicConstraintsTest < ...
        matlab.unittest.TestCase

    properties
        modelFile
    end

    methods (TestClassSetup)
        function findModel(testCase)
            assumeKinematicConstraintsSupported(testCase);
            testCase.modelFile = testDataPath("to", "torque", ...
                "KickingModel.osim");
        end
    end

    methods (Test)
        % ---- coupler functions ------------------------------------------

        function linearCouplerIsCopiedExactly(testCase)
            % knee_angle_l_beta = 1 * knee_angle_l + 0.
            couplers = makeConstraints(testCase).coordinateCouplers;
            left = findCoupler(couplers, "knee_angle_l_beta");
            q = linspace(-0.5, 2.5, 7)';
            testCase.verifyEqual(evaluateCouplerFunction(left, q, 0), q, ...
                "AbsTol", 1e-15);
            testCase.verifyEqual(evaluateCouplerFunction(left, q, 1), ...
                ones(size(q)), "AbsTol", 1e-15);
            testCase.verifyEqual(evaluateCouplerFunction(left, q, 2), ...
                zeros(size(q)), "AbsTol", 1e-15);
        end

        function scaleFactorMultipliesTheFunction(testCase)
            % scale_factor 2 on the left coupler: beta = 2 * knee.
            model = loadModel(testCase);
            setScaleFactor(model, "patellofemoral_knee_angle_l_con", 2);
            couplers = makeConstraints(testCase, model).coordinateCouplers;
            left = findCoupler(couplers, "knee_angle_l_beta");
            testCase.verifyEqual(evaluateCouplerFunction(left, [0; 0.5; 1], ...
                0), [0; 1; 2], "AbsTol", 1e-15);
            testCase.verifyEqual(evaluateCouplerFunction(left, 0.7, 1), 2, ...
                "AbsTol", 1e-15);
        end

        function splineCouplerMatchesOpenSim(testCase)
            % A SimmSpline is fit by a polynomial (degree up to 9, to 1e-5
            % of its largest value) over the knee's reachable range, here
            % its clamped range [0, 2.0944]. The fit errors measured on
            % this spline are 5e-6 (value), 2e-4 (slope) and 2e-3
            % (curvature, which reaches 0.36); the tolerances allow a few
            % times that.
            [model, osimFunction] = useSplineCoupler(testCase);
            right = findCoupler(makeConstraints(testCase, model) ...
                .coordinateCouplers, "knee_angle_r_beta");
            q = linspace(0, 2.0944, 200)';
            [value, slope, curvature] = openSimFunction(osimFunction, q);
            testCase.verifyEqual(evaluateCouplerFunction(right, q, 0), ...
                1.5 * value, "AbsTol", 2e-5);
            testCase.verifyEqual(evaluateCouplerFunction(right, q, 1), ...
                1.5 * slope, "AbsTol", 1e-3);
            testCase.verifyEqual(evaluateCouplerFunction(right, q, 2), ...
                1.5 * curvature, "AbsTol", 1e-2);
        end

        % ---- tracked data -------------------------------------------------

        function trackedAnglesFollowTheCoupler(testCase)
            % The tracked and initial guess beta angles are replaced by
            % 1.5 f(knee); the knee itself is unchanged.
            [model, osimFunction] = useSplineCoupler(testCase);
            [inputs, knee] = makeInputs(model);
            result = makeKinematicConstraints(inputs);
            value = openSimFunction(osimFunction, knee);
            testCase.verifyEqual(result.experimentalJointAngles(:, 2), ...
                1.5 * value, "AbsTol", 2e-5);
            testCase.verifyEqual(result.initialJointAngles(:, 2), ...
                1.5 * value, "AbsTol", 2e-5);
            testCase.verifyEqual(result.experimentalJointAngles(:, 1), knee);
        end

        function trackedLoadsMoveToTheIndependentCoordinate(testCase)
            % knee load + 1.5 f'(knee) * beta load; beta load becomes 0.
            % The left coupler is 1:1, so its knee gets the beta load.
            % The fitted slope is within 2e-4 of OpenSim's, times 1.5 and
            % beta loads up to 3: at most 9e-4 off.
            [model, osimFunction] = useSplineCoupler(testCase);
            inputs = makeInputs(model);
            result = makeKinematicConstraints(inputs);
            moments = inputs.experimentalJointMoments;
            [~, slope] = openSimFunction(osimFunction, ...
                inputs.experimentalJointAngles(:, 1));
            testCase.verifyEqual(result.experimentalJointMoments(:, 1), ...
                moments(:, 1) + 1.5 * slope .* moments(:, 2), ...
                "AbsTol", 2e-3);
            testCase.verifyEqual(result.experimentalJointMoments(:, 4), ...
                moments(:, 4) + moments(:, 5), "AbsTol", 1e-12);
            testCase.verifyEqual(result.experimentalJointMoments(:, [2 5]), ...
                zeros(size(moments, 1), 2));
            testCase.verifyEqual(result.experimentalJointMoments(:, 3), ...
                moments(:, 3), "Other loads are unchanged.");
        end

        % ---- every evaluation ---------------------------------------------

        function linearCouplerCopiesEveryDerivative(testCase)
            % beta = 2 knee: its velocity, acceleration and jerk are twice
            % the knee's, by hand.
            model = loadModel(testCase);
            setScaleFactor(model, "patellofemoral_knee_angle_r_con", 2);
            inputs = makeConstraints(testCase, model);
            values = kneeMotion((0 : 0.01 : 1)', 5);
            values = applyCoordinateCouplers(values, inputs);
            for field = ["positions", "velocities", "accelerations", "jerks"]
                testCase.verifyEqual(values.(field)(:, 2), ...
                    2 * values.(field)(:, 1), "AbsTol", 1e-12, field);
            end
        end

        function curvedCouplerDerivativesMatchFiniteDifferences(testCase)
            % The coupled velocity, acceleration and jerk are compared with
            % central differences (step 1e-5 s) of the coupled position,
            % velocity and acceleration. The difference error is about
            % step^2 times the next derivative; measured at most 2e-7
            % (jerk, which reaches about 150).
            model = useSplineCoupler(testCase);
            inputs = makeConstraints(testCase, model);
            step = 1e-5;
            values = applyCoordinateCouplers(kneeMotion((0 : step : 1)', ...
                5), inputs);
            inner = 3 : size(values.positions, 1) - 2;
            pairs = ["positions", "velocities"; "velocities", ...
                "accelerations"; "accelerations", "jerks"];
            for k = 1 : 3
                difference = gradient(values.(pairs(k, 1))(:, 2), step);
                testCase.verifyEqual(values.(pairs(k, 2))(inner, 2), ...
                    difference(inner), "AbsTol", 1e-5, pairs(k, 2));
            end
        end

        function loadFoldMatchesOpenSimConstraintJacobian(testCase)
            % For a coupler, OpenSim's constraint row is G_i u_i + G_d u_d
            % = 0, so the multiplier that removes the dependent load puts
            % -G_i / G_d times it on the independent coordinate. Checked
            % at knee 1.1 rad (curved coupler) and 0.4 rad (1:1 coupler).
            [model, osimFunction] = useSplineCoupler(testCase);
            inputs = makeConstraints(testCase, model);
            state = model.initSystem();
            coordinates = model.getCoordinateSet();
            coordinates.get("knee_angle_r").setValue(state, 1.1, false);
            coordinates.get("knee_angle_r_beta").setValue(state, 1.5 * ...
                openSimFunction(osimFunction, 1.1), false);
            coordinates.get("knee_angle_l").setValue(state, 0.4, false);
            coordinates.get("knee_angle_l_beta").setValue(state, 0.4, false);
            model.realizePosition(state);
            matrix = org.opensim.modeling.Matrix();
            model.getMatterSubsystem().calcG(state, matrix);
            G = toArray(matrix);
            sides = ["r", 1.1, 1e-3; "l", 0.4, 1e-12];
            for k = 1 : 2
                side = sides(k, 1);
                independent = speedIndex(model, state, "knee_angle_" + side);
                dependent = speedIndex(model, state, "knee_angle_" + side + ...
                    "_beta");
                row = find(G(:, dependent) ~= 0 & G(:, independent) ~= 0);
                ratio = -G(row, independent) / G(row, dependent);
                coupler = findCoupler(inputs.coordinateCouplers, ...
                    "knee_angle_" + side + "_beta");
                coupler.independentIndex = 1;
                coupler.independentLoadIndex = 1;
                coupler.dependentLoadIndex = 2;
                folded = foldCoupledLoads([10, 3], {coupler}, ...
                    [double(sides(k, 2)), 0]);
                testCase.verifyEqual(folded, [10 + 3 * ratio, 0], ...
                    "AbsTol", double(sides(k, 3)), "knee_angle_" + side);
            end
        end

        function coupledCoordinateCannotBeASurrogateCoordinate(testCase)
            % OpenSim's moment arms about knee_angle_l (computeMomentArm,
            % so MuscleAnalysis) already include the coupled beta motion,
            % and those about knee_angle_l_beta repeat them: a surrogate
            % fit over both is inconsistent and would count the muscle
            % moment twice, so the setting is rejected.
            inputs = makeInputs(loadModel(testCase));
            inputs.surrogateModelCoordinateNames = ["knee_angle_l_beta", ...
                "knee_angle_l"];
            testCase.verifyError(@() makeKinematicConstraints(inputs), ...
                "KinematicConstraints:DependentIsSurrogateCoordinate");
        end

        function couplerMomentArmsIncludeTheCoupledMotion(testCase)
            % The reason for the error above, checked on the model: for
            % the knee extensors, OpenSim's moment arm about knee_angle_r
            % is -dL/dq with beta following the 1:1 coupler (not with beta
            % held), and the moment arm about beta is the same.
            model = loadModel(testCase);
            state = model.initSystem();
            knee = model.getCoordinateSet().get("knee_angle_r");
            beta = model.getCoordinateSet().get("knee_angle_r_beta");
            muscle = model.getMuscles().get("vasint_r");
            q = 0.3;
            h = 1e-6;
            lengths = zeros(1, 2);
            for k = 1 : 2
                step = h * (2 * k - 3);
                knee.setValue(state, q + step, false);
                beta.setValue(state, q + step, false);
                model.realizePosition(state);
                lengths(k) = muscle.getLength(state);
            end
            coupledMomentArm = -diff(lengths) / (2 * h);
            knee.setValue(state, q, false);
            beta.setValue(state, q, false);
            model.realizePosition(state);
            testCase.verifyEqual(muscle.computeMomentArm(state, knee), ...
                coupledMomentArm, "AbsTol", 1e-6);
            testCase.verifyEqual(muscle.computeMomentArm(state, beta), ...
                muscle.computeMomentArm(state, knee), "AbsTol", 1e-9);
        end

        % ---- settings and errors -----------------------------------------

        function couplersCanBeTurnedOff(testCase)
            % With <enforce_coordinate_couplers> false nothing is coupled,
            % the data are untouched, and beta may even be a state.
            inputs = makeInputs(loadModel(testCase));
            inputs.enforceCoordinateCouplers = false;
            inputs.statesCoordinateNames(end + 1) = "knee_angle_r_beta";
            result = makeKinematicConstraints(inputs);
            testCase.verifyEmpty(result.coordinateCouplers);
            testCase.verifyEqual(result.experimentalJointAngles, ...
                inputs.experimentalJointAngles);
            testCase.verifyEqual(result.experimentalJointMoments, ...
                inputs.experimentalJointMoments);
        end

        function chainedCouplerFitCoversTheUpstreamRange(testCase)
            % knee_r -> beta_r -> beta_l. The upstream spline is flat over
            % the tracked knee range and steep outside it, so beta_r's
            % tracked range is ~0, but the knee (a state) can move over
            % its whole clamped range [0, 2.0944]: beta_l must match the
            % OpenSim spline at every beta_r reached there, not only near
            % beta_r's data.
            model = chainedModel(testCase, "r");
            setCouplerSpline(model, "patellofemoral_knee_angle_r_con", ...
                [-0.2, 0, 0.2, 0.4, 0.9, 1.4, 1.6, 1.8, 2.0, 2.3], ...
                [1.8, 1.2, 0.6, 0, 0, 0, 0.6, 1.2, 1.8, 2.7]);
            x = linspace(-0.5, 3, 15);
            setCouplerSpline(model, "patellofemoral_knee_angle_l_con", ...
                x, 0.3 * sin(2 * x));
            setScaleFactor(model, "patellofemoral_knee_angle_l_con", 1);
            downstreamFunction = model.getConstraintSet().get( ...
                "patellofemoral_knee_angle_l_con");
            downstreamFunction = org.opensim.modeling ...
                .CoordinateCouplerConstraint.safeDownCast( ...
                downstreamFunction).getFunction();
            result = makeKinematicConstraints(makeInputs(model));
            couplers = result.coordinateCouplers;
            dependents = string(cellfun(@(coupler) ...
                coupler.dependentCoordinate, couplers, ...
                "UniformOutput", false));
            upstream = couplers{dependents == "knee_angle_r_beta"};
            downstream = couplers{dependents == "knee_angle_l_beta"};
            betaR = evaluateCouplerFunction(upstream, ...
                linspace(0, 2.0944, 201)', 0);
            testCase.verifyEqual(evaluateCouplerFunction(downstream, ...
                betaR, 0), openSimFunction(downstreamFunction, betaR), ...
                "AbsTol", 1e-4);
        end

        function everyCoupledStateIsReportedAtOnce(testCase)
            % Both betas are states and knee_angle_l is not: one error
            % names both betas, the couplers and the knees that carry the
            % motion, and asks for the missing knee to be added.
            inputs = makeInputs(loadModel(testCase));
            inputs.statesCoordinateNames = ["knee_angle_r", ...
                "knee_angle_r_beta", "hip_flexion_r", "knee_angle_l_beta"];
            try
                makeKinematicConstraints(inputs);
                testCase.verifyFail("No error was thrown.");
            catch exception
                testCase.verifyEqual(string(exception.identifier), ...
                    "KinematicConstraints:DependentIsState");
                for text = ["knee_angle_r_beta", "knee_angle_l_beta", ...
                        "patellofemoral_knee_angle_r_con", ...
                        "patellofemoral_knee_angle_l_con", ...
                        "Add knee_angle_l to the list", ...
                        "<enforce_coordinate_couplers>"]
                    testCase.verifySubstring(string(exception.message), ...
                        text);
                end
            end
        end

        function initialGuessIdDataAreFoldedInTheirOwnOrder(testCase)
            % Initial guess ID data from their own file, with the labels
            % in reverse order: folded by label, like the tracked loads
            % (1:1 couplers, so the fold is linear in the loads).
            inputs = makeInputs(loadModel(testCase));
            inputs.initialJointMoments = ...
                fliplr(2 * inputs.experimentalJointMoments);
            inputs.initialInverseDynamicsMomentLabels = ...
                flip(inputs.inverseDynamicsMomentLabels);
            result = makeKinematicConstraints(inputs);
            testCase.verifyEqual(result.initialJointMoments, ...
                fliplr(2 * result.experimentalJointMoments), ...
                "AbsTol", 1e-12);
        end

        function dependentCoordinateCannotBeAState(testCase)
            inputs = makeInputs(loadModel(testCase));
            inputs.statesCoordinateNames(end + 1) = "knee_angle_r_beta";
            testCase.verifyError(@() makeKinematicConstraints(inputs), ...
                "KinematicConstraints:DependentIsState");
        end

        function coupledCoordinateMustBeInTheData(testCase)
            inputs = makeInputs(loadModel(testCase));
            keep = [1 3 4 5];
            inputs.coordinateNames = inputs.coordinateNames(keep);
            inputs.experimentalJointAngles = ...
                inputs.experimentalJointAngles(:, keep);
            testCase.verifyError(@() makeKinematicConstraints(inputs), ...
                "KinematicConstraints:CoordinateNotInData");
        end

        function moreThanOneIndependentCoordinateIsAnError(testCase)
            model = loadModel(testCase);
            coupler = org.opensim.modeling.CoordinateCouplerConstraint ...
                .safeDownCast(model.updConstraintSet().get( ...
                "patellofemoral_knee_angle_r_con"));
            names = org.opensim.modeling.ArrayStr();
            names.append("knee_angle_r");
            names.append("hip_flexion_r");
            coupler.setIndependentCoordinateNames(names);
            inputs = makeInputs(model);
            testCase.verifyError(@() makeKinematicConstraints(inputs), ...
                "KinematicConstraints:MultipleIndependent");
        end

        function otherConstraintTypesAreReported(testCase)
            % Only couplers are enforced; an enforced weld gives a warning.
            model = org.opensim.modeling.Model();
            body = org.opensim.modeling.Body("b", 1, ...
                org.opensim.modeling.Vec3(0), ...
                org.opensim.modeling.Inertia(1));
            model.addBody(body);
            model.addJoint(org.opensim.modeling.FreeJoint("j", ...
                model.getGround(), body));
            model.addConstraint(org.opensim.modeling.WeldConstraint("w", ...
                model.getGround(), org.opensim.modeling.Transform(), body, ...
                org.opensim.modeling.Transform()));
            model.finalizeConnections();
            inputs = struct("model", model, "coordinateNames", {{}}, ...
                "statesCoordinateNames", strings(1, 0), ...
                "experimentalJointAngles", zeros(3, 0), ...
                "initialJointAngles", zeros(3, 0), ...
                "initialCoordinateNames", strings(1, 0), ...
                "inverseDynamicsMomentLabels", {{}}, ...
                "experimentalJointMoments", zeros(3, 0));
            output = evalc("makeKinematicConstraints(inputs);");
            testCase.verifySubstring(output, "does not enforce the " + ...
                "WeldConstraint w");
        end

        % ---- found in the review of nmsm-core PR 449 -----------------------
        % All but couplerFitCoversDataOutsideTheClampedRange failed on the
        % PR's first commit (032f4359).

        function chainedCouplersSetEveryCoordinate(testCase)
            % A chain knee -> beta (1:1) -> second beta (scale 2) must set
            % the second beta to 2 knee, whichever order the couplers are
            % listed in the model: chain "r" lists the upstream coupler
            % first, chain "l" lists it second. Checked in the tracked
            % data and in an evaluation (linear couplers, so by hand).
            for side = ["r", "l"]
                [model, knee, first, second] = chainedModel(testCase, side);
                result = makeKinematicConstraints(makeInputs(model));
                angles = result.experimentalJointAngles;
                testCase.verifyEqual(angles(:, [first, second]), ...
                    [angles(:, knee), 2 * angles(:, knee)], "AbsTol", ...
                    1e-12, "tracked, chain " + side);
                values = applyCoordinateCouplers(threeKneeMotion(), result);
                for field = ["positions", "velocities", "accelerations", ...
                        "jerks"]
                    testCase.verifyEqual(values.(field)(:, [first, second]), ...
                        [values.(field)(:, knee), 2 * values.(field)(:, knee)], ...
                        "AbsTol", 1e-12, field + ", chain " + side);
                end
            end
        end

        function chainedCouplerLoadsReachTheIndependentCoordinate(testCase)
            % Virtual work through the same chain: the knee carries its
            % own load + 1 * (first beta load + 2 * second beta load), and
            % both beta loads become 0. Loads [knee_r, beta_r, hip, knee_l,
            % beta_l] = [10, 3, 5, 4, 7].
            loads = [10, 3, 5, 4, 7];
            for side = ["r", "l"]
                [model, knee, first, second] = chainedModel(testCase, side);
                result = makeKinematicConstraints(makeInputs(model));
                folded = foldCoupledLoads(loads, result.coordinateCouplers, ...
                    result.experimentalJointAngles(1, :));
                expected = loads;
                expected(knee) = loads(knee) + loads(first) + ...
                    2 * loads(second);
                expected([first, second]) = 0;
                testCase.verifyEqual(folded, expected, "AbsTol", 1e-12, ...
                    "chain " + side);
            end
        end

        function twoCouplersCannotSetOneCoordinate(testCase)
            % Both couplers set knee_angle_r_beta (from each knee): the
            % model contradicts itself, which must be an error rather
            % than the last coupler silently winning.
            model = loadModel(testCase);
            coupler = org.opensim.modeling.CoordinateCouplerConstraint ...
                .safeDownCast(model.updConstraintSet().get( ...
                "patellofemoral_knee_angle_l_con"));
            coupler.setDependentCoordinateName("knee_angle_r_beta");
            inputs = makeInputs(model);
            testCase.verifyError(@() makeKinematicConstraints(inputs), ...
                ?MException);
        end

        function couplerFitCoversDataOutsideTheClampedRange(testCase)
            % The right knee is not a state and its data go to 2.25 rad,
            % past its clamped maximum 2.0944, so it keeps those values.
            % Its coupled beta must still be 1.5 f(knee) there, to the
            % fit's accuracy (see splineCouplerMatchesOpenSim). The fit is
            % made inside the clamped range only, so beta past it is an
            % extrapolation; for this smooth spline that is still 9e-6 off
            % at most (measured), so this passes on 032f4359, as a guard.
            [model, osimFunction] = useSplineCoupler(testCase);
            inputs = makeInputs(model);
            inputs.statesCoordinateNames = ["hip_flexion_r", "knee_angle_l"];
            knee = linspace(0.1, 2.25, size(inputs.experimentalJointAngles, ...
                1))';
            inputs.experimentalJointAngles(:, 1) = knee;
            inputs.initialJointAngles(:, 1) = knee;
            result = [];
            evalc("result = makeKinematicConstraints(inputs);");
            value = openSimFunction(osimFunction, knee);
            testCase.verifyEqual(result.experimentalJointAngles(:, 2), ...
                1.5 * value, "AbsTol", 2e-5);
        end

        function dependentMuscleLoadIsTreatedLikeItsIdLoad(testCase)
            % The surrogate coordinates include knee_angle_l_beta but not
            % knee_angle_l. The beta inverse dynamics load is folded to
            % 0, and the muscle-actuated moment constraint compares it
            % with the muscle moment about beta, so that must be folded
            % to 0 too or the setting rejected; otherwise the constraint
            % forces the muscles' beta moment to 0. It is rejected, as
            % with the knee in the list (see
            % coupledCoordinateCannotBeASurrogateCoordinate).
            inputs = makeInputs(loadModel(testCase));
            inputs.surrogateModelCoordinateNames = ["knee_angle_l_beta", ...
                "hip_flexion_r"];
            testCase.verifyError(@() makeKinematicConstraints(inputs), ...
                "KinematicConstraints:DependentIsSurrogateCoordinate");
        end

        function torqueControlledCoupledCoordinateHasUsableBounds(testCase)
            % knee_angle_r_beta is listed as torque controlled. Its tracked
            % load is folded to exactly 0, so with the default torque
            % range settings its control bounds would be [0, 0], and
            % scaling to them divides by zero (GPOPS-II then fails with an
            % unrelated interpolation error). The setting is rejected with
            % a readable error instead.
            inputs = makeInputs(loadModel(testCase));
            inputs = addBoundsInputs(inputs);
            inputs.torqueControllerCoordinateNames = ["knee_angle_r", ...
                "knee_angle_r_beta"];
            testCase.verifyError(@() makeKinematicConstraints(inputs), ...
                "KinematicConstraints:DependentIsTorqueControlled");
        end

        function initialGuessLoadsAreFoldedToo(testCase)
            % Without initial guess ID data the initial loads are a copy of
            % the tracked ones, taken before the couplers fold them. The
            % torque control guess comes from them, so they must be
            % folded the same way, or the guess for each knee leaves out
            % its beta load (and can fall outside the folded bounds).
            inputs = makeInputs(loadModel(testCase));
            inputs.initialJointMoments = inputs.experimentalJointMoments;
            inputs.initialInverseDynamicsMomentLabels = ...
                inputs.inverseDynamicsMomentLabels;
            result = makeKinematicConstraints(inputs);
            testCase.verifyEqual(result.initialJointMoments, ...
                result.experimentalJointMoments, "AbsTol", 1e-12);
        end

        % ---- clamped ranges ------------------------------------------------

        function clampedRangesAreRead(testCase)
            % States [knee_angle_r, hip_flexion_r, knee_angle_l]: the knees
            % are clamped to [0, 2.0944] in the model file, the hip is not.
            result = makeKinematicConstraints(makeInputs(loadModel(testCase)));
            testCase.verifyEqual(result.statesCoordinateRangeMin, ...
                [0, -Inf, 0], "AbsTol", 1e-12);
            testCase.verifyEqual(result.statesCoordinateRangeMax, ...
                [2.0944, Inf, 2.0944], "AbsTol", 1e-12);
        end

        function rangesCanBeTurnedOff(testCase)
            inputs = makeInputs(loadModel(testCase));
            inputs.enforceCoordinateRanges = false;
            result = makeKinematicConstraints(inputs);
            testCase.verifyEqual(result.statesCoordinateRangeMin, ...
                -Inf(1, 3));
            testCase.verifyEqual(result.statesCoordinateRangeMax, Inf(1, 3));
        end

        function dataOutsideAClampedRangeAreReported(testCase)
            % The right knee is tracked up to 2.2 rad, past 2.0944.
            inputs = makeInputs(loadModel(testCase));
            inputs.experimentalJointAngles(:, 1) = linspace(0.1, 2.2, ...
                size(inputs.experimentalJointAngles, 1))';
            output = evalc("makeKinematicConstraints(inputs);");
            testCase.verifySubstring(output, "tracked data of " + ...
                "knee_angle_r leave its clamped range");
        end
    end

    methods
        function model = loadModel(testCase)
            model = org.opensim.modeling.Model(testCase.modelFile);
        end

        function result = makeConstraints(testCase, model)
            if nargin < 2
                model = loadModel(testCase);
            end
            result = makeKinematicConstraints(makeInputs(model));
        end

        function [model, osimFunction] = useSplineCoupler(testCase)
            % The right coupler becomes 1.5 * a curved SimmSpline.
            model = loadModel(testCase);
            coupler = org.opensim.modeling.CoordinateCouplerConstraint ...
                .safeDownCast(model.updConstraintSet().get( ...
                "patellofemoral_knee_angle_r_con"));
            spline = org.opensim.modeling.SimmSpline();
            x = linspace(-0.2, 2.3, 15);
            y = 0.2 * sin(1.3 * x) + 0.05 * x .^ 2;
            for k = 1 : length(x)
                spline.addPoint(x(k), y(k));
            end
            coupler.setFunction(spline);
            setScaleFactor(model, "patellofemoral_knee_angle_r_con", 1.5);
            osimFunction = coupler.getFunction();
        end

        function [model, knee, first, second] = chainedModel(testCase, side)
            % One side's coupler (beta = knee, 1:1) is left as is; the
            % other side's coupler is changed to set its beta to 2 times
            % this side's beta, so the chain is knee -> first -> second.
            % Columns in makeInputs order: knee_r 1, beta_r 2, knee_l 4,
            % beta_l 5. The model lists the right coupler first.
            other = "l";
            columns = [1, 2, 5];
            if side == "l"
                other = "r";
                columns = [4, 5, 2];
            end
            model = loadModel(testCase);
            name = "patellofemoral_knee_angle_" + other + "_con";
            coupler = org.opensim.modeling.CoordinateCouplerConstraint ...
                .safeDownCast(model.updConstraintSet().get(name));
            names = org.opensim.modeling.ArrayStr();
            names.append("knee_angle_" + side + "_beta");
            coupler.setIndependentCoordinateNames(names);
            setScaleFactor(model, name, 2);
            knee = columns(1);
            first = columns(2);
            second = columns(3);
        end
    end
end

function inputs = addBoundsInputs(inputs)
% The other fields makeOptimalControlBounds reads, with the default range
% settings, for a torque Tracking Optimization.
time = linspace(0, 1, size(inputs.experimentalJointAngles, 1))';
inputs.toolName = "TrackingOptimization";
inputs.controllerType = 'torque';
[~, inputs.experimentalJointVelocities] = gradient( ...
    inputs.experimentalJointAngles, 1, time);
[~, inputs.experimentalJointAccelerations] = gradient( ...
    inputs.experimentalJointVelocities, 1, time);
inputs.jointVelocitiesMultiple = 1.5;
inputs.jointAccelerationsMultiple = 1;
inputs.jointVelocitiesMinRange = 0;
inputs.jointAccelerationsMinRange = 0;
inputs.maxTorqueControlsMultiple = 1;
inputs.maxTorqueControlsMinRange = 0;
end

function values = threeKneeMotion()
% Both knees and the hip move (different frequencies); the betas start at
% 0, so only the couplers can set them.
time = (0 : 0.01 : 1)';
values = kneeMotion(time, 5);
moved = kneeMotion(2 * time, 1);
for field = ["positions", "velocities", "accelerations", "jerks"]
    values.(field)(:, 4) = moved.(field)(:, 1);
    values.(field)(:, 3) = 0.5 * moved.(field)(:, 1);
end
end

function [inputs, knee] = makeInputs(model)
% The fields makeKinematicConstraints reads, for five coordinates over 101
% frames. The right knee moves within [0.4, 1.4] rad, inside its range.
names = ["knee_angle_r", "knee_angle_r_beta", "hip_flexion_r", ...
    "knee_angle_l", "knee_angle_l_beta"];
time = linspace(0, 1, 101)';
knee = 0.9 + 0.5 * sin(2 * pi * time);
angles = [knee, zeros(size(time)), 0.3 * cos(2 * pi * time), ...
    0.5 + 0.2 * sin(2 * pi * time), zeros(size(time))];
inputs.model = model;
inputs.coordinateNames = cellstr(names);
inputs.statesCoordinateNames = ["knee_angle_r", "hip_flexion_r", ...
    "knee_angle_l"];
inputs.experimentalJointAngles = angles;
inputs.initialJointAngles = angles;
inputs.initialCoordinateNames = names;
inputs.inverseDynamicsMomentLabels = cellstr(["knee_angle_r_moment", ...
    "knee_angle_r_beta_force", "hip_flexion_r_moment", ...
    "knee_angle_l_moment", "knee_angle_l_beta_force"]);
inputs.experimentalJointMoments = [10 + time, -3 + 2 * time, ...
    5 * time, 4 - time, 1 + time .^ 2];
inputs.jointPositionsMultiple = 2;
inputs.jointPositionsMinRange = 0;
inputs.enforceCoordinateRanges = true;
inputs.enforceCoordinateCouplers = true;
end

function values = kneeMotion(time, numCoordinates)
% Right knee 0.9 + 0.5 sin(2 pi t) with exact derivatives; the other
% coordinates are zero.
omega = 2 * pi;
values.positions = zeros(length(time), numCoordinates);
values.velocities = values.positions;
values.accelerations = values.positions;
values.jerks = values.positions;
values.positions(:, 1) = 0.9 + 0.5 * sin(omega * time);
values.velocities(:, 1) = 0.5 * omega * cos(omega * time);
values.accelerations(:, 1) = -0.5 * omega ^ 2 * sin(omega * time);
values.jerks(:, 1) = -0.5 * omega ^ 3 * cos(omega * time);
end

function coupler = findCoupler(couplers, dependent)
coupler = couplers{cellfun(@(c) c.dependentCoordinate == dependent, ...
    couplers)};
end

function setScaleFactor(model, constraintName, value)
coupler = model.updConstraintSet().get(constraintName);
org.opensim.modeling.PropertyHelper.setValueDouble(value, ...
    coupler.updPropertyByName("scale_factor"));
end

function setCouplerSpline(model, constraintName, x, y)
% The coupler's function becomes a SimmSpline through (x, y).
coupler = org.opensim.modeling.CoordinateCouplerConstraint ...
    .safeDownCast(model.updConstraintSet().get(constraintName));
spline = org.opensim.modeling.SimmSpline();
for k = 1 : length(x)
    spline.addPoint(x(k), y(k));
end
coupler.setFunction(spline);
end

function [value, slope, curvature] = openSimFunction(osimFunction, q)
% The OpenSim function's value, first and second derivatives at q.
argument = org.opensim.modeling.Vector(1, 0);
first = org.opensim.modeling.StdVectorInt();
first.add(int32(0));
second = org.opensim.modeling.StdVectorInt();
second.add(int32(0));
second.add(int32(0));
value = zeros(size(q));
slope = value;
curvature = value;
for k = 1 : numel(q)
    argument.set(0, q(k));
    value(k) = osimFunction.calcValue(argument);
    slope(k) = osimFunction.calcDerivative(first, argument);
    curvature(k) = osimFunction.calcDerivative(second, argument);
end
end

function index = speedIndex(model, state, name)
% The column of the constraint Jacobian for a coordinate's speed.
coordinates = model.getCoordinateSet();
for k = 0 : coordinates.getSize() - 1
    coordinates.get(k).setSpeedValue(state, 0);
end
coordinates.get(name).setSpeedValue(state, 1);
u = state.getU();
for j = 0 : u.size() - 1
    if u.get(j) == 1
        index = j + 1;
        return
    end
end
end

function array = toArray(matrix)
array = zeros(matrix.nrow(), matrix.ncol());
for i = 1 : matrix.nrow()
    for j = 1 : matrix.ncol()
        array(i, j) = matrix.get(i - 1, j - 1);
    end
end
end

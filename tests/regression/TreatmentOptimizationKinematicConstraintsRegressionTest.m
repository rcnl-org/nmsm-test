% Tests that Treatment Optimization enforces the model's kinematic
% constraints on the torque-driven kicking tutorial: the knees are clamped
% to [0, 2.0944] rad, and knee_angle_r_beta and knee_angle_l_beta are
% coupled 1:1 to the knees (LinearFunction, slope 1, scale factor 1).
%
% Setup (deterministic): the problem is prepared with the default settings
% (both enforced) and with <enforce_coordinate_ranges> and
% <enforce_coordinate_couplers> false, and compared:
%   - only the clamped coordinates' position bounds change, to the model
%     range;
%   - at random points within the bounds, every model evaluation sets the
%     beta coordinates from the knees and moves the beta loads onto the
%     knees.
% Full runs (small GPOPS-II settings): the tutorial, and the tutorial with
% knee_angle_r's range narrowed 0.15 rad below its tracked maximum. IPOPT
% differs between computers, so only what any run must satisfy is checked:
% the saved beta coordinates equal the knees and carry no load, and the
% narrowed knee stays within, and reaches, its range.
%
% Expected values come from the model file and the 1:1 couplers. Needs
% GPOPS-II and a branch that enforces kinematic constraints; otherwise
% reported as not run.

classdef (TestTags = {'Regression'}) ...
        TreatmentOptimizationKinematicConstraintsRegressionTest ...
        < matlab.unittest.TestCase

    properties
        trialName
        enforced
        notEnforced
        tutorial
        narrowed
        narrowedMaximum
    end

    properties (Constant)
        settingsFile = "settings_tracking_torque_tutorial.xml"
        kneeRange = [0, 2.0944]
        sides = ["r", "l"]
    end

    methods (TestClassSetup)
        function prepareAndRun(testCase)
            testCase.assumeTrue(gpopsIsLicensed(), ...
                "GPOPS-II is not licensed on this computer.");
            assumeKinematicConstraintsSupported(testCase);
            testCase.trialName = toFixtureValues().trialName;
            fixture = testCase.applyFixture( ...
                matlab.unittest.fixtures.WorkingFolderFixture);
            root = string(fixture.Folder);
            testCase.enforced = prepareCase(fullfile(root, "enforced"), "");
            testCase.notEnforced = prepareCase(fullfile(root, ...
                "notEnforced"), "<enforce_coordinate_ranges>false" + ...
                "</enforce_coordinate_ranges><enforce_coordinate_couplers>" + ...
                "false</enforce_coordinate_couplers>");

            testCase.tutorial = runToCase(fullfile(root, "tutorial"), ...
                "torque", testCase.settingsFile);
            [ik, labels] = readStoFile(testDataPath("to", "preprocessed", ...
                "IKData", testCase.trialName + ".sto"));
            testCase.narrowedMaximum = deg2rad(max(ik(:, labels == ...
                "knee_angle_r"))) - 0.15;
            maximum = testCase.narrowedMaximum;
            testCase.narrowed = runToCase(fullfile(root, "narrowed"), ...
                "torque", testCase.settingsFile, Adjust=@() ...
                narrowKneeRange("KickingModel.osim", maximum));
        end
    end

    methods (Test)
        % ---- setup ----------------------------------------------------------

        function clampedKneeBoundsAreItsRange(testCase)
            % knee_angle_r is a state (the left knee is not). Without
            % enforcement its bounds are the tracked range widened by
            % joint_position_range_scale_factor, past the model range on
            % both sides.
            inputs = testCase.enforced.inputs;
            off = testCase.notEnforced.inputs;
            column = find(string(inputs.statesCoordinateNames) == ...
                "knee_angle_r");
            testCase.verifyEqual([inputs.minState(column), ...
                inputs.maxState(column)], testCase.kneeRange, ...
                "AbsTol", 1e-12);
            testCase.verifyLessThan(off.minState(column), ...
                testCase.kneeRange(1));
            testCase.verifyGreaterThan(off.maxState(column), ...
                testCase.kneeRange(2));
        end

        function onlyClampedPositionBoundsChange(testCase)
            % A position bound changes exactly where the coordinate is
            % clamped in the model and its unenforced bound goes past the
            % range (read from the model file). Every other state bound is
            % the same with and without enforcement, and so is every
            % control bound except the knees' torque controls, which are
            % set from the tracked knee moments (see
            % trackedKneeMomentIncludesTheBetaLoad).
            inputs = testCase.enforced.inputs;
            off = testCase.notEnforced.inputs;
            names = string(inputs.statesCoordinateNames);
            model = org.opensim.modeling.Model(testDataPath("to", ...
                "torque", "KickingModel.osim"));
            expected = false(size(inputs.minState));
            for k = 1 : length(names)
                coordinate = model.getCoordinateSet().get(names(k));
                expected(k) = coordinate.get_clamped() && ...
                    (off.minState(k) < coordinate.getRangeMin() || ...
                    off.maxState(k) > coordinate.getRangeMax());
            end
            testCase.verifyTrue(any(expected), "No clamped state " + ...
                "coordinate goes past its range; the test checks nothing.");
            changed = inputs.minState ~= off.minState | ...
                inputs.maxState ~= off.maxState;
            testCase.verifyEqual(changed, expected);
            % Controls: [accelerations of the states, torque controls].
            torqueNames = string(valueOrAlternate(inputs, ...
                "torqueControllerCoordinateNames", strings(0)));
            kneeTorques = length(names) + find(ismember(torqueNames, ...
                ["knee_angle_r", "knee_angle_l"]));
            others = setdiff(1 : length(inputs.minControl), kneeTorques);
            testCase.verifyEqual([inputs.minControl(others); ...
                inputs.maxControl(others)], [off.minControl(others); ...
                off.maxControl(others)]);
        end

        function trackedKneeMomentIncludesTheBetaLoad(testCase)
            % The tracked ID loads are folded like the modeled ones (OpenSim's
            % ID tool ignores the couplers too): with the 1:1 couplers the
            % tracked knee moment is the knee plus the beta load from the
            % file, and the tracked beta load is 0.
            on = testCase.enforced.inputs;
            off = testCase.notEnforced.inputs;
            labels = erase(erase(string(on.inverseDynamicsMomentLabels), ...
                "_moment"), "_force");
            for side = testCase.sides
                knee = labels == "knee_angle_" + side;
                beta = labels == "knee_angle_" + side + "_beta";
                testCase.verifyEqual(on.experimentalJointMoments(:, knee), ...
                    off.experimentalJointMoments(:, knee) + ...
                    off.experimentalJointMoments(:, beta), "AbsTol", ...
                    1e-12, side);
                testCase.verifyEqual(on.experimentalJointMoments(:, beta), ...
                    zeros(size(on.experimentalJointMoments, 1), 1), side);
            end
        end

        function betaFollowsTheKneeAtEveryEvaluation(testCase)
            % The beta coordinates are not states: without the couplers
            % they would come from the IK spline.
            values = testCase.randomValues();
            names = string(testCase.enforced.inputs.coordinateNames);
            for side = testCase.sides
                knee = names == "knee_angle_" + side;
                beta = names == "knee_angle_" + side + "_beta";
                for field = ["positions", "velocities", "accelerations"]
                    testCase.verifyEqual(values.(field)(:, beta), ...
                        values.(field)(:, knee), "AbsTol", 1e-12, ...
                        side + " " + field);
                end
            end
        end

        function betaLoadIsCarriedByTheKnee(testCase)
            % At the same motion, the enforced knee load is the knee load
            % plus the beta load without enforcement (slope 1), and the
            % enforced beta load is 0. Both come from the same inverse
            % dynamics; the tolerance allows for its rounding.
            values = testCase.randomValues();
            on = modeledLoads(testCase.enforced, values);
            off = modeledLoads(testCase.notEnforced, values);
            labels = erase(erase(string(testCase.enforced.inputs ...
                .inverseDynamicsMomentLabels), "_moment"), "_force");
            for side = testCase.sides
                knee = labels == "knee_angle_" + side;
                beta = labels == "knee_angle_" + side + "_beta";
                testCase.verifyEqual(on(:, knee), off(:, knee) + ...
                    off(:, beta), "AbsTol", 1e-8, side);
                testCase.verifyEqual(on(:, beta), zeros(size(on, 1), 1), ...
                    side);
            end
            others = ~contains(labels, "knee_angle");
            testCase.verifyEqual(on(:, others), off(:, others), ...
                "AbsTol", 1e-8, "Other loads are unchanged.");
        end

        % ---- full runs ------------------------------------------------------

        function ipoptDoesNotFail(testCase)
            for result = [testCase.ran("tutorial"), testCase.ran("narrowed")]
                testCase.verifyMatches(result.exit, "EXIT: (Optimal " + ...
                    "Solution Found|Solved To Acceptable Level|Maximum " + ...
                    "Number of Iterations Exceeded)", "IPOPT: " + result.exit);
            end
        end

        function savedBetaEqualsTheKnee(testCase)
            % The saved positions are splined to even times column by
            % column, which keeps equal columns equal.
            [positions, labels] = readStoFile(fullfile(testCase.ran( ...
                "tutorial").resultsDirectory, "IKData", ...
                testCase.trialName + ".sto"));
            for side = testCase.sides
                testCase.verifyEqual(positions(:, labels == "knee_angle_" + ...
                    side + "_beta"), positions(:, labels == "knee_angle_" + ...
                    side), "AbsTol", 1e-9, side);
            end
        end

        function savedBetaLoadIsZero(testCase)
            [loads, labels] = readStoFile(fullfile(testCase.ran( ...
                "tutorial").resultsDirectory, "IDData", ...
                testCase.trialName + ".sto"));
            for side = testCase.sides
                testCase.verifyEqual(loads(:, labels == "knee_angle_" + ...
                    side + "_beta_force"), zeros(size(loads, 1), 1), ...
                    "AbsTol", 1e-9, side);
            end
        end

        function narrowedKneeStaysInItsRange(testCase)
            % GPOPS-II enforces bounds at the saved collocation points, to
            % IPOPT's bound tolerance (1e-6 of the range here).
            knee = testCase.solvedKnee("narrowed");
            testCase.verifyLessThanOrEqual(knee, testCase.narrowedMaximum + ...
                1e-6 * testCase.narrowedMaximum);
            testCase.verifyGreaterThanOrEqual(knee, -1e-6);
        end

        function narrowedKneeReachesItsLimit(testCase)
            % The tracked knee goes 0.15 rad past the narrowed limit, so
            % tracking pushes the solution to the limit: it should end up
            % within 1 mrad of it (it reaches it exactly in the runs seen).
            knee = testCase.solvedKnee("narrowed");
            testCase.verifyGreaterThan(max(knee), ...
                testCase.narrowedMaximum - 1e-3);
        end
    end

    methods
        function result = ran(testCase, name)
            result = testCase.(name);
            testCase.assertEqual(result.error, "", "The " + name + ...
                " run failed: " + result.error);
        end

        function knee = solvedKnee(testCase, name)
            solution = readToSolution(testCase.ran(name).resultsDirectory, ...
                testCase.trialName);
            knee = solution.states(:, solution.stateNames == "knee_angle_r");
        end

        function values = randomValues(testCase)
            % 40 points at the guess's times with random states and
            % controls within the enforced bounds (scaled [-0.5, 0.5]).
            setup = testCase.enforced.setup;
            phase = setup.guess.phase;
            stream = RandStream("mt19937ar", "Seed", 7);
            rows = sort(randi(stream, size(phase.state, 1), 40, 1));
            phase.time = phase.time(rows);
            phase.state = rand(stream, 40, size(phase.state, 2)) - 0.5;
            phase.control = rand(stream, 40, size(phase.control, 2)) - 0.5;
            folder = cd(testCase.enforced.folder);
            restore = onCleanup(@() cd(folder));
            values = makeGpopsValuesAsStruct(phase, setup.auxdata);
        end
    end
end

function prepared = prepareCase(folder, flags)
% Prepares the tutorial in its own folder, with the flags (XML elements)
% added to the design variable bounds.
settingsFile = "settings_tracking_torque_tutorial.xml";
copyToFixtures(folder, "torque", settingsFile);
original = cd(folder);
restore = onCleanup(@() cd(original));
text = fileread(settingsFile);
text = regexprep(text, "(<states_coordinate_list>)", flags + "$1", "once");
writelines(text, settingsFile);
[~, setup] = evalc("prepareToProblem(settingsFile)");
prepared.folder = folder;
prepared.setup = setup;
prepared.inputs = setup.auxdata;
end

function loads = modeledLoads(prepared, values)
% The inverse dynamics loads one model evaluation gives at these values.
% The MEX functions hold one loaded model, which the full runs unload, so
% the prepared case's model is loaded first.
original = cd(prepared.folder);
restore = onCleanup(@() cd(original));
inputs = prepared.inputs;
initializeMexOrMatlabParallelFunctions(inputs.mexModel);
modeled = calcTorqueBasedModeledValues(values, inputs, ...
    calcSynergyBasedModeledValues(values, inputs));
loads = modeled.inverseDynamicsMoments;
end

function narrowKneeRange(modelFile, maximum)
% Sets knee_angle_r's range to [0, maximum] in the copied model.
text = fileread(modelFile);
text = regexprep(text, "(<Coordinate name=""knee_angle_r"">.*?" + ...
    "<range>)0 2.0943999999999998", "$1" + "0 " + ...
    sprintf("%.10f", maximum), "once");
writelines(text, modelFile);
end

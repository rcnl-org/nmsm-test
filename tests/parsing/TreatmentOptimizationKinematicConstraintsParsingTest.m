% Tests of how Treatment Optimization reads the kinematic constraint
% settings <enforce_coordinate_ranges> and <enforce_coordinate_couplers>
% (src/core/parse/parseTreatmentOptimizationDesignVariableBounds): both
% default to true when left out, and false turns them off.
%
% Only on branches that enforce kinematic constraints (see
% assumeKinematicConstraintsSupported); elsewhere reported as not run.

classdef (TestTags = {'Parsing'}) ...
        TreatmentOptimizationKinematicConstraintsParsingTest ...
        < matlab.unittest.TestCase

    methods (TestClassSetup)
        function useWorkingFolder(testCase)
            assumeKinematicConstraintsSupported(testCase);
            setUpToWorkingFolder(testCase, "torque", ...
                "settings_tracking_torque_minimal.xml");
        end
    end

    methods (Test)
        function bothAreEnforcedByDefault(testCase)
            % The minimal settings file has neither element.
            inputs = parseQuietly("settings_tracking_torque_minimal.xml");
            testCase.verifyTrue(inputs.enforceCoordinateRanges);
            testCase.verifyTrue(inputs.enforceCoordinateCouplers);
        end

        function eachCanBeTurnedOff(testCase)
            cases = ["enforce_coordinate_ranges", "enforceCoordinateRanges", ...
                "enforceCoordinateCouplers"; "enforce_coordinate_couplers", ...
                "enforceCoordinateCouplers", "enforceCoordinateRanges"];
            for k = 1 : 2
                file = writeWithElement(cases(k, 1) + "_false.xml", ...
                    "<" + cases(k, 1) + ">false</" + cases(k, 1) + ">");
                inputs = parseQuietly(file);
                testCase.verifyFalse(inputs.(cases(k, 2)), cases(k, 1));
                testCase.verifyTrue(inputs.(cases(k, 3)), ...
                    "Turning off " + cases(k, 1) + " leaves the other on.");
            end
        end
    end
end

function file = writeWithElement(file, element)
% A copy of the minimal settings with the element added to the design
% variable bounds.
text = fileread("settings_tracking_torque_minimal.xml");
text = regexprep(text, "(<states_coordinate_list>)", element + "$1", "once");
writelines(text, file);
end

function inputs = parseQuietly(fileName)
[~, inputs] = evalc("parseToSettingsFile(fileName)");
end

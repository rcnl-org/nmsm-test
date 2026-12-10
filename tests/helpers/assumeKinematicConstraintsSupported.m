% This function skips the calling test (reports it as not run) when the
% nmsm-core branch under test does not enforce OpenSim kinematic
% constraints in Treatment Optimization: clamped coordinate ranges and
% CoordinateCouplerConstraints, with the <enforce_coordinate_ranges> and
% <enforce_coordinate_couplers> settings. The feature is on the
% enforce-kinematic-constraints branches (for example
% enforce-kinematic-constraints-1.5.4) and not yet on candidate-1.5.4,
% where its tests would otherwise all fail for a missing function.
%
% Example: assumeKinematicConstraintsSupported(testCase)
%
% (matlab.unittest.TestCase) -> (None)

function assumeKinematicConstraintsSupported(testCase)
testCase.assumeTrue(exist("makeKinematicConstraints", "file") == 2, ...
    "This nmsm-core branch does not enforce kinematic constraints " + ...
    "(no makeKinematicConstraints).");
end

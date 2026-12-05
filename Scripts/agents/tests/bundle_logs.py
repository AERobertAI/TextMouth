"""bundle_logs.py: logs of one xcodebuild run of the Mac's two test bundles, as the tests read them (TL43).

Their form is a real run's, made with Xcode 27.2 on December 4, 2026 on a scratch package of two test bundles (paths
and timestamps shortened, the bundles and classes renamed for TextMouth's): each bundle runs under a root suite of its
own ("Selected tests" for a run of named classes, "All tests" for a scheme's whole test action), closed by that bundle's
Executed line, and nothing totals the run. The bundle a run names first runs first.
"""

# The host-free bundle, passing: two tests.
MODULE_PASSED = """\
Test Suite 'Selected tests' started at 2026-12-04 20:15:41.617.
Test Suite 'TextMouthModuleTests.xctest' started at 2026-12-04 20:15:41.617.
Test Suite 'ModuleTests' started at 2026-12-04 20:15:41.617.
Test Case '-[TextMouthModuleTests.ModuleTests testOne]' started.
Test Case '-[TextMouthModuleTests.ModuleTests testOne]' passed (0.001 seconds).
Test Case '-[TextMouthModuleTests.ModuleTests testTwo]' started.
Test Case '-[TextMouthModuleTests.ModuleTests testTwo]' passed (0.001 seconds).
Test Suite 'ModuleTests' passed at 2026-12-04 20:15:41.621.
\t Executed 2 tests, with 0 failures (0 unexpected) in 0.003 (0.003) seconds
Test Suite 'TextMouthModuleTests.xctest' passed at 2026-12-04 20:15:41.621.
\t Executed 2 tests, with 0 failures (0 unexpected) in 0.003 (0.003) seconds
Test Suite 'Selected tests' passed at 2026-12-04 20:15:41.621.
\t Executed 2 tests, with 0 failures (0 unexpected) in 0.003 (0.004) seconds
"""

# The host-free bundle with one of its two tests failing.
MODULE_FAILED = """\
Test Suite 'Selected tests' started at 2026-12-04 20:15:41.617.
Test Suite 'TextMouthModuleTests.xctest' started at 2026-12-04 20:15:41.617.
Test Suite 'ModuleTests' started at 2026-12-04 20:15:41.617.
Test Case '-[TextMouthModuleTests.ModuleTests testOne]' started.
/r/TextMouthModuleTests/ModuleTests.swift:9: error: -[TextMouthModuleTests.ModuleTests testOne] : XCTAssertTrue failed
Test Case '-[TextMouthModuleTests.ModuleTests testOne]' failed (0.002 seconds).
Test Case '-[TextMouthModuleTests.ModuleTests testTwo]' started.
Test Case '-[TextMouthModuleTests.ModuleTests testTwo]' passed (0.001 seconds).
Test Suite 'ModuleTests' failed at 2026-12-04 20:15:41.621.
\t Executed 2 tests, with 1 failure (0 unexpected) in 0.003 (0.003) seconds
Test Suite 'TextMouthModuleTests.xctest' failed at 2026-12-04 20:15:41.621.
\t Executed 2 tests, with 1 failure (0 unexpected) in 0.003 (0.003) seconds
Test Suite 'Selected tests' failed at 2026-12-04 20:15:41.621.
\t Executed 2 tests, with 1 failure (0 unexpected) in 0.003 (0.004) seconds
"""

# The hosted bundle, passing: one test.
HOSTED_PASSED = """\
Test Suite 'Selected tests' started at 2026-12-04 20:15:42.013.
Test Suite 'TextMouthProductionTests.xctest' started at 2026-12-04 20:15:42.013.
Test Suite 'HostedTests' started at 2026-12-04 20:15:42.013.
Test Case '-[TextMouthProductionTests.HostedTests testPasses]' started.
Test Case '-[TextMouthProductionTests.HostedTests testPasses]' passed (0.010 seconds).
Test Suite 'HostedTests' passed at 2026-12-04 20:15:42.434.
\t Executed 1 test, with 0 failures (0 unexpected) in 0.010 (0.011) seconds
Test Suite 'TextMouthProductionTests.xctest' passed at 2026-12-04 20:15:42.434.
\t Executed 1 test, with 0 failures (0 unexpected) in 0.010 (0.011) seconds
Test Suite 'Selected tests' passed at 2026-12-04 20:15:42.434.
\t Executed 1 test, with 0 failures (0 unexpected) in 0.010 (0.012) seconds
"""

# The hosted bundle with a failure and a skip among its three tests.
HOSTED_FAILED = """\
Test Suite 'Selected tests' started at 2026-12-04 20:15:42.013.
Test Suite 'TextMouthProductionTests.xctest' started at 2026-12-04 20:15:42.013.
Test Suite 'HostedTests' started at 2026-12-04 20:15:42.013.
Test Case '-[TextMouthProductionTests.HostedTests testFails]' started.
/r/TextMouthProductionTests/HostedTests.swift:7: error: -[TextMouthProductionTests.HostedTests testFails] : XCTAssertEqual failed: ("2") is not equal to ("3")
Test Case '-[TextMouthProductionTests.HostedTests testFails]' failed (0.474 seconds).
Test Case '-[TextMouthProductionTests.HostedTests testPasses]' started.
Test Case '-[TextMouthProductionTests.HostedTests testPasses]' passed (0.000 seconds).
Test Case '-[TextMouthProductionTests.HostedTests testSkips]' started.
Test Case '-[TextMouthProductionTests.HostedTests testSkips]' skipped (0.002 seconds).
Test Suite 'HostedTests' failed at 2026-12-04 20:15:42.434.
\t Executed 3 tests, with 1 test skipped and 1 failure (0 unexpected) in 0.477 (0.478) seconds
Test Suite 'TextMouthProductionTests.xctest' failed at 2026-12-04 20:15:42.434.
\t Executed 3 tests, with 1 test skipped and 1 failure (0 unexpected) in 0.477 (0.478) seconds
Test Suite 'Selected tests' failed at 2026-12-04 20:15:42.434.
\t Executed 3 tests, with 1 test skipped and 1 failure (0 unexpected) in 0.477 (0.479) seconds
"""

# The host-free bundle, started and stopped inside its first test: no verdict and no Executed line.
MODULE_STOPPED = """\
Test Suite 'Selected tests' started at 2026-12-04 20:15:43.020.
Test Suite 'TextMouthModuleTests.xctest' started at 2026-12-04 20:15:43.020.
Test Suite 'ModuleTests' started at 2026-12-04 20:15:43.020.
Test Case '-[TextMouthModuleTests.ModuleTests testOne]' started.
"""

# What xcodebuild prints after the last bundle, before its verdict.
CLOSING = """\

Test session results, code coverage, and logs:
\t/r/build/Logs/Test/Test-TextMouth.xcresult

"""

# Both bundles passed: 3 tests in all.
BOTH_PASSED = MODULE_PASSED + HOSTED_PASSED + CLOSING + "** TEST SUCCEEDED **\n"
# The hosted bundle failed: 5 tests in all, 1 skipped, 1 failed.
HOSTED_BUNDLE_FAILED = MODULE_PASSED + HOSTED_FAILED + CLOSING + "** TEST FAILED **\n"
# The first bundle failed and the last passed, and xcodebuild was stopped before its verdict: the last root suite
# passed, and only the first bundle's own suite says that the run did not.
FIRST_FAILED_THEN_STOPPED = MODULE_FAILED + HOSTED_PASSED
# In the scheme's order, the hosted bundle passed and xcodebuild was stopped inside the host-free bundle: the last root
# suite verdict is the hosted bundle's, and only the suite still open says that the run never ended.
HOSTED_PASSED_THEN_MODULE_STOPPED = HOSTED_PASSED + MODULE_STOPPED

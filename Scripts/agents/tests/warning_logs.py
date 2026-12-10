"""warning_logs.py: short excerpts of two real trains' build logs, the fixtures of the Swift warnings rule (TL56).

Each excerpt holds real lines of its train's run.log, in their order, with most of the lines between them left out:
every kind of line in that log that mentions a warning, a few of each, and never the whole log. Their paths are the
GitHub runner's checkout (/Users/runner/work/TextMouth/TextMouth), which belongs to no Mac.
"""

# Train 1209-1622 (December 9, 2026) built main's tests, FR78 phase 4's among them, and its log holds their two Swift
# warnings, which the train passed and make check refused on December 10. Kept: Xcode's own DVTAssertions warning and
# Apple's request to report it, an exported build setting with WARNINGS in its name, the App Intents tool's warning,
# both Swift warnings with the notes the compiler prints beneath them, and seven of the log's XCTest runtime warnings
# in both forms (a file and a line, or <unknown>:0), one of them a second time, as the log repeats it.
TRAIN_1209_1622 = r"""
2026-12-09 22:39:49.003 xcodebuild[1995:9190] [MT] DVTAssertions: Warning in DVTiOSFrameworks/IDEiOSSupportCore/DVTiPhoneSimulator.m:661
Please file a bug at https://feedbackassistant.apple.com with this warning message and any useful information you can provide.
    export SWIFT_SUPPRESS_WARNINGS\=YES
2026-12-09 22:43:10.946 appintentsmetadataprocessor[8120:26438] warning: Metadata extraction skipped, no AppIntents.framework dependency found
/Users/runner/work/TextMouth/TextMouth/TextMouthProductionTests/FormattedMarkdownWriterTests.swift:758:9: warning: 'ended' mutated after capture by sendable closure
755 |         // Chapter 0's read waits until it is cancelled, or until the test
756 |         // ends, so that a read nothing cancels never outlives the test.
757 |         var ended = false
    |             `- note: variable defined here
758 |         defer { ended = true }
    |         `- warning: 'ended' mutated after capture by sendable closure
759 |         host.coordinator.reader?.structure = { index, _ in
    |                                              `- note: variable captured by sendable closure
760 |             started.append(index)
761 |             while index == 0, !ended {
    |                                `- note: capturing use
762 |                 if Task.isCancelled {
763 |                     cancelled.append(index)

/Users/runner/work/TextMouth/TextMouth/TextMouthProductionTests/FormattedMarkdownWriterTests.swift:795:9: warning: 'mayEnd' mutated after capture by sendable closure
792 |         defer { host.takeDown() }
793 |         // Chapter 1's read waits until the test lets it end.
794 |         var mayEnd = false
    |             `- note: variable defined here
795 |         defer { mayEnd = true }
    |         `- warning: 'mayEnd' mutated after capture by sendable closure
796 |         host.coordinator.reader?.structure = { index, _ in
    |                                              `- note: variable captured by sendable closure
797 |             while index == 1, !mayEnd { try? await Task.sleep(nanoseconds: 5_000_000) }
    |                                `- note: capturing use
798 |             return made.structure
799 |         }

/Users/runner/work/TextMouth/TextMouth/TextMouthProductionTests/AudioEditorLevelsTests.swift:62: warning: -[TextMouthProductionTests.AudioEditorLevelsTests testHeldMeasurementsLeaveTheCooperativePoolFree] : Thread running at User-initiated quality-of-service class waiting on a thread without a QoS class specified (base priority 0). Investigate ways to avoid priority inversions
<unknown>:0: warning: -[TextMouthProductionTests.AudioEngineBehaviorTests testAPlayerThatRaisesOnPlayLeavesTheEngineStopped] : [Internal] Thread running at User-interactive quality-of-service class waiting on a lower QoS thread running at Default quality-of-service class. Investigate ways to avoid priority inversions
/Users/runner/work/TextMouth/TextMouth/TextMouthProductionTests/LibraryCopyReaderTests.swift:37: warning: -[TextMouthProductionTests.LibraryCopyReaderTests testComparingCloudFoldersChangesNothingAndAsksTheDriveForNothing] : Thread running at User-interactive quality-of-service class waiting on a lower QoS thread running at Utility quality-of-service class. Investigate ways to avoid priority inversions
<unknown>:0: warning: -[TextMouthProductionTests.LibraryCopyReaderTests testComparingCloudFoldersChangesNothingAndAsksTheDriveForNothing] : Thread running at User-initiated quality-of-service class waiting on a lower QoS thread running at Utility quality-of-service class. Investigate ways to avoid priority inversions
/Users/runner/work/TextMouth/TextMouth/TextMouthProductionTests/LibraryTitleTypingTests.swift:319: warning: -[TextMouthProductionTests.LibraryTitleTypingTests testLettersTypedInTheSearchFieldReachTheField] : Conflicting constraints detected: (
/Users/runner/work/TextMouth/TextMouth/TextMouthProductionTests/LibraryTitleTypingTests.swift:319: warning: -[TextMouthProductionTests.LibraryTitleTypingTests testLettersTypedInTheSearchFieldReachTheField] : Conflicting constraints detected: (
<unknown>:0: warning: -[TextMouthProductionTests.PageImageReaderTests testAnOpaqueHEICIsReadOnce] : This method should not be called on the main thread as it may lead to UI unresponsiveness.
/Users/runner/work/TextMouth/TextMouth/TextMouthProductionTests/PageImageReaderTests.swift:29: warning: -[TextMouthProductionTests.PageImageReaderTests testAnOpaqueHEICIsReadOnce] : [Internal] Thread running at User-interactive quality-of-service class waiting on a lower QoS thread running at Default quality-of-service class. Investigate ways to avoid priority inversions
"""[1:]

# Train 1210-0415 (December 10, 2026): a passing train with no Swift warning in its log, and three XCTest runtime
# warnings. Its tree (3d44bb499) still held FR78's two warnings, but its build was incremental (133 SwiftCompile lines
# against train 1209-1622's 2,332) and did not compile their file, and xcodebuild prints a file's warnings only when it
# compiles that file. Kept: Apple's request to report a warning of Xcode's, that DVTAssertions warning, the compile of
# the app's file the train's branch changed, the App Intents tool's warning, and the three runtime warnings with the
# test output around them.
TRAIN_1210_0415 = r"""
Please file a bug at https://feedbackassistant.apple.com with this warning message and any useful information you can provide.
2026-12-10 09:18:00.697 xcodebuild[1987:9947] [MT] DVTAssertions: Warning in DVTiOSFrameworks/IDEiOSSupportCore/DVTiPhoneSimulator.m:661
SwiftCompile normal arm64 Compiling\ AudioPitchTap.swift /Users/runner/work/TextMouth/TextMouth/TextMouth/Services/AudioPitchTap.swift (in target 'TextMouth' from project 'TextMouth')
2026-12-10 09:19:14.358 appintentsmetadataprocessor[5151:19036] warning: Metadata extraction skipped, no AppIntents.framework dependency found
AUDIO_ENGINE_START_ENDED: for a play after 8 ms
SPEECH_PLAYER_EXCEPTION: AVAudioEngineTestRaise: player did not see an IO cycle
<unknown>:0: warning: -[TextMouthProductionTests.AudioEngineBehaviorTests testAPlayerThatRaisesOnPlayLeavesTheEngineStopped] : [Internal] Thread running at User-interactive quality-of-service class waiting on a lower QoS thread running at Default quality-of-service class. Investigate ways to avoid priority inversions
Test Case '-[TextMouthProductionTests.AudioEngineBehaviorTests testAPlayerThatRaisesOnPlayLeavesTheEngineStopped]' passed (0.289 seconds).
Test Case '-[TextMouthProductionTests.AudioEngineBehaviorTests testAPlayerThatRaisesOnResetDoesNotEndTheApp]' started (Iteration 1 of 3).
AUDIO_ENGINE_START_BEGAN: for a play
AUDIO_ENGINE_START_ENDED: for a play after 9 ms
SPEECH_PLAYER_EXCEPTION: AVAudioEngineTestRaise: player did not see an IO cycle
<unknown>:0: warning: -[TextMouthProductionTests.AudioEngineBehaviorTests testAPlayerThatRaisesOnResetDoesNotEndTheApp] : [Internal] Thread running at User-interactive quality-of-service class waiting on a lower QoS thread running at Default quality-of-service class. Investigate ways to avoid priority inversions
Test Case '-[TextMouthProductionTests.AudioEngineBehaviorTests testAPlayerThatRaisesOnResetDoesNotEndTheApp]' passed (0.272 seconds).
Test Case '-[TextMouthProductionTests.AudioEngineBehaviorTests testAPlayerThatRaisesOnResumeLeavesTheEnginePaused]' started (Iteration 1 of 3).
AUDIO_ENGINE_START_BEGAN: for a play
AUDIO_ENGINE_START_ENDED: for a play after 5 ms
SPEECH_PLAYER_EXCEPTION: AVAudioEngineTestRaise: player did not see an IO cycle
<unknown>:0: warning: -[TextMouthProductionTests.AudioEngineBehaviorTests testAPlayerThatRaisesOnResumeLeavesTheEnginePaused] : [Internal] Thread running at User-interactive quality-of-service class waiting on a lower QoS thread running at Default quality-of-service class. Investigate ways to avoid priority inversions
Test Case '-[TextMouthProductionTests.AudioEngineBehaviorTests testAPlayerThatRaisesOnResumeLeavesTheEnginePaused]' passed (0.138 seconds).
"""[1:]

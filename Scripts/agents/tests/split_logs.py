"""split_logs.py: excerpts of train logs in which the app's own log lines cut other lines in two (TL48, TL71).

Each excerpt is copied from a train's log as GitHub's runner wrote it, with nothing changed but what its comment says.
The app's lines and XCTest's lines go into one output, and the two can meet in the middle of a line; app_log_lines.py
puts such lines back together, and every reader of a log's test lines reads the log through it.
"""

# The app's line that cut train 1205-1453's result line (TL48). That train's log is no longer kept and the issue quotes the
# line with its words cut short, so the words are those the same line has in full in the logs of December 13, 2026.
VOICES = ("2026-12-05 20:12:24.782009+0000 TextMouth[17934:61462] [VoiceDBClient] Error fetching voices: "
          "DecodingError.dataCorrupted: Data was corrupted. Debug description: Invalid container metadata for "
          "_UnkeyedDecodingContainer, found keyedGraphEncodingNodeID. Using fallback voices.\n")

# Train 1205-1453's ios-ui.log, lines 17388 to 17390 (TL48): the test passed, and the runner called it unfinished.
TL48_NAME = "KF8ReviewFixTests.testANavigationDocumentReadsAsItDoesWithTheEPUBTypePrefixCalibreStrips"
TL48 = ("Test Case '-[TextMouthiOSTests.KF8ReviewFixTests testANavigationDocumentReadsAsItDoesWithTheEPUBTypePrefixCalibreStrips]' started.\n"
        "Tes" + VOICES +
        "t Case '-[TextMouthiOSTests.KF8ReviewFixTests testANavigationDocumentReadsAsItDoesWithTheEPUBTypePrefixCalibreStrips]' passed (0.025 seconds).\n")
# The same lines put back together: the app's line first, then the test's.
TL48_REJOINED = (TL48.split("\n", 1)[0] + "\n" + VOICES +
                 "Test Case '-[TextMouthiOSTests.KF8ReviewFixTests testANavigationDocumentReadsAsItDoesWithTheEPUBTypePrefixCalibreStrips]' passed (0.025 seconds).\n")

# Train 1213-1651's run.log, lines 93835 to 93840: a whole FigAirPlay line cut the class's module name, and the passed
# test was missing from the shard's count.
WINDOW_FOCUS_NAME = "WindowFocusPolicyTests.testEmptyBookmarkControlHasInteractiveFocusMetadata"
WINDOW_FOCUS = (
    "Test Case '-[TextMouthProductionTests.WindowFocusPolicyTests testEmptyBookmarkControlHasInteractiveFocusMetadata]' started (Iteration 1 of 3).\n"
    "2026-12-13 23:23:21.109813+0000 TextMouth[8703:367741] [] <<< FigReportingAgentRef >>> signalled err=-12005 at <>:1602\n"
    "2026-12-13 23:23:21.109830+0000 TextMouth[8703:367741] [] <<< FigReportingAgentRef >>> signalled err=-12005 at <>:1602\n"
    "2026-12-13 23:23:21.109842+0000 TextMouth[8703:367741] [] <<< FigPlayerModerator >>> signalled err=-17511 at <>:2110\n"
    "Test Case '-[TextMouthPro2026-12-13 23:23:21.110446+0000 TextMouth[8703:367741] [player] <<<< FigAirPlay_Route >>>> signalled err=-12860 at <>:696\n"
    "ductionTests.WindowFocusPolicyTests testEmptyBookmarkControlHasInteractiveFocusMetadata]' passed (0.001 seconds).\n")

# Train 1213-0236's run.log, lines 17082 to 17093, with the eight whole lines between them left out: an app line cut inside
# its time stamp, and another cut inside its [pid:tid], each by a whole app line; the second's end came first.
CUT_INSIDE_STAMP_AND_ID = (
    "2026-12-13 07:47:42.4772026-12-13 07:47:42.481133+0000 TextMouth[25648:88927] [] <<< FigReportingAgentRef >>> signalled err=-12005 at <>:1602\n"
    "2026-12-13 07:47:42.484571+0000 TextMouth[25648:82026-12-13 07:47:42.487817+0000 TextMouth[25648:91220] [player] <<<< FigFilePlayer >>>> signalled err=-12864 at <>:10687\n"
    "6057] [] (Fig) signalled err=-12785 at <>:1576\n"
    "500+0000 TextMouth[25648:91245] [] <<< FigReportingAgentRef >>> signalled err=-12005 at <>:1602\n")
# The two app lines the cuts were made in, whole again.
STAMP_LINE = "2026-12-13 07:47:42.477500+0000 TextMouth[25648:91245] [] <<< FigReportingAgentRef >>> signalled err=-12005 at <>:1602\n"
ID_LINE = "2026-12-13 07:47:42.484571+0000 TextMouth[25648:86057] [] (Fig) signalled err=-12785 at <>:1576\n"

# Lines in which a whole test or suite line landed inside an app line's process or [pid:tid], from four logs put one after
# another: trains 1213-0012, 1213-0410 and 1213-1237 (a line each) and 1213-2038 (two lines: the app line's end came
# next). Each is read where it stands, and nothing moves.
INSIDE_AN_APP_LINE = (
    "2026-12-13 05:45:34.288228+0000 TexTest Case '-[TextMouthProductionTests.PlaybackFuzzTests testMultiFileAudioBookSurvivesRandomOperations]' passed (13.236 seconds).\n"
    "2026-12-13 09:49:23.336032+0000 TextMouth[20844:31721Test Case '-[TextMouthProductionTests.PlaybackFuzzTests testTextBookSurvivesRandomOperations]' started (Iteration 1 of 3).\n"
    "2026-12-13 18:31:03.431951+0000 TextMouth[15126:383451]Test Suite 'WordDocumentComparisonTests' started at 2026-12-13 18:31:03.447.\n"
    "2026-12-14 01:52:11.870438+0000 TextMouth[Test Case '-[TextMouthProductionTests.AudioRouteMonitoringTests testNoCachedDeviceDoesNotTreatAnUnrelatedListChangeAsDisconnect]' passed (0.001 seconds).\n"
    "16417:72919] [player] <<<< FigFilePlayer >>>> signalled err=-12864 at <>:10687\n")

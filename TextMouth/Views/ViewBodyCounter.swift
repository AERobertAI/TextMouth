import Foundation

/// Counts how many times SwiftUI evaluates the bodies of the views that
/// record themselves here, by name, so the hosted tests can check how much
/// of the interface one publish redraws: a list and its rows, a reader's
/// sheets, a settings pane (PERF27, PERF28, PERF30).
///
/// A view records itself on the first line of its body,
/// `let _ = ViewBodyCounter.record("BookRow")`. Debug builds and the Mac
/// candidate's hosted tests keep the counts. The shipping app compiles
/// every call to nothing.
@MainActor
enum ViewBodyCounter {
    #if DEBUG || TEXTMOUTH_COUNT_VIEW_BODIES
    /// Body evaluations so far, by the name each view records.
    private static var counts: [String: Int] = [:]
    #endif

    /// Notes one evaluation of the body of the view called `name`.
    @inline(__always)
    static func record(_ name: String) {
        #if DEBUG || TEXTMOUTH_COUNT_VIEW_BODIES
        counts[name, default: 0] += 1
        #endif
    }

    /// How many times the body of the view called `name` has been evaluated
    /// in this process. Always 0 in the shipping app.
    static func count(of name: String) -> Int {
        #if DEBUG || TEXTMOUTH_COUNT_VIEW_BODIES
        return counts[name, default: 0]
        #else
        return 0
        #endif
    }
}

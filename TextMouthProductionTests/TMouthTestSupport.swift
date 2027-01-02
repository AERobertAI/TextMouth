import TextMouthBase
import XCTest
@testable import TextMouth

/// What one run of a command that the app answers gave.
struct TMouthRun: Equatable {
    var status: Int32 = 0
    var output = ""
    var errors = ""
    var questions: [String] = []
    /// How often TextMouth was brought to the front.
    var timesInFront = 0
}

extension XCTestCase {
    /// Runs `tmouth` with `arguments` in this process. Something of the test's
    /// own answers in the place of the TextMouth that runs: nothing looks for
    /// the real one, or opens it.
    /// - Parameters:
    ///   - folder: Where the app's side listens, for a test its own.
    ///   - lines: What the listener types at each question, and then the end of
    ///     the input. Nil where there is no terminal.
    ///   - adjust: Changes the command, or what it finds, before it runs.
    ///   - answer: The app's side.
    @MainActor
    func runTMouth(
        _ arguments: [String], listeningIn folder: URL, typing lines: [String?]? = nil,
        adjust: (inout TMouth, AppCaller) -> Void = { _, _ in }, answer: @escaping AppChannelListener.Answer
    ) throws -> TMouthRun {
        let listener = try XCTUnwrap(AppChannelListener(in: folder, answer: answer))
        defer { listener.stop() }
        var run = TMouthRun()
        var command = TMouth(
            output: { run.output += String(decoding: $0, as: UTF8.self) }, diagnostic: { run.errors += $0 }, input: nil
        )
        command.isWatched = false
        command.ask = lines.map { lines in
            var left = lines
            return { question in
                run.questions.append(question)
                return left.isEmpty ? nil : left.removeFirst()
            }
        }
        let caller = AppCaller()
        caller.folder = folder
        caller.presence = { .open }
        caller.openApp = { inFront, done in
            XCTAssertTrue(inFront, "opened TextMouth")
            run.timesInFront += 1
            done(nil)
        }
        caller.isInterrupted = { false }
        // On a busy Mac no "Waiting for TextMouth." gets among the lines to
        // compare. After half a minute the wait is over all the same.
        let start = ProcessInfo.processInfo.systemUptime
        caller.clock = { ProcessInfo.processInfo.systemUptime - start < 30 ? 0 : AppCaller.patience }
        // Both sides share this process, so a wait gives the app its turn. Only
        // a command reads without writing, not the app that it asks.
        func takeTurn(_ seconds: TimeInterval) {
            TextMouthRuntime.$isTerminalCommand.withValue(false) { spinMainRunLoop(for: seconds) }
        }
        caller.pause = { takeTurn(0.01) }
        caller.hasAnswer = { app in
            takeTurn(0.005)
            return app.isReady(within: 0)
        }
        command.caller = { caller }
        adjust(&command, caller)
        run.status = command.run(arguments)
        return run
    }
}

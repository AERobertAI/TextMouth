/// Ways to change a copy of a value inside a closure, each with whether the original stayed as it was.
///
/// Swift's optimizer let such a change reach the original too (B374). Only an optimized build shows it, so this file is
/// used twice: by `CopyInClosureTests`, which a release candidate runs on such a build, and by
/// Scripts/agents/tests/test_size_settings.py, which makes a program of its own from it with a release build's settings
/// in a few seconds. For that it uses nothing but Swift's own library.
///
/// Each way is a function that isn't inlined, and calls one that isn't: the fault needs both, and a value made in the
/// function that copies it.
enum CopyInClosureWays {
    /// The ways in which the copy or the original isn't what it should be: none, in a sound build.
    /// - Parameter number: Any small number the compiler can't foresee, or it could work the answers out itself.
    static func wrong(with number: Int) async -> [String] {
        let ways: [(name: String, isRight: Bool)] = [
            ("an array", array(number)),
            ("an array in a throwing closure", arrayInAThrowingClosure(number)),
            ("an array changed by its buffer", arrayByItsBuffer(number)),
            ("an array out of a tuple", arrayOutOfATuple(number)),
            ("an array in a struct", arrayInAStruct(number)),
            ("a contiguous array", contiguousArray(number)),
            ("a value with storage of its own", stored(number)),
            ("an optional one", optionalStored(number)),
            ("one in an async closure", await storedInAnAsyncClosure(number)),
        ]
        return ways.filter { !$0.isRight }.map(\.name)
    }

    /// A value that takes storage of its own when it is changed while another has the same, as `Boxed` and `Book` do.
    private struct Stored {
        /// What the copies share.
        final class Storage {
            var number: Int
            init(_ number: Int) { self.number = number }
        }

        private var storage: Storage

        init(_ number: Int) { storage = Storage(number) }

        var number: Int { storage.number }

        mutating func add() {
            if !isKnownUniquelyReferenced(&storage) { storage = Storage(storage.number) }
            storage.number += 1
        }
    }

    /// A struct with an array among its fields.
    private struct Listed {
        var numbers: [Int]
        var name = "numbers"
    }

    // MARK: - Those Who Call the Closure

    @inline(never) private static func run(_ work: () -> Void) { work() }

    @inline(never) private static func runThrowing(_ work: () throws -> Void) rethrows { try work() }

    @inline(never) private static func runLater(_ work: () async -> Void) async {
        await Task.yield()
        await work()
    }

    // MARK: - The Ways

    @inline(never) private static func array(_ number: Int) -> Bool {
        let original = [number, number]
        var copy = original
        run { copy[0] += 1 }
        return original[0] == number && copy[0] == number + 1
    }

    @inline(never) private static func arrayInAThrowingClosure(_ number: Int) -> Bool {
        let original = [number, number]
        var copy = original
        runThrowing { copy[0] += 1 }
        return original[0] == number && copy[0] == number + 1
    }

    @inline(never) private static func arrayByItsBuffer(_ number: Int) -> Bool {
        let original = [number, number]
        var copy = original
        run { copy.withUnsafeMutableBufferPointer { $0[0] += 1 } }
        return original[0] == number && copy[0] == number + 1
    }

    @inline(never) private static func arrayOutOfATuple(_ number: Int) -> Bool {
        let original = (numbers: [number, number], name: "numbers")
        var copy = original.numbers
        run { copy[0] += 1 }
        return original.numbers[0] == number && copy[0] == number + 1
    }

    @inline(never) private static func arrayInAStruct(_ number: Int) -> Bool {
        let original = Listed(numbers: [number, number])
        var copy = original
        run { copy.numbers[0] += 1 }
        return original.numbers[0] == number && copy.numbers[0] == number + 1
    }

    @inline(never) private static func contiguousArray(_ number: Int) -> Bool {
        let original: ContiguousArray = [number, number]
        var copy = original
        run { copy[0] += 1 }
        return original[0] == number && copy[0] == number + 1
    }

    @inline(never) private static func stored(_ number: Int) -> Bool {
        let original = Stored(number)
        var copy = original
        run { copy.add() }
        return original.number == number && copy.number == number + 1
    }

    @inline(never) private static func optionalStored(_ number: Int) -> Bool {
        let original: Stored? = Stored(number)
        var copy = original
        run { copy?.add() }
        return original?.number == number && copy?.number == number + 1
    }

    @inline(never) private static func storedInAnAsyncClosure(_ number: Int) async -> Bool {
        let original = Stored(number)
        var copy = original
        await runLater { copy.add() }
        return original.number == number && copy.number == number + 1
    }
}

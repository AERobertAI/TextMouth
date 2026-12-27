import XCTest
@testable import TextMouthBase

/// A `Boxed` property keeps its value behind one reference, which copies share until one of them is written (R08).
/// These tests pin what a plain property promises and a boxed one must keep: a changed copy leaves the original
/// alone, equality and the hash are the value's own, and the stored JSON is the plain struct's, byte for byte.
final class BoxedTests: XCTestCase {
    /// A value with something to change in place, and a date, which a JSON coder writes by a strategy of its own.
    fileprivate struct Inner: Codable, Hashable, Sendable {
        var words = ["one"]
        var count = 1
        var date = Date(timeIntervalSince1970: 1_700_000_000)
    }

    /// A stored type with boxed properties: a value, an optional one, and a date by itself.
    fileprivate struct Holder: Codable, Hashable, Sendable {
        @Boxed var inner = Inner()
        @Boxed var note: Inner? = nil
        @Boxed var date = Date(timeIntervalSince1970: 1_600_000_000)
        var name = "name"
    }

    /// The same type without boxes, whose JSON the boxed one must write and read.
    fileprivate struct Plain: Codable, Hashable, Sendable {
        var inner = Inner()
        var note: Inner? = nil
        var date = Date(timeIntervalSince1970: 1_600_000_000)
        var name = "name"
    }

    // MARK: - Copy on Write

    /// Changing a copy leaves the original as it was, whether the copy takes a new value, has a nested one changed in
    /// place, has it changed through an optional, or is handed to a function that changes it.
    func testChangingACopyLeavesTheOriginalAsItWas() {
        let original = Holder(note: Inner())
        let untouched = Holder(note: Inner())
        let changes: [(name: String, apply: (inout Holder) -> Void)] = [
            ("a new value", { $0.inner = Inner(words: ["two"]) }),
            ("a nested value", { $0.inner.count = 2 }),
            ("an array in place", { $0.inner.words.append("two") }),
            ("through an optional", { $0.note?.words.append("two") }),
            ("an inout call", { Self.change(&$0.inner) }),
            ("no value", { $0.note = nil }),
        ]

        for change in changes {
            var copy = original
            XCTAssertTrue(copy.sharesBoxes(with: original), "a copy shares its boxes until it is written")
            change.apply(&copy)

            XCTAssertEqual(original, untouched, change.name)
            XCTAssertNotEqual(copy, original, change.name)
            XCTAssertFalse(copy.sharesBoxes(with: original), change.name)
        }
    }

    /// Changing the original leaves its copy as it was: the rule holds from either side.
    func testChangingTheOriginalLeavesItsCopyAsItWas() {
        var original = Holder()
        let copy = original
        original.inner.words = ["changed"]

        XCTAssertEqual(copy.inner.words, ["one"])
        XCTAssertEqual(original.inner.words, ["changed"])
    }

    /// A write through inout still changes the copy if the call throws after it writes.
    func testAThrowKeepsTheChangesToTheCopy() {
        struct Stop: Error {}

        /// Append a word, then end the write by unwinding the accessor.
        func appendThenThrow(_ words: inout [String]) throws {
            words.append("two")
            throw Stop()
        }

        let original = Boxed(wrappedValue: ["one"])
        var copy = original
        XCTAssertThrowsError(try appendThenThrow(&copy.wrappedValue))
        XCTAssertEqual(copy.wrappedValue, ["one", "two"])
        XCTAssertEqual(original.wrappedValue, ["one"])
    }

    /// A write to a value nobody shares changes it where it is: a box is copied only when it is shared.
    func testAWriteToAnUnsharedValueKeepsItsBox() {
        var holder = Holder()
        let box = ObjectIdentifier(holder.innerBox)
        holder.inner.count = 5
        Self.change(&holder.inner)

        XCTAssertEqual(ObjectIdentifier(holder.innerBox), box)
    }

    // MARK: - Equality and Hashing

    /// Values built apart are equal and hash alike when what they hold is equal, whichever boxes they are in, and a
    /// difference in a boxed value makes them unequal.
    func testEqualityAndTheHashAreTheValuesOwn() {
        let first = Holder(note: Inner())
        var second = Holder(note: Inner())
        XCTAssertFalse(first.sharesBoxes(with: second), "the two must be in boxes of their own, or this proves nothing")
        XCTAssertEqual(first, second)
        XCTAssertEqual(first.hashValue, second.hashValue)

        second.note?.count = 7
        XCTAssertNotEqual(first, second)
    }

    /// A shared box must still ask the value. A floating-point NaN is unequal even to a copy of itself.
    func testSharingABoxDoesNotMakeNaNEqual() {
        let first = Boxed(wrappedValue: Double.nan)
        let copy = first
        XCTAssertNotEqual(first, copy)
    }

    // MARK: - Stored JSON

    /// The JSON of a type with boxed properties is the plain type's, byte for byte, by a coder with a date strategy
    /// too: a box adds no level and no key, and a nil is left out.
    func testTheJSONIsThePlainTypes() throws {
        for strategy in [JSONEncoder.DateEncodingStrategy.deferredToDate, .iso8601] {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            encoder.dateEncodingStrategy = strategy
            XCTAssertEqual(try encoder.encode(Holder()), try encoder.encode(Plain()))
            XCTAssertEqual(try encoder.encode(Holder(note: Inner())), try encoder.encode(Plain(note: Inner())))
        }
        let text = String(decoding: try JSONEncoder().encode(Holder()), as: UTF8.self)
        XCTAssertFalse(text.contains("note"), "a nil is left out of the file")
    }

    /// What the plain type wrote is read into boxes unchanged, and an optional one's missing or null key is nil.
    func testThePlainTypesJSONIsReadIntoBoxes() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let whole = try encoder.encode(Plain(inner: Inner(words: ["read"], count: 3), note: Inner()))
        XCTAssertEqual(try decoder.decode(Holder.self, from: whole), Holder(inner: Inner(words: ["read"], count: 3), note: Inner()))

        let missing = try encoder.encode(Plain())
        XCTAssertNil(try decoder.decode(Holder.self, from: missing).note)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: missing) as? [String: Any])
        object["note"] = NSNull()
        XCTAssertNil(try decoder.decode(Holder.self, from: JSONSerialization.data(withJSONObject: object)).note)
    }

    /// A value that cannot be read, or a missing one that is not optional, throws the error the plain type throws: the
    /// app's readers tell damage from absence by it.
    func testAValueThatCannotBeReadThrowsAsThePlainTypeDoes() throws {
        let encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(Plain())) as? [String: Any])
        for damage in ["inner", "note", "date"] {
            var object = encoded
            object[damage] = ["words": 5]
            assertSameError(try JSONSerialization.data(withJSONObject: object), damage)
        }
        for missing in ["inner", "date"] {
            var object = encoded
            object[missing] = nil
            assertSameError(try JSONSerialization.data(withJSONObject: object), "no \(missing)")
        }

        // A string of the right kind can still fail the decoder's own date check.
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var badDate = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(Plain())) as? [String: Any])
        badDate["date"] = "later"
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        assertSameError(try JSONSerialization.data(withJSONObject: badDate), "invalid ISO date", decoder: decoder)
    }

    // MARK: - Helpers

    /// Changes a value it is handed, as a mutating method of the app's stored types does.
    private static func change(_ inner: inout Inner) {
        inner.words = ["changed"]
        inner.count += 1
    }

    /// Asserts that reading `data` fails for the boxed and the plain type with the same words, which name the kind of
    /// the error and its place.
    private func assertSameError(
        _ data: Data, _ name: String, decoder: JSONDecoder = JSONDecoder(), file: StaticString = #filePath, line: UInt = #line
    ) {
        var boxed = "read", plain = "read"
        do { _ = try decoder.decode(Holder.self, from: data) } catch { boxed = "\(error)" }
        do { _ = try decoder.decode(Plain.self, from: data) } catch { plain = "\(error)" }
        XCTAssertEqual(boxed, plain, name, file: file, line: line)
        XCTAssertNotEqual(plain, "read", name, file: file, line: line)
    }
}

// MARK: - Looking at the Boxes

private extension BoxedTests.Holder {
    /// The box of `inner`, to tell whether a write copied it.
    var innerBox: Boxed<BoxedTests.Inner>.Box { _inner.box }

    /// Whether this holder and `other` share every box: true for a copy that nothing has written since.
    func sharesBoxes(with other: Self) -> Bool {
        _inner.box === other._inner.box && _note.box === other._note.box && _date.box === other._date.box
    }
}

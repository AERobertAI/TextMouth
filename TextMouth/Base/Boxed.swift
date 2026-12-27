/// A value kept in one shared box, so that whatever holds it copies one
/// reference. The value itself is copied only when a box that two holders
/// share is written (copy on write, as `Array` does).
///
/// A boxed property behaves as a plain one: changing a copy never changes the
/// original, also through a nested value or an `inout` call, and equality,
/// hashing, and the stored JSON are the value's own. What the box saves is
/// code. A type that holds a struct of thirty strings and dates copies and
/// destroys each of the thirty by code written out for that type, and so does
/// every type that holds that one; behind a box each has one reference to
/// copy (audit C13, R08).
///
/// Put it before a property that many types reach through its holder and that
/// is mostly passed on or read once: a debug build copies the whole value to
/// read one field of it. A field read in a loop stays a plain one.
///
/// Public, as almost nothing else here is: the optimizer of Swift 6.4 looks
/// into another module's inlinable code only when it is public, and through a
/// `package` box the shipped app too would copy the whole value to read one
/// field.
@propertyWrapper
public struct Boxed<Value: Sendable>: Sendable {
    /// The box.
    ///
    /// `@unchecked Sendable`: a box that two `Boxed` values can reach is never
    /// written. The one place that writes a box, `wrappedValue`'s `_modify`,
    /// first gives its own `Boxed` another when the box is shared, and a box
    /// one `Boxed` holds is written only through that `Boxed`, a struct,
    /// which only one thread at a time may write.
    @usableFromInline
    final class Box: @unchecked Sendable {
        /// The value. Swift need not check at run time that its accesses don't
        /// overlap: only the one `Boxed` that holds this box writes it, so an
        /// overlap here is an overlap of accesses to that `Boxed`, and those
        /// are checked.
        @exclusivity(unchecked) @usableFromInline var value: Value

        /// Holds `value`.
        @inlinable init(_ value: Value) {
            self.value = value
        }
    }

    /// The box this value is in, which every copy shares until one is written.
    @usableFromInline var box: Box

    /// Puts a value in a box of its own.
    @inlinable public init(wrappedValue: Value) {
        box = Box(wrappedValue)
    }

    /// The value: read where it is, and written in place once the box is this
    /// copy's own.
    @inlinable public var wrappedValue: Value {
        _read { yield box.value }
        _modify {
            if !isKnownUniquelyReferenced(&box) { leaveSharedBox() }
            yield &box.value
        }
    }

    /// Moves to a box of its own, with a copy of the value. Never inlined, so
    /// that each place that writes a value holds a call and not the copy.
    @inlinable @inline(never) mutating func leaveSharedBox() {
        box = Box(box.value)
    }
}

extension Boxed: Equatable where Value: Equatable {
    /// Compare the values even in a shared box. A floating-point NaN is unequal to itself.
    @inlinable public static func == (lhs: Boxed, rhs: Boxed) -> Bool {
        lhs.wrappedValue == rhs.wrappedValue
    }
}

extension Boxed: Hashable where Value: Hashable {
    /// The value's own hash.
    @inlinable public func hash(into hasher: inout Hasher) {
        hasher.combine(wrappedValue)
    }
}

// MARK: - Coding

// Swift's synthesized coding reads and writes a wrapped property through its
// wrapper. A box is nothing a file knows of, so each of these passes the value
// through. The two for keyed optional properties leave a nil out of the file
// and take a missing key for nil, as for an optional without a box.

extension Boxed: Codable where Value: Codable {
    /// Reads the value, in the decoder's own way for a date or an address.
    public init(from decoder: Decoder) throws {
        self.init(wrappedValue: try decoder.singleValueContainer().decode(Value.self))
    }

    /// Writes the value, in the encoder's own way for a date or an address.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(wrappedValue)
    }
}

extension KeyedDecodingContainer {
    /// Read a required field through its key. A single-value container can
    /// report a different coding path for a malformed ISO date.
    package func decode<Value: Decodable>(_ type: Boxed<Value>.Type, forKey key: Key) throws -> Boxed<Value> {
        Boxed(wrappedValue: try decode(Value.self, forKey: key))
    }

    /// A boxed optional property: nil when its key is missing or null.
    package func decode<Value: Decodable>(_ type: Boxed<Value?>.Type, forKey key: Key) throws -> Boxed<Value?> {
        Boxed(wrappedValue: try decodeIfPresent(Value.self, forKey: key))
    }
}

extension KeyedEncodingContainer {
    /// A boxed optional property: left out of the file when it is nil.
    package mutating func encode<Value: Encodable>(_ value: Boxed<Value?>, forKey key: Key) throws {
        try encodeIfPresent(value.wrappedValue, forKey: key)
    }
}

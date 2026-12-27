/// Exact Unicode-scalar comparisons on `String`, for edits, renames, and
/// file-write checks that must notice a normalization-only change (B339).
///
/// Swift's `==` treats canonically equivalent strings as equal (for example,
/// a composed "é" and an "e" with a combining acute), so comparing user-typed
/// text or stored metadata with `==` hides a change that only alters how an
/// accent is stored.
package extension String {
    /// Whether this string and `other` hold the exact same Unicode scalars,
    /// without treating canonically equivalent spellings as equal.
    func hasSameSpelling(as other: String) -> Bool {
        unicodeScalars.elementsEqual(other.unicodeScalars)
    }
}

package extension Optional where Wrapped == String {
    /// Whether two optional strings are both nil or hold the exact same
    /// Unicode scalars (`String.hasSameSpelling(as:)`).
    func hasSameSpelling(as other: String?) -> Bool {
        switch (self, other) {
        case (nil, nil): true
        case (let lhs?, let rhs?): lhs.hasSameSpelling(as: rhs)
        default: false
        }
    }
}

extension BinaryInteger {
    /// ASCII digits for file formats and stored keys, independent of locale.
    /// Keep every digit, and count a minus sign in the width if present.
    @inlinable
    package func zeroPadded(toDigits width: Int, hexadecimal: Bool = false) -> String {
        let digits = String(self, radix: hexadecimal ? 16 : 10, uppercase: true)
        let count = digits.utf8.count
        guard width > count else { return digits }
        return String(repeating: "0", count: width - count) + digits
    }
}

import Foundation

// TextMouth's six libraries (Base, Archives, Parsers, Feeds, Search, Export) are built without Swift's reflection
// metadata (SWIFT_REFLECTION_METADATA_LEVEL = none, December 6, 2026), which saves about 280 KB of each app. The
// standard library prints an enum's case, a struct's fields, and an error held as `any Error` by reading that
// metadata, so without it `"\(RARError.truncated)"` prints `RARError` and a plain enum prints `Plain(rawValue: 1)`.
// The debug log and the tests read such text, so each library type that is printed this way writes its own text,
// exactly the text the metadata gave, with the two protocols below.

/// An enum that prints its own cases, so that its text does not need the reflection metadata the libraries are built
/// without. A conforming type writes `description` as Swift's reflection wrote a case in `print` and in string
/// interpolation: the case's name, then, for a case with a value, the value in parentheses as `String(reflecting:)`
/// prints it (`damaged(TextMouthArchives.RARError.Damage.header)`, `compression(version: 20)`, `method("SPARC")`);
/// `debugDescription`, which is what `String(reflecting:)` and the elements of an array or a dictionary print, is that
/// text with the type's qualified name and a dot before it (`TextMouthArchives.RARError.damaged(...)`).
///
/// A type whose cases are all plain and whose raw values are their names conforms to `NamedCase` instead, which
/// writes `description` itself.
package protocol SelfDescribingCase: CustomStringConvertible, CustomDebugStringConvertible {}

extension SelfDescribingCase {
    /// `description` with the type's module-qualified name, and a dot, before it: how Swift's debug printing writes an
    /// enum's case (`TextMouthArchives.RARError.Damage.header`). A type's name is kept by the compiler apart from the
    /// reflection metadata, so it is read the same way with the metadata off.
    package var debugDescription: String {
        "\(String(reflecting: Self.self)).\(description)"  // l10n: no (log text)
    }
}

/// An enum of plain cases (none with a value) whose raw values are `String`s, left as the compiler writes them: the
/// case's own name. Its `description` is the raw value, which is the name Swift's reflection printed for the case.
package protocol NamedCase: SelfDescribingCase, RawRepresentable where RawValue == String {}

extension NamedCase {
    /// The case's name, as reflection printed it.
    package var description: String { rawValue }
}

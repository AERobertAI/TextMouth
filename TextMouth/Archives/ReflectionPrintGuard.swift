// The reflection-print guard of Archives (December 6, 2026; research/SWIFT-REFLECTION-LIBRARIES-2026-12-05.md, "A guard").
//
// Archives is built without Swift's reflection metadata (SWIFT_REFLECTION_METADATA_LEVEL = none), so a value that
// the standard library prints by reflection (an enum with no description of its own, a struct, an error held as
// `any Error`) prints as its bare type name in the shipped app, whatever it showed in a build that had the metadata.
// A string interpolation reaches that printing through the standard library's unconstrained
// `appendInterpolation<T>(_:)`; a type that is `CustomStringConvertible` (or `TextOutputStreamable`) is
// interpolated by its own text through a more specific overload and never gets here.
//
// This overload has the same signature, so it shadows the standard library's in this module (a module's own
// declaration wins over an imported one), and it is deprecated, so the compiler warns at every interpolation that
// would print by reflection. The Debug settings of the libraries' template (project.yml's TextMouthModuleLibrary)
// make that warning an error (`-Werror DeprecatedDeclaration`), and so does Scripts/ios/typecheck.py. The fix at
// each such place is to give the type its own `description` (`SelfDescribingCase`, `NamedCase`), or, for an error
// held as `any Error`, to say `String(describing:)`, which says outright that the text is the runtime type's own.
//
// Debug only: Release has none of it. Every module of the build carries its own copy; a unit-test bundle, which
// sees all of them through `@testable` imports, carries a copy of its own that settles which one a call means.
#if DEBUG
extension DefaultStringInterpolation {
    /// Appends `value` as the standard library would, and makes the compiler say where.
    @available(*, deprecated, message: "this library has no reflection metadata: give the type a description (SelfDescribingCase), or print a field")  // l10n: no (a compiler message for a developer)
    mutating func appendInterpolation<T>(_ value: T) {
        appendLiteral(String(describing: value))
    }
}
#endif

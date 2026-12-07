// The reflection-print resolver of TextMouthProductionTests (December 6, 2026; research/SWIFT-REFLECTION-LIBRARIES-2026-12-05.md, "A guard").
//
// Each library of the app carries a deprecated copy of the standard library's unconstrained
// `appendInterpolation<T>(_:)` in Debug, which makes a print by reflection an error there (see, for one,
// TextMouth/Base/ReflectionPrintGuard.swift). A test file that imports two libraries with `@testable` sees two
// copies of the same signature, and the compiler fails with "failed to produce diagnostic for expression" until
// the test's own module has one, which a module's own declaration then settles: this is it. It is not deprecated
// here, since a test prints most values by reflection on purpose (an optional, an app type, an assertion's
// message), about 1,200 interpolations at the time of writing, and the gate counts every Swift warning; it prints
// as the standard library does. A library's type that a test prints this way prints its bare name, since the
// libraries are built without reflection metadata, so a test that reads such a type's text fails, as a
// printed value that shipped would.
#if DEBUG
extension DefaultStringInterpolation {
    /// Appends `value` as the standard library would; the one copy the bundle's files see.
    mutating func appendInterpolation<T>(_ value: T) {
        appendLiteral(String(describing: value))
    }
}
#endif

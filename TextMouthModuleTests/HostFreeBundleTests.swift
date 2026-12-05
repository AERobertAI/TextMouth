import XCTest

/// The host-free bundle's own check (TL43): its tests run in XCTest's process, with no app in it.
///
/// TextMouthModuleTests holds the Mac tests that need nothing of the app, those of the modules under TextMouth/
/// (FR76). project.yml gives the bundle no test host (no TEST_HOST and no BUNDLE_LOADER), so it starts in a moment
/// and no test can lean on the app's state or its launch. A test host added to it by mistake would load TextMouth.app
/// into the process, and its classes with it: this class then fails, before any module's test could pass only
/// because the app was there.
final class HostFreeBundleTests: XCTestCase {
    /// The app's delegate class is not in the process, so TextMouth.app is not this bundle's host.
    func testTheAppIsNotLoadedIntoTheBundlesProcess() {
        XCTAssertNil(NSClassFromString("TextMouth.AppDelegate"),
                     "TextMouth.app is loaded into the host-free bundle's process: has the bundle been given a test host?")
    }
}

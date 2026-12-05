import XCTest
@testable import TextMouthBase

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

    /// The process has a sandbox of its own, as the app hosting the other bundle has, so a module's code that writes
    /// where the user's data would be (the braille tables' unpacking, for one) writes into the sandbox, never into the
    /// user's home or library.
    ///
    /// TextMouthRuntime (in TextMouthBase) takes the sandbox when XCTest names its configuration in the process
    /// (`XCTestConfigurationFilePath`), which it does in XCTest's own process too. If that ever stopped, the runtime
    /// would be the app's, with the user's real home: this test fails then, and no test that writes may move here
    /// until it passes again.
    func testTheProcessRunsInASandboxOfItsOwn() {
        let runtime = TextMouthRuntime.current
        XCTAssertTrue(runtime.isHostedTest,
                      "The host-free bundle's process has no sandbox: XCTest did not name its configuration here")
        // The sandbox is a folder of the temporary directory, named for this process (TextMouthRuntime.detect).
        let temporary = FileManager.default.temporaryDirectory.path
        XCTAssertTrue(runtime.homeDirectory.path.hasPrefix(temporary + "/"),
                      "The host-free bundle's home, \(runtime.homeDirectory.path), is outside the temporary directory")
    }

    /// The bundle's principal class (ModuleTestBundle) registered the sandbox's cleanup, which saw the bundle start:
    /// so the run sweeps ended processes' sandboxes and removes its own as it finishes.
    func testThePrincipalClassRegisteredTheSandboxCleanup() {
        XCTAssertTrue(HostedSandboxCleanup.shared.sawBundleStart,
                      "HostedSandboxCleanup never saw the bundle start: is INFOPLIST_KEY_NSPrincipalClass set in project.yml?")
    }
}

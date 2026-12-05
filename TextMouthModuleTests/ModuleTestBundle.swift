import XCTest

/// The host-free bundle's principal class, named by INFOPLIST_KEY_NSPrincipalClass in project.yml. XCTest makes one
/// instance when it loads the bundle, before any test runs, so it registers what watches the whole run: the cleanup of
/// this process's sandbox (HostedSandboxCleanup, the hosted bundle's file, which this bundle compiles by path), as the
/// hosted bundle's TextMouthTestBundle does, so that no run of these tests leaves its sandbox in the temporary
/// directory.
final class ModuleTestBundle: NSObject {
    override init() {
        super.init()
        XCTestObservationCenter.shared.addTestObserver(HostedSandboxCleanup.shared)
    }
}

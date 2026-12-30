import AppKit
import SwiftUI

extension View {
    /// Opens the window that this is the content of where and as large as it was left (B385). SwiftUI itself forgets that for
    /// windows that don't come back at a launch, as TextMouth's don't (B384).
    func keepsWindowFrame() -> some View {
        background(KeptWindowFrame())
    }
}

/// The invisible view that finds the window.
private struct KeptWindowFrame: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { KeptWindowFrameView() }
    func updateNSView(_ view: NSView, context: Context) {}
}

/// Gives its window the frame saved under the window's identifier, in which SwiftUI numbers the windows of a scene.
///
/// SwiftUI places a window between the two moments here, and writes that place over the saved one. So the saved frame is
/// taken at once, which SwiftUI then uses for the size, and set again as the window shows. From then on AppKit saves every
/// change of it.
final class KeptWindowFrameView: NSView {
    /// How the window was left, until it shows.
    private var left: NSRect?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        guard let window, let name = window.identifier?.rawValue else { return }
        left = window.setFrameUsingName(name) ? window.frame : nil
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowShowsOrHides), name: NSWindow.didChangeOcclusionStateNotification, object: window
        )
    }

    @objc private func windowShowsOrHides() {
        guard let window, let name = window.identifier?.rawValue, window.occlusionState.contains(.visible) else { return }
        NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        // On macOS 14 SwiftUI goes on doing all this, under the same name.
        guard window.frameAutosaveName.isEmpty else { return }
        if let left { window.setFrame(left, display: true) }
        window.saveFrame(usingName: name)
        window.setFrameAutosaveName(name)
    }
}

import SwiftUI
import AppKit

/// Anything that should only do work while the Vitals panel is on screen.
protocol PanelVisibilityAware: AnyObject {
    func panelVisibilityChanged(_ isVisible: Bool)
}

extension View {
    /// Tells each monitor when the Vitals panel is shown or hidden, so they can
    /// stop all work (and save battery) while you're not looking at it.
    func reportsPanelVisibility(to monitors: [any PanelVisibilityAware]) -> some View {
        background(PanelVisibilityTracker(monitors: monitors))
    }
}

/// Invisible helper view that watches the window the panel lives in.
private struct PanelVisibilityTracker: NSViewRepresentable {
    let monitors: [any PanelVisibilityAware]

    func makeNSView(context: Context) -> TrackingView {
        let view = TrackingView()
        view.monitors = monitors
        return view
    }

    func updateNSView(_ nsView: TrackingView, context: Context) {}

    final class TrackingView: NSView {
        var monitors: [any PanelVisibilityAware] = []
        private var observers: [NSObjectProtocol] = []
        private var lastReported: Bool?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach { NotificationCenter.default.removeObserver($0) }
            observers.removeAll()

            if let window {
                // macOS posts these when the panel is shown or hidden ("occlusion"),
                // and when it becomes the active window. Either one triggers a check.
                let names = [NSWindow.didChangeOcclusionStateNotification, NSWindow.didBecomeKeyNotification]
                for name in names {
                    observers.append(NotificationCenter.default.addObserver(
                        forName: name, object: window, queue: .main
                    ) { [weak self] _ in
                        MainActor.assumeIsolated { self?.checkVisibility() }
                    })
                }
            }
            checkVisibility()
        }

        private func checkVisibility() {
            report()
            // Look once more after the window has finished showing or hiding.
            DispatchQueue.main.async { [weak self] in self?.report() }
        }

        private func report() {
            let visible = window?.isVisible ?? false
            guard visible != lastReported else { return }
            lastReported = visible
            monitors.forEach { $0.panelVisibilityChanged(visible) }
        }

        // Never catch clicks meant for the rows on top of it.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

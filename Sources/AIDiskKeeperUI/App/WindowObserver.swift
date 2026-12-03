import AppKit
import SwiftUI

/// Reports the hosting window's width, and keeps a default or restored frame on the visible screen.
struct WindowObserver: NSViewRepresentable {
    let onWidth: @MainActor (CGFloat) -> Void

    func makeNSView(context: Context) -> ObserverView { ObserverView(onWidth: onWidth) }
    func updateNSView(_ view: ObserverView, context: Context) { view.onWidth = onWidth }

    final class ObserverView: NSView {
        var onWidth: @MainActor (CGFloat) -> Void
        private var tokens: [any NSObjectProtocol] = []

        init(onWidth: @escaping @MainActor (CGFloat) -> Void) {
            self.onWidth = onWidth
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            tokens.forEach(NotificationCenter.default.removeObserver)
            tokens = []
            guard let window else { return }
            let center = NotificationCenter.default
            tokens.append(center.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.report() }
            })
            tokens.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.fitToScreen() }
            })
            // After this layout pass: the restored frame is applied, and pane changes don't re-enter layout.
            DispatchQueue.main.async { [weak self] in self?.fitToScreen() }
        }

        private func fitToScreen() {
            guard let window else { return }
            if !window.styleMask.contains(.fullScreen), let visible = (window.screen ?? NSScreen.main)?.visibleFrame {
                let frame = MainWindow.clamped(window.frame, to: visible)
                if frame != window.frame { window.setFrame(frame, display: true) }
            }
            report()
        }

        private func report() {
            // Not during the resize's own layout pass: changing panes there is how constraint loops start.
            DispatchQueue.main.async { [weak self] in
                guard let self, let width = self.window?.frame.width else { return }
                self.onWidth(width)
            }
        }
    }
}

import SwiftUI
import AppKit

/// A local event monitor sees every window. Attach a non-interactive view so
/// each view can identify its own window.
public struct ScrollStepMonitor: NSViewRepresentable {
    let accepts: @MainActor (Int?, Int?) -> Bool
    let step: @MainActor (Int) -> Void

    public init(accepts: @escaping @MainActor (Int?, Int?) -> Bool, step: @escaping @MainActor (Int) -> Void) {
        self.accepts = accepts
        self.step = step
    }

    public func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.start(view: view)
        return view
    }

    // The owner of an outgoing view must stay fixed throughout its exit transition.
    // Query live state from the model inside the original callbacks.
    public func updateNSView(_ nsView: NSView, context: Context) {}

    public static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.stop()
    }

    public func makeCoordinator() -> Coordinator { Coordinator(self) }

    @MainActor
    public final class Coordinator {
        let monitor: ScrollStepMonitor
        init(_ monitor: ScrollStepMonitor) { self.monitor = monitor }

        private var token: Any?
        private var accumulated: CGFloat = 0
        private var lastStep = Date.distantPast

        func start(view: NSView) {
            token = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self, weak view] event in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    guard self.monitor.accepts(view?.window?.windowNumber, event.window?.windowNumber)
                    else {
                        self.accumulated = 0
                        return
                    }
                    if let step = self.step(for: event) {
                        self.monitor.step(step)
                    }
                }
                return event
            }
        }

        func stop() {
            if let token { NSEvent.removeMonitor(token) }
            token = nil
        }

        private func step(for event: NSEvent) -> Int? {
            guard event.momentumPhase.isEmpty else { return nil }
            if event.phase == .began { accumulated = 0 }
            let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 14
            guard abs(delta) > abs(event.scrollingDeltaX) else { return nil }
            accumulated += delta
            let now = Date.now
            guard abs(accumulated) > 36, now.timeIntervalSince(lastStep) > 0.45 else { return nil }
            lastStep = now
            defer { accumulated = 0 }
            return accumulated < 0 ? 1 : -1
        }
    }
}

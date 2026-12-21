import AppKit
import MediaIndex
import SwiftUI
import UniformTypeIdentifiers

// AppKit supports a pasteboard writer per resource. A Live Photo must leave as two
// file URLs, with copy as the only offered drag operation even on the same volume.
struct FileDragSource: NSViewRepresentable {
    let item: MediaItem
    var enabled = true
    var swipeEnabled = false
    /// Controls drawn on top that keep their own presses (a song's scrubber), by a point in
    /// the window's SwiftUI space.
    var keepOut: (@MainActor (CGPoint) -> Bool)? = nil
    func makeNSView(context: Context) -> Source { Source() }
    func updateNSView(_ view: Source, context: Context) {
        view.files = enabled ? Self.files(item) : []
        view.swipeEnabled = swipeEnabled
        view.keepOut = keepOut
    }

    /// The files a drag carries, each with the type its picture comes from: the type's icon,
    /// never the file's own, which a page, a link or a bundle could supply.
    static func files(_ item: MediaItem) -> [(url: URL, type: UTType)] {
        item.urls.enumerated().map { i, url in
            (url, Classifier.contentType(url, isPackage: i == 0 && item.primary.stamp.isPackage) ?? .data)
        }
    }
    static func dismantleNSView(_ view: Source, coordinator: ()) { view.removeMonitor() }

    final class Source: NSView, NSDraggingSource {
        var files: [(url: URL, type: UTType)] = []
        var swipeEnabled = false
        var keepOut: (@MainActor (CGPoint) -> Bool)?
        /// Draws a type's icon.
        var icon: (UTType) -> NSImage = { NSWorkspace.shared.icon(for: $0) }
        private var monitor: Any?
        private(set) var start: CGPoint?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeMonitor()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
                let handled = MainActor.assumeIsolated { self?.handle(event) ?? false }
                return handled ? nil : event
            }
        }

        func removeMonitor() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            start = nil
        }

        /// Whether a press at this window point could start an export: on this view, and not on
        /// controls that keep their own presses.
        func pressBegins(at windowPoint: CGPoint) -> Bool {
            guard !files.isEmpty, visibleRect.contains(convert(windowPoint, from: nil)) else { return false }
            let height = window?.contentView?.bounds.height ?? 0
            return keepOut?(CGPoint(x: windowPoint.x, y: height - windowPoint.y)) != true
        }

        func draggingItems(at point: CGPoint) -> [NSDraggingItem] {
            files.enumerated().map { i, file in
                let item = NSDraggingItem(pasteboardWriter: file.url as NSURL)
                let offset = CGFloat(i) * 9
                item.setDraggingFrame(CGRect(x: point.x - 24 + offset, y: point.y - 24 + offset, width: 48, height: 48),
                                      contents: icon(file.type))
                return item
            }
        }

        private func handle(_ event: NSEvent) -> Bool {
            guard event.window === window, !files.isEmpty, !isHiddenOrHasHiddenAncestor else { start = nil; return false }
            let point = convert(event.locationInWindow, from: nil)
            if event.type == .leftMouseDown {
                start = pressBegins(at: event.locationInWindow) ? point : nil
            } else if event.type == .leftMouseUp { start = nil }
            else if let origin = start, hypot(origin.x - point.x, origin.y - point.y) > 6 {
                start = nil
                // Horizontal drags on the open image are swipes. Option always exports files.
                if swipeEnabled, !event.modifierFlags.contains(.option),
                   abs(point.x - origin.x) > abs(point.y - origin.y) { return false }
                beginDraggingSession(with: draggingItems(at: point), event: event, source: self)
                return true
            }
            return false
        }
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
    }
}

import AppKit
import PDFKit

extension ViewerModel {
    /// The live document preview holds keyboard focus.
    var previewFocused: Bool {
        guard let view = previewView, let responder = view.window?.firstResponder as? NSView else { return false }
        return responder === view || responder.isDescendant(of: view)
    }

    /// Whether a point in the window's SwiftUI space lands on the open song's controls.
    func musicPanelContains(_ point: CGPoint) -> Bool { musicPanelFrame?.contains(point) ?? false }

    /// A drag starting here belongs to what's under it, a live preview or a song's controls,
    /// not to the deck.
    func dragOnControls(_ point: CGPoint) -> Bool { previewContains(point) || musicPanelContains(point) }

    /// Whether a point in the window's SwiftUI space (top-left origin) lands on the live preview.
    private func previewContains(_ point: CGPoint) -> Bool {
        guard let view = previewView, let content = view.window?.contentView, !view.isHiddenOrHasHiddenAncestor else { return false }
        let windowPoint = CGPoint(x: point.x, y: content.bounds.height - point.y)
        return view.convert(view.bounds, to: nil).contains(windowPoint)
    }

    /// The focused preview has something selected to copy: text in a text view or a PDF, or
    /// whatever its own Copy command says it can copy.
    var previewSelection: Bool {
        guard previewFocused, let responder = previewView?.window?.firstResponder else { return false }
        if let text = responder as? NSTextView { return text.selectedRange().length > 0 }
        var view = responder as? NSView
        while let current = view, current !== previewView {
            if let pdf = current as? PDFView { return !(pdf.currentSelection?.string ?? "").isEmpty }
            view = current.superview
        }
        guard let target = NSApp.target(forAction: #selector(NSText.copy(_:)), to: nil, from: nil) as? NSMenuItemValidation else { return false }
        return target.validateMenuItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
    }

    /// A focused preview gets its own keys, straight to it, so a bare-key menu item can't take
    /// them first; Esc gives keyboard focus back to the deck. Command and Control combinations
    /// still go to the menus.
    func routeToPreview(_ event: NSEvent, in window: NSWindow) -> Bool {
        guard previewFocused, event.modifierFlags.intersection([.command, .control]).isEmpty else { return false }
        if Keystroke(event) == .escape { window.makeFirstResponder(nil) } else { window.sendEvent(event) }
        notePreviewFocus()
        return true
    }

    /// Keeps the menus' copy of preview focus in step with the window's first responder.
    func watchFocus() {
        focusWatch = window?.observe(\.firstResponder, options: [.new]) { [weak self] _, _ in
            // Focus can move inside a view update (a preview being taken away); note it after.
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.notePreviewFocus() } }
        }
    }

    /// The preview is going away: it gives up the keyboard, and the menus hear of it.
    func previewGone(_ view: NSView) {
        if let window = view.window, let responder = window.firstResponder as? NSView, responder.isDescendant(of: view) {
            window.makeFirstResponder(nil)
        }
        if previewView === view { previewView = nil }
        DispatchQueue.main.async { MainActor.assumeIsolated { self.notePreviewFocus() } }
    }

    /// Keeps the observable copy of preview focus current, so menus follow it.
    func notePreviewFocus() {
        let focused = previewFocused
        if previewHasFocus != focused { previewHasFocus = focused }
    }

    /// The pointer is over the live document preview, so scrolling and swiping are its own.
    func overPreview(_ event: NSEvent) -> Bool {
        guard let view = previewView, view.window === event.window, !view.isHiddenOrHasHiddenAncestor else { return false }
        return view.bounds.contains(view.convert(event.locationInWindow, from: nil))
    }

    /// Whether a window point (AppKit's, from the bottom) lands on the open Info panel.
    func overInfo(_ windowPoint: CGPoint) -> Bool {
        guard let frame = infoPanelFrame, let height = window?.contentView?.bounds.height else { return false }
        return frame.contains(CGPoint(x: windowPoint.x, y: height - windowPoint.y))
    }
}

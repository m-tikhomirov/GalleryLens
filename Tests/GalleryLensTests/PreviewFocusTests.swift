import AppKit
import Foundation
import Testing
import UniformTypeIdentifiers
@testable import MediaIndex
@testable import GalleryLens

@Suite struct PreviewFocusTests {
    /// With a document preview focused, Copy copies its selection if there is one and the file if
    /// not, and Esc gives the keyboard back to the deck.
    @MainActor @Test func aFocusedPreviewCopiesItsSelectionAndLetsGo() throws {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        let text = NSTextView(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
        text.string = "The light here is unreal."
        try #require(window.contentView).addSubview(text)
        let m = sectionModel([sectionItem("paper.pdf", .document)])
        m.previewView = text
        try #require(window.makeFirstResponder(text))
        #expect(m.previewFocused && !m.previewSelection)
        text.setSelectedRange(NSRange(location: 4, length: 5))
        #expect(m.previewSelection)
        let escape = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                   windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                                                   charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        #expect(m.routeToPreview(escape, in: window))
        #expect(!m.previewFocused && !m.previewHasFocus)
    }

    /// Focus that arrives without a click (Tab) and leaves without Esc (another section, a rescan
    /// taking the document away) still reaches the menus.
    @MainActor @Test func previewFocusFollowsTheResponderChain() async throws {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        let text = NSTextView(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
        try #require(window.contentView).addSubview(text)
        let m = sectionModel([sectionItem("paper.pdf", .document), sectionItem("a.jpg", .still)])
        m.window = window
        m.watchFocus()
        m.previewView = text
        try #require(window.makeFirstResponder(text))
        try await eventually { m.previewHasFocus }
        #expect(m.previewHasFocus)
        // Another section, and the card's preview is taken down without Esc.
        m.setFilter(.photos)
        text.removeFromSuperview()
        try await eventually { !m.previewHasFocus }
        #expect(!m.previewHasFocus && !m.previewFocused)

        // The same through the host's own teardown, with the view still in the window.
        let again = NSTextView(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
        try #require(window.contentView).addSubview(again)
        m.previewView = again
        try #require(window.makeFirstResponder(again))
        try await eventually { m.previewHasFocus }
        #expect(m.previewHasFocus)
        m.previewGone(again)
        try await eventually { !m.previewHasFocus }
        #expect(!m.previewHasFocus && m.previewView == nil && window.firstResponder !== again)
    }
}

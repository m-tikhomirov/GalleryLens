import AppKit
import Foundation
import Testing
import UniformTypeIdentifiers
@testable import MediaIndex
@testable import GalleryLens

@Suite struct InputTests {
    /// Over the Info panel the wheel scrolls its rows; on the veil around it, it still steps.
    @MainActor @Test func theWheelScrollsInfoButStepsOnTheVeil() throws {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 860, height: 600), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.setFrameOrigin(.zero)
        let m = sectionModel([sectionItem("a.jpg", .still), sectionItem("b.jpg", .still), sectionItem("c.jpg", .still)])
        m.window = window
        m.activate(try #require(m.filtered.first))
        // The panel, in the window's SwiftUI space (from the top).
        m.infoPanelFrame = CGRect(x: 480, y: 94, width: 360, height: 412)
        // Wheel events carry screen points; the window sits at the screen's origin.
        func wheel(atSwiftUI point: CGPoint) throws -> NSEvent {
            let event = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -12, wheel2: 0, wheel3: 0))
            let screen = CGDisplayBounds(CGMainDisplayID()).height
            event.location = CGPoint(x: point.x, y: screen - (600 - point.y))
            return try #require(NSEvent(cgEvent: event))
        }
        let first = m.selectedID
        #expect(m.overInfo(CGPoint(x: 600, y: 300)) && !m.overInfo(CGPoint(x: 200, y: 300)))
        #expect(!m.scroll(try wheel(atSwiftUI: CGPoint(x: 600, y: 300))))
        #expect(m.selectedID == first)
        #expect(m.scroll(try wheel(atSwiftUI: CGPoint(x: 200, y: 300))))
        #expect(m.selectedID != first)
        // Without a panel, nothing is held back.
        m.infoPanelFrame = nil
        #expect(m.scroll(try wheel(atSwiftUI: CGPoint(x: 600, y: 300))))
    }

    @Test func swipeHasOneStepPerGesture() {
        var swipe = NavigationSwipe()
        #expect(swipe.consume(dx: -17, dy: 1, phase: .began, time: 0) == nil)
        #expect(swipe.consume(dx: -25, dy: -9, phase: .changed, time: 0.01) == 1)
        #expect(swipe.consume(dx: -74, dy: 6, phase: .changed, time: 0.02) == nil)
        #expect(swipe.consume(dx: -60, dy: 0, phase: [], momentum: .changed, time: 0.04) == nil)
        #expect(swipe.discrete(dx: -1, dy: 0, time: 0.09) == nil)
        #expect(swipe.consume(dx: 41, dy: 1, phase: .began, time: 0.18) == -1)
        #expect(swipe.discrete(dx: -1, dy: 0, time: 0.88) == 1)
        #expect(swipe.consume(dx: 15, dy: 0, phase: [], time: 1.2) == nil)
        #expect(swipe.consume(dx: 25, dy: 0, phase: [], time: 1.26) == -1)
    }

    @MainActor @Test func carouselControls() throws {
        let reader = Recorder()
        let model = ViewerModel(preferences: Preferences(ephemeral: true), deck: PhotoDeck { await reader.image($0) })
        let items = (0..<6).map { makePhoto($0) }
        model.replace(items)
        model.activate(items[0])
        defer { model.stop() }
        func key(_ code: UInt16, _ text: String) throws {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                      timestamp: 0, windowNumber: 0, context: nil, characters: text,
                                                      charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
            #expect(model.key(event))
        }
        for (code, text): (UInt16, String) in [(123,""),(126,""),(0,"a"),(13,"w"),(40,"k"),(123,"")] {
            let position = model.position
            try key(code, text)
            #expect(model.position == (position + items.count - 1) % items.count && model.direction == -1)
        }
        for (code, text): (UInt16, String) in [(124,""),(125,""),(2,"d"),(1,"s"),(38,"j")] {
            let position = model.position
            try key(code, text)
            #expect(model.position == (position + 1) % items.count && model.direction == 1)
        }
        model.finishDrag(CGSize(width: -100, height: 5))
        #expect(model.position == 0 && model.direction == 1)
        model.finishDrag(CGSize(width: 10, height: 30))
        #expect(model.position == 0)
        model.actualSize()
        model.finishDrag(CGSize(width: 90, height: 0))
        #expect(model.position == 0 && model.zoom.active)
        model.fit()
        model.startSlideshow()
        try key(35, "p")
        try key(123, "")
        #expect(model.position == 5 && model.slideshow?.paused == true && model.direction == -1)
        // Space is full screen now, in the slideshow as on the stage; it no longer steps back.
        try key(49, " ")
        #expect(model.position == 5 && model.fullScreen && model.slideshow != nil)
        try key(49, " ")
        #expect(!model.fullScreen)
        model.finishDrag(CGSize(width: -90, height: 5))
        #expect(model.position == 0 && model.slideshow?.paused == true)
        model.finishDrag(CGSize(width: 110, height: -5))
        #expect(model.position == 5 && model.slideshow?.paused == true)
        model.endSlideshow()
        #expect(model.position == 5 && model.onStage)
    }

    /// What the window's event monitor does with each kind of event, in order: middle-click
    /// scrolling takes its press first, the other buttons pass, a window in the background takes
    /// only the wheel and only in the gallery, ⌘= zooms only where zoom applies, and a text view
    /// with the focus keeps its keys.
    @MainActor @Test func eventsRouteInOrder() throws {
        let photos = (0..<6).map { makePhoto($0) }
        let m = bigModel()
        defer { m.stop() }
        m.replace(photos)
        let gallery = FakeGallery()
        gallery.takesAutoscroll = { $0.type == .otherMouseDown }
        m.gallery = gallery
        let frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        let background = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        let front = KeyWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                            context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        let wheel = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -3, wheel2: 0, wheel3: 0)
            .flatMap { NSEvent(cgEvent: $0) })
        let zoomIn = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0,
                                                  context: nil, characters: "=", charactersIgnoringModifiers: "=", isARepeat: false,
                                                  keyCode: 24))
        let middle = try mouse(.otherMouseDown), right = try mouse(.rightMouseDown), release = try mouse(.otherMouseUp)
        #expect(m.handle(middle, in: front))
        #expect(!m.handle(right, in: front) && !m.handle(release, in: front))
        // In the background, the wheel scrolls the gallery; keys, and the wheel on stage, pass. The
        // gallery eases the wheel only while smooth scrolling is on for every app (the Mac's own
        // setting, read and never changed here); with it off, the scroll view has the wheel.
        let eases = WheelGlide.enabled
        let first = m.selectedID
        #expect(m.handle(wheel, in: background) == eases && gallery.steps == (eases ? 1 : 0))
        #expect(!m.handle(keyDown(124), in: background) && m.selectedID == first)
        m.activate(photos[1])
        #expect(!m.handle(wheel, in: background) && gallery.steps == (eases ? 1 : 0))
        // ⌘= zooms a photo on stage, and nothing in the gallery.
        #expect(m.handle(zoomIn, in: front) && m.zoom.active)
        m.fit()
        m.closeStage()
        #expect(!m.handle(zoomIn, in: front) && !m.zoom.active)
        // A text view with the focus keeps the keys; without it, they go to the gallery.
        let text = NSTextView(frame: frame)
        front.contentView?.addSubview(text)
        front.makeFirstResponder(text)
        let selected = m.selectedID
        #expect(!m.handle(keyDown(124), in: front) && m.selectedID == selected)
        front.makeFirstResponder(nil)
        #expect(m.handle(keyDown(124), in: front) && m.selectedID != selected)
    }

    /// Every key in every context, as the keyboard has them: whether it's handled, and the
    /// state after it, each case from a fresh model. The table was taken from the code before
    /// its key handling was reorganized; it must not change.
    @MainActor @Test func everyKeyGoesWhereItsContextSays() async throws {
        let keys: [(name: String, code: UInt16, text: String, repeating: Bool)] = [
            ("esc", 53, "\u{1b}", false), ("space", 49, " ", false), ("space-held", 49, " ", true),
            ("left", 123, "\u{F702}", false), ("right", 124, "\u{F703}", false), ("up", 126, "\u{F700}", false),
            ("down", 125, "\u{F701}", false), ("a", 0, "a", false), ("d", 2, "d", false), ("w", 13, "w", false),
            ("s", 1, "s", false), ("k", 40, "k", false), ("j", 38, "j", false), ("i", 34, "i", false), ("p", 35, "p", false),
            ("m", 46, "m", false), ("home", 115, "\u{F729}", false), ("end", 119, "\u{F72B}", false),
            ("return", 36, "\r", false), ("enter", 76, "\u{3}", false), ("z", 6, "z", false),
        ]
        let photos = (0..<6).map { makePhoto($0) }
        let photo = file("photo.jpg", day: 1)
        let papers = (0..<1_200).map { file(String(format: "paper %04d.pdf", $0), .document, day: 2) }
        // Each context: a fresh model in it, and whether to wait for a sort to land before looking.
        let contexts: [(name: String, settles: Bool, make: () async throws -> ViewerModel)] = [
            ("empty", false, { photoModel([]) }),
            ("sheet", false, { let m = photoModel(photos); m.select(photos[1]); m.shortcuts = true; return m }),
            ("gallery", false, { let m = photoModel(photos); m.select(photos[1]); return m }),
            // The selection a fresh list gives, its first item: the arrows start at the edge.
            ("first", false, { photoModel(photos) }),
            ("stage", false, { let m = photoModel(photos); m.activate(photos[1]); return m }),
            ("zoomed", false, { let m = photoModel(photos); m.activate(photos[1]); m.actualSize(); return m }),
            ("slideshow", false, { let m = photoModel(photos); m.activate(photos[1]); m.startSlideshow(); return m }),
            ("opening", true, {
                let m = bigModel()
                m.native.timeout = .milliseconds(30)
                m.replace([photo] + papers)
                try await settle(m)
                m.preferences.info = false
                m.activate(papers[700])
                return m
            }),
        ]
        var seen: [String] = []
        for context in contexts {
            for key in keys {
                let m = try await context.make()
                defer { m.stop() }
                let gallery = FakeGallery()
                m.gallery = gallery
                if context.name == "opening" { try #require(m.opening != nil) }
                let handled = m.key(keyDown(key.code, key.text, repeating: key.repeating))
                if context.settles { try await settle(m) }
                var state = [handled ? "handled" : "passed"]
                if m.filter != .gallery { state.append(m.filter.rawValue) }
                if let id = m.selectedID { state.append(id) }
                if m.onStage { state.append("stage") }
                if m.fullScreen { state.append("full") }
                if let show = m.slideshow { state.append(show.paused ? "paused" : "playing") }
                if m.zoom.active { state.append("zoom") }
                if m.preferences.info { state.append("info") }
                if m.shortcuts { state.append("sheet") }
                if m.preferences.sound { state.append("sound") }
                if m.opening != nil { state.append("opening") }
                state += gallery.jumps.map { $0 ? "to-top" : "to-end" }
                let line = "\(context.name) \(key.name): \(state.joined(separator: " "))"
                seen.append(line)
                #expect(Self.keyTable.contains(line), "\(line)")
            }
        }
        #expect(seen.count == Self.keyTable.count)
    }

    private static let keyTable: Set<String> = [
        "empty esc: passed",
        "empty space: passed",
        "empty space-held: passed",
        "empty left: passed",
        "empty right: passed",
        "empty up: passed",
        "empty down: passed",
        "empty a: passed",
        "empty d: passed",
        "empty w: passed",
        "empty s: passed",
        "empty k: passed",
        "empty j: passed",
        "empty i: passed",
        "empty p: passed",
        "empty m: passed",
        "empty home: passed",
        "empty end: passed",
        "empty return: passed",
        "empty enter: passed",
        "empty z: passed",
        "sheet esc: handled asset1",
        "sheet space: handled asset1 sheet",
        "sheet space-held: handled asset1 sheet",
        "sheet left: handled asset1 sheet",
        "sheet right: handled asset1 sheet",
        "sheet up: handled asset1 sheet",
        "sheet down: handled asset1 sheet",
        "sheet a: handled asset1 sheet",
        "sheet d: handled asset1 sheet",
        "sheet w: handled asset1 sheet",
        "sheet s: handled asset1 sheet",
        "sheet k: handled asset1 sheet",
        "sheet j: handled asset1 sheet",
        "sheet i: handled asset1 sheet",
        "sheet p: handled asset1 sheet",
        "sheet m: handled asset1 sheet",
        "sheet home: handled asset1 sheet",
        "sheet end: handled asset1 sheet",
        "sheet return: handled asset1 sheet",
        "sheet enter: handled asset1 sheet",
        "sheet z: handled asset1 sheet",
        "gallery esc: passed asset1",
        "gallery space: handled asset1 stage full",
        "gallery space-held: handled asset1",
        "gallery left: handled asset0",
        "gallery right: handled asset2",
        "gallery up: handled asset0",
        "gallery down: handled asset5",
        "gallery a: handled asset0",
        "gallery d: handled asset2",
        "gallery w: handled asset0",
        "gallery s: handled asset5",
        "gallery k: passed asset1",
        "gallery j: passed asset1",
        "gallery i: handled asset1 stage info",
        "gallery p: passed asset1",
        "gallery m: passed asset1",
        "gallery home: handled asset1 to-top",
        "gallery end: handled asset1 to-end",
        "gallery return: handled asset1 stage",
        "gallery enter: handled asset1 stage",
        "gallery z: passed asset1",
        "first esc: passed asset0",
        "first space: handled asset0 stage full",
        "first space-held: handled asset0",
        "first left: handled asset0",
        "first right: handled asset1",
        "first up: handled asset0",
        "first down: handled asset4",
        "first a: handled asset0",
        "first d: handled asset1",
        "first w: handled asset0",
        "first s: handled asset4",
        "first k: passed asset0",
        "first j: passed asset0",
        "first i: handled asset0 stage info",
        "first p: passed asset0",
        "first m: passed asset0",
        "first home: handled asset0 to-top",
        "first end: handled asset0 to-end",
        "first return: handled asset0 stage",
        "first enter: handled asset0 stage",
        "first z: passed asset0",
        "stage esc: handled asset1",
        "stage space: handled asset1 stage full",
        "stage space-held: handled asset1 stage",
        "stage left: handled asset0 stage",
        "stage right: handled asset2 stage",
        "stage up: handled asset0 stage",
        "stage down: handled asset2 stage",
        "stage a: handled asset0 stage",
        "stage d: handled asset2 stage",
        "stage w: handled asset0 stage",
        "stage s: handled asset2 stage",
        "stage k: handled asset0 stage",
        "stage j: handled asset2 stage",
        "stage i: handled asset1 stage info",
        "stage p: passed asset1 stage",
        "stage m: passed asset1 stage",
        "stage home: passed asset1 stage",
        "stage end: passed asset1 stage",
        "stage return: passed asset1 stage",
        "stage enter: passed asset1 stage",
        "stage z: passed asset1 stage",
        "zoomed esc: handled asset1 stage",
        "zoomed space: handled asset1 stage full zoom",
        "zoomed space-held: handled asset1 stage zoom",
        "zoomed left: handled asset0 stage",
        "zoomed right: handled asset2 stage",
        "zoomed up: handled asset0 stage",
        "zoomed down: handled asset2 stage",
        "zoomed a: handled asset0 stage",
        "zoomed d: handled asset2 stage",
        "zoomed w: handled asset0 stage",
        "zoomed s: handled asset2 stage",
        "zoomed k: handled asset0 stage",
        "zoomed j: handled asset2 stage",
        "zoomed i: handled asset1 stage info",
        "zoomed p: passed asset1 stage zoom",
        "zoomed m: passed asset1 stage zoom",
        "zoomed home: passed asset1 stage zoom",
        "zoomed end: passed asset1 stage zoom",
        "zoomed return: passed asset1 stage zoom",
        "zoomed enter: passed asset1 stage zoom",
        "zoomed z: passed asset1 stage zoom",
        "slideshow esc: handled asset1 stage",
        "slideshow space: handled asset1 stage full playing",
        "slideshow space-held: handled asset1 stage playing",
        "slideshow left: handled asset0 stage playing",
        "slideshow right: handled asset2 stage playing",
        "slideshow up: handled asset0 stage playing",
        "slideshow down: handled asset2 stage playing",
        "slideshow a: handled asset0 stage playing",
        "slideshow d: handled asset2 stage playing",
        "slideshow w: handled asset0 stage playing",
        "slideshow s: handled asset2 stage playing",
        "slideshow k: handled asset0 stage playing",
        "slideshow j: handled asset2 stage playing",
        "slideshow i: handled asset1 stage info",
        "slideshow p: handled asset1 stage paused",
        "slideshow m: handled asset1 stage playing sound",
        "slideshow home: passed asset1 stage playing",
        "slideshow end: passed asset1 stage playing",
        "slideshow return: passed asset1 stage playing",
        "slideshow enter: passed asset1 stage playing",
        "slideshow z: passed asset1 stage playing",
        "opening esc: handled Documents paper 0700.pdf",
        "opening space: handled Documents paper 0700.pdf stage full",
        "opening space-held: handled Documents paper 0700.pdf stage",
        "opening left: handled Documents paper 0699.pdf stage",
        "opening right: handled Documents paper 0701.pdf stage",
        "opening up: handled Documents paper 0699.pdf stage",
        "opening down: handled Documents paper 0701.pdf stage",
        "opening a: handled Documents paper 0699.pdf stage",
        "opening d: handled Documents paper 0701.pdf stage",
        "opening w: handled Documents paper 0699.pdf stage",
        "opening s: handled Documents paper 0701.pdf stage",
        "opening k: handled Documents paper 0699.pdf stage",
        "opening j: handled Documents paper 0701.pdf stage",
        "opening i: handled Documents paper 0700.pdf stage info",
        "opening p: passed Documents paper 0700.pdf stage",
        "opening m: passed Documents paper 0700.pdf stage",
        "opening home: passed Documents paper 0700.pdf stage",
        "opening end: passed Documents paper 0700.pdf stage",
        "opening return: passed Documents paper 0700.pdf stage",
        "opening enter: passed Documents paper 0700.pdf stage",
        "opening z: passed Documents paper 0700.pdf stage"
    ]

}

/// Six photos (or none) on a model that decodes nothing and switches no real window.
@MainActor private func photoModel(_ items: [MediaItem]) -> ViewerModel {
    let model = ViewerModel(preferences: Preferences(ephemeral: true), deck: PhotoDeck { _ in nil })
    model.native.timeout = .milliseconds(30)
    model.replace(items)
    return model
}

/// A window that counts as the key one without ever showing.
private final class KeyWindow: NSWindow {
    override var isKeyWindow: Bool { true }
}

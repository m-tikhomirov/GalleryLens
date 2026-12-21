import AppKit

extension ViewerModel {
    func listen() {
        watchScreen()
        watchFocus()
        keyToken = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .scrollWheel, .swipe, .leftMouseDown, .rightMouseDown,
                                                               .otherMouseDown, .otherMouseUp]) { [weak self] event in
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard let self, let window = self.window, event.window === window else { return false }
                return self.handle(event, in: window)
            }
            return handled ? nil : event
        }
    }

    /// Where an event in this model's window goes, before AppKit has it: true when it went
    /// somewhere here, and goes no further.
    func handle(_ event: NSEvent, in window: NSWindow) -> Bool {
        // Middle-click scrolling takes its own press, and the click or Esc that ends it.
        if gallery?.autoscroll(event) == true { return true }
        if [.rightMouseDown, .otherMouseDown, .otherMouseUp].contains(event.type) { return false }
        // The wheel reaches a window in the background too, and the gallery eases it there.
        if !window.isKeyWindow { return event.type == .scrollWheel && !onStage && scroll(event) }
        if event.type == .scrollWheel || event.type == .swipe { return scroll(event) }
        if event.type == .leftMouseDown {
            // Focus moves on the click; read it once the click has been handled.
            DispatchQueue.main.async { [weak self] in self?.notePreviewFocus() }
            return false
        }
        if routeToPreview(event, in: window) { return true }
        if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "=", canZoom {
            zoomBy(1.25)
            return true
        }
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
              !(window.firstResponder is NSTextView) else { return false }
        return key(event)
    }

    func unlisten() {
        unwatchScreen()
        focusWatch = nil
        if let keyToken { NSEvent.removeMonitor(keyToken) }
        keyToken = nil
    }

    func key(_ event: NSEvent) -> Bool {
        let key = Keystroke(event)
        // The shortcuts sheet takes every key while it's open; Esc closes it.
        if shortcuts {
            if key == .escape { shortcuts = false }
            return true
        }
        guard !filtered.isEmpty else { return false }
        // Delete acts once a press: held, it would take one item after another.
        if key == .delete, event.isARepeat { return true }
        if opening != nil { return keyWhileOpening(key, repeating: event.isARepeat) }
        // Space is full screen: for the open item, or the selection straight from the gallery.
        // Holding it toggles once.
        if key == .space {
            if !event.isARepeat { if onStage { toggleFullScreen() } else { openFullScreen() } }
            return true
        }
        return onStage ? keyOnStage(key) : keyInGallery(key)
    }

    /// An item still opening (its section sorting) takes the keys meant for it: steps, full
    /// screen and Info wait for it, Esc lets it go.
    private func keyWhileOpening(_ key: Keystroke, repeating: Bool) -> Bool {
        switch key {
        case .escape: cancelOpening()
        case .space: if !repeating { noteOpeningFullScreen() }
        case .left, .up, .letter("k"): noteOpeningSteps(-1)
        case .right, .down, .letter("j"): noteOpeningSteps(1)
        case .letter("i"): preferences.info = true
        default: return false
        }
        return true
    }

    private func keyOnStage(_ key: Keystroke) -> Bool {
        switch key {
        case .escape: unwind()
        case .letter("i") where selected != nil: toggleInfo()
        case .left, .up, .letter("k"): stepFromFit(-1)
        case .right, .down, .letter("j"): stepFromFit(1)
        case .letter("p"):
            if let slideshow { slideshow.toggle() } else if canPlay { playback.toggle() } else { return false }
        case .letter("m") where canPlay || slideshow != nil: preferences.sound.toggle()
        case .delete where slideshow == nil:
            guard let selected else { return false }
            trash(selected)
        default: return false
        }
        return true
    }

    /// Esc on stage unwinds one step at a time: the zoom, full screen, the slideshow, the stage.
    private func unwind() {
        if zoom.active { fit() }
        else if fullScreen { leaveFullScreen() }
        else if slideshow != nil { endSlideshow() }
        else { closeStage() }
    }

    /// A step on stage lets go of a zoom first.
    private func stepFromFit(_ amount: Int) {
        if zoom.active { fit() }
        step(amount)
    }

    private func keyInGallery(_ key: Keystroke) -> Bool {
        switch key {
        case .left: move(-1)
        case .right: move(1)
        case .up: vertical(-1)
        case .down: vertical(1)
        case .home, .end: gallery?.jumpToEdge(top: key == .home)
        case .open, .letter("i"), .delete:
            guard let selected else { return false }
            switch key {
            case .open: activate(selected)
            case .delete: trash(selected)
            default: toggleInfo()
            }
        default: return false
        }
        return true
    }

    func scroll(_ event: NSEvent) -> Bool {
        // In the gallery a mouse wheel's steps are eased, unless smooth scrolling is turned off
        // for every app; a trackpad scrolls as it always has.
        if !onStage {
            guard event.type == .scrollWheel, !event.hasPreciseScrollingDeltas, event.scrollingDeltaY != 0,
                  event.scrollingDeltaX == 0, !shortcuts, WheelGlide.enabled else { return false }
            return gallery?.wheelStep(lines: event.scrollingDeltaY, at: event.locationInWindow) ?? false
        }
        guard !shortcuts, !overPreview(event) else { return false }
        // The wheel over Info scrolls its rows; on the veil around it, it still steps.
        if event.type == .scrollWheel, overInfo(event.locationInWindow) { return false }
        if event.type == .swipe {
            guard !zoom.active else { return false }
            if let delta = swipe.discrete(dx: event.deltaX, dy: event.deltaY, time: event.timestamp) { step(delta) }
            return true
        }
        let multiplier: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 14
        let dx = event.scrollingDeltaX * multiplier, dy = event.scrollingDeltaY * multiplier
        if zoom.active {
            zoom.pan(to: CGSize(width: zoom.offset.width + dx, height: zoom.offset.height + dy))
            return true
        }
        if let stepBy = swipe.consume(dx: dx, dy: dy, phase: event.phase, momentum: event.momentumPhase,
                                      time: event.timestamp) {
            step(stepBy)
        }
        return true
    }
}

/// Accumulate the two axes together so a diagonal trackpad gesture can never step twice.
struct NavigationSwipe {
    private var x: CGFloat = 0
    private var y: CGFloat = 0
    private var fired = false
    private var lastInput = -Double.infinity
    private var lastStep = -Double.infinity

    mutating func consume(dx: CGFloat, dy: CGFloat, phase: NSEvent.Phase,
                          momentum: NSEvent.Phase = [], time: TimeInterval) -> Int? {
        guard momentum.isEmpty else { return nil }
        if phase.contains(.began) || phase.contains(.mayBegin) || (phase.isEmpty && time - lastInput > 0.22) {
            x = 0
            y = 0
            fired = false
        }
        lastInput = time
        guard !fired, !phase.contains(.cancelled) else { return nil }
        x += dx
        y += dy
        guard max(abs(x), abs(y)) >= 36 else { return nil }
        fired = true
        lastStep = time
        return (abs(x) >= abs(y) ? x : y) < 0 ? 1 : -1
    }

    mutating func discrete(dx: CGFloat, dy: CGFloat, time: TimeInterval) -> Int? {
        guard time - lastStep > 0.25, dx != 0 || dy != 0 else { return nil }
        lastStep = time
        fired = true
        return (abs(dx) >= abs(dy) ? dx : dy) < 0 ? 1 : -1
    }
}

/// A key as the viewer reads it: the named keys by their codes, which every keyboard layout
/// shares; W, A, S and D as the arrows; any other key by its letter.
enum Keystroke: Equatable {
    case escape, space, left, right, up, down, home, end, open, delete, letter(String), other

    init(_ event: NSEvent) {
        if let named = Self.codes[event.keyCode] {
            self = named
        } else if let letter = event.charactersIgnoringModifiers?.lowercased() {
            self = Self.arrows[letter] ?? .letter(letter)
        } else {
            self = .other
        }
    }

    /// The named keys' codes: Esc, Space, the arrows, Home, End, Return, the keypad's Enter, and
    /// Delete and forward Delete.
    private static let codes: [UInt16: Keystroke] = [53: .escape, 49: .space, 123: .left, 124: .right, 126: .up, 125: .down,
                                                      115: .home, 119: .end, 36: .open, 76: .open, 51: .delete, 117: .delete]
    private static let arrows: [String: Keystroke] = ["a": .left, "d": .right, "w": .up, "s": .down]
}

/// Whether an event is a held key's repeat. Asked of a key press only: a menu chosen with the
/// mouse arrives as a mouse event, which has no repeat to ask about.
func isHeldKey(_ event: NSEvent?) -> Bool {
    event?.type == .keyDown && event?.isARepeat == true
}

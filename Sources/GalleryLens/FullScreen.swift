import AppKit

/// The window's own macOS full screen, behind a seam so tests and captures never move a
/// real window to another Space.
@MainActor struct WindowScreen {
    var isFullScreen: () -> Bool
    var toggle: () -> Void

    static let inert = WindowScreen(isFullScreen: { false }, toggle: {})

    static func of(_ window: NSWindow) -> WindowScreen {
        WindowScreen(isFullScreen: { [weak window] in window?.styleMask.contains(.fullScreen) ?? false },
                     toggle: { [weak window] in window?.toggleFullScreen(nil) })
    }
}

/// What the window itself is doing, apart from the item mode the user asked for.
struct NativeScreen {
    fileprivate enum Direction: Equatable { case entering, leaving }
    enum Phase { case idle, entering, leaving }

    /// One native transition: which way, whether it was asked for here, its attempt number,
    /// and the user's request count when it began (a request after that survives its end).
    fileprivate struct Transition: Equatable {
        let direction: Direction
        let ours: Bool
        let attempt: Int
        let baseline: Int
    }

    /// The transition in flight.
    fileprivate var current: Transition?
    /// The last transition its watchdog gave up on: its notification may still come late, and
    /// then it's recognised for what it was. Cleared when any newer transition begins.
    fileprivate var timedOut: Transition?
    /// Item full screen put the window into macOS full screen, so leaving takes it out.
    fileprivate(set) var owned = false
    /// The window refused the last request. It isn't asked again until the user asks anew.
    fileprivate(set) var failed = false
    /// A watchdog settled an exit the window made without telling us; its didExit may still
    /// come, and is then about that exit, not a new one.
    fileprivate var exitPending = false
    fileprivate(set) var attempt = 0
    /// Counts the user's requests.
    fileprivate var request = 0
    /// How long a transition may go without reporting back.
    var timeout = Duration.seconds(2)

    var phase: Phase {
        switch current?.direction {
        case .entering?: .entering
        case .leaving?: .leaving
        case nil: .idle
        }
    }
}

extension ViewerModel {
    /// Space and double-click on an open item.
    func toggleFullScreen() {
        if fullScreen { leaveFullScreen() } else { enterFullScreen() }
    }

    /// Each request is fresh: one that the window refused before may be tried once more.
    func enterFullScreen() {
        guard onStage, selected != nil, !fullScreen else { return }
        fullScreen = true
        native.failed = false
        native.request &+= 1
        reconcileScreen()
    }

    func leaveFullScreen() {
        guard fullScreen else { return }
        fullScreen = false
        native.failed = false
        native.request &+= 1
        if zoom.active { fit() }
        reconcileScreen()
    }

    /// A double click on the open item: full screen, as Space. With Option it zooms between
    /// fit and actual pixels at the click instead, where the item can zoom.
    func doubleClicked(option: Bool, at point: CGPoint = .zero) {
        if option, canZoom {
            if zoom.active { fit() } else { actualSize(at: point) }
        } else {
            toggleFullScreen()
        }
    }

    /// Space in the gallery opens the selection straight into full screen, as Quick Look does.
    func openFullScreen() {
        guard let selected else { return }
        // Already opening (its section sorting): it opens in full screen, steps kept.
        if opening == selected.id {
            noteOpeningFullScreen()
            return
        }
        activate(selected)
        if opening != nil { noteOpeningFullScreen() } else { enterFullScreen() }
    }

    /// The one place that moves the window. A request during a transition is only recorded;
    /// the transition's end comes back here and heads for the latest request.
    private func reconcileScreen() {
        guard native.current == nil else { return }
        let on = screen.isFullScreen()
        if fullScreen, !on, !native.failed {
            native.owned = true
            begin(.entering)
        } else if !fullScreen, on, native.owned {
            native.owned = false
            begin(.leaving)
        } else if !on {
            native.owned = false
        }
    }

    private func begin(_ direction: NativeScreen.Direction) {
        track(direction, ours: true)
        screen.toggle()
    }

    /// Every transition, ours or the user's, gets an attempt number and a watchdog: one that
    /// never reports back is settled from the window's real state.
    private func track(_ direction: NativeScreen.Direction, ours: Bool) {
        native.attempt &+= 1
        let transition = NativeScreen.Transition(direction: direction, ours: ours, attempt: native.attempt,
                                                 baseline: native.request)
        native.current = transition
        native.timedOut = nil
        let timeout = native.timeout
        screenWatchdog?.cancel()
        screenWatchdog = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled, let self, self.native.current == transition else { return }
            self.timedOut(transition)
        }
    }

    /// A will-notification the window sends for any transition. One that turns the transition
    /// in flight around means that transition is over, and a new one, the user's, begins.
    func screenWillEnter() {
        native.exitPending = false
        if let current = native.current {
            if current.direction == .entering { return }
            finish(current)
        }
        track(.entering, ours: false)
    }

    func screenWillExit() {
        native.exitPending = false
        if let current = native.current {
            if current.direction == .leaving { return }
            finish(current)
        }
        track(.leaving, ours: false)
    }

    func screenDidEnter() {
        if let current = native.current {
            // During an exit, this is about an entry already settled: nothing to do.
            guard current.direction == .entering else { return }
            native.current = nil
            screenWatchdog?.cancel()
        } else if let late = native.timedOut, late.direction == .entering {
            // An entry its watchdog gave up on succeeded after all. If it was ours, the window
            // is ours again to restore.
            native.timedOut = nil
            if late.ours {
                native.owned = true
                native.failed = false
            }
        }
        reconcileScreen()
    }

    func screenDidExit() {
        if let current = native.current {
            // During an entry, this is about an exit already settled: nothing to do.
            guard current.direction == .leaving else { return }
            native.current = nil
            screenWatchdog?.cancel()
            exited(current)
        } else if let late = native.timedOut, late.direction == .leaving {
            native.timedOut = nil
            if !screen.isFullScreen() { exited(late) }
        } else if native.exitPending {
            // The late word on an exit its watchdog already settled.
            native.exitPending = false
        } else if !screen.isFullScreen() {
            // An exit with no will-notification at all: the user's.
            exited(NativeScreen.Transition(direction: .leaving, ours: false, attempt: native.attempt,
                                           baseline: native.request))
        }
        reconcileScreen()
    }

    /// A transition overtaken by the opposite one: the window had to finish it first.
    private func finish(_ transition: NativeScreen.Transition) {
        native.current = nil
        screenWatchdog?.cancel()
        if transition.direction == .leaving { exited(transition) }
    }

    /// The window left macOS full screen. An exit the user caused (the green button, ⌃⌘F,
    /// Mission Control) takes the item mode with it, unless the user asked for something
    /// after that exit began.
    private func exited(_ transition: NativeScreen.Transition) {
        guard !transition.ours else { return }
        native.owned = false
        if fullScreen, native.request == transition.baseline {
            fullScreen = false
            if zoom.active { fit() }
        }
    }

    /// No notification arrived in time: trust the window's real state. A transition that did
    /// happen settles as if its notification had come. One that didn't is kept as timed out,
    /// in case it completes late. A refused one of ours ends its own request: a refused entry
    /// keeps the item mode inside the window, a refused exit hands the window to the user.
    private func timedOut(_ transition: NativeScreen.Transition) {
        native.current = nil
        let on = screen.isFullScreen()
        switch transition.direction {
        case .entering where on:
            break
        case .leaving where !on:
            exited(transition)
            native.exitPending = true
        case .entering:
            if transition.ours {
                native.owned = false
                if native.request == transition.baseline { native.failed = true }
            }
            native.timedOut = transition
        case .leaving:
            if transition.ours { native.owned = false }
            native.timedOut = transition
        }
        reconcileScreen()
    }

    func watchScreen() {
        guard let window else { return }
        #if DEBUG
        if Launch.snapshots != nil { return }
        #endif
        screen = .of(window)
        let center = NotificationCenter.default
        let events: [(Notification.Name, @MainActor (ViewerModel) -> Void)] = [
            (NSWindow.willEnterFullScreenNotification, { $0.screenWillEnter() }),
            (NSWindow.didEnterFullScreenNotification, { $0.screenDidEnter() }),
            (NSWindow.willExitFullScreenNotification, { $0.screenWillExit() }),
            (NSWindow.didExitFullScreenNotification, { $0.screenDidExit() }),
        ]
        screenTokens = events.map { name, action in
            center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { action(self) } }
            }
        }
        // Only a window that is really gone stops being watched: a leave asked for while it
        // closes still has to settle.
        screenTokens.append(center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.forgetScreen() }
        })
    }

    /// The window is closing: ask to leave item full screen while the window can still be
    /// moved, so a window this mode made full screen is put back (now, or when a pending entry
    /// lands). One the user made full screen is left alone.
    func unwatchScreen() {
        leaveFullScreen()
    }

    private func forgetScreen() {
        for token in screenTokens { NotificationCenter.default.removeObserver(token) }
        screenTokens = []
        screenWatchdog?.cancel()
    }
}

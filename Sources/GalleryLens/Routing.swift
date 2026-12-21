import LensKit
import AppKit
import MediaIndex
import SwiftUI

struct OpenRequest: Equatable {
    let folder: URL
    let file: URL?
    init(_ url: URL) {
        let absolute = url.standardizedFileURL.resolvingSymlinksInPath()
        var directory: ObjCBool = false
        // A package (a Pages document, an RTFD) is a file: open its folder with it selected.
        let file = FileManager.default.fileExists(atPath: absolute.path, isDirectory: &directory)
            && (!directory.boolValue || Classifier.isPackage(absolute))
        self.folder = file ? absolute.deletingLastPathComponent() : absolute
        self.file = file ? absolute : nil
    }
}

@MainActor final class Router {
    static let shared = Router()
    private let models = NSHashTable<ViewerModel>.weakObjects()
    var windows: [ViewerModel] { models.allObjects }
    private var pending = [String: OpenRequest]()
    var create: ((URL) -> Void)?
    var launcher: ((URL?) -> Void)?
    private var launching = false
    private var launched = false

    fileprivate func finishLaunch() {
        launched = true
        guard windows.isEmpty, !launching else { return }
        launching = true
        launcher?(pending.values.first?.folder)
    }

    /// The open panel, for folders. Given one (a folder the app couldn't read), it starts inside
    /// it, so Open chooses it and grants the access that was missing.
    func choose(at folder: URL? = nil) {
        guard Launch.snapshots == nil else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = folder
        panel.begin { response in
            if response == .OK, let url = panel.url { self.route(url) }
        }
    }

    func route(_ url: URL) {
        guard url.isFileURL else { return }
        let request = OpenRequest(url)
        let path = request.folder.path
        if let current = windows.first(where: { $0.folder?.path == path }) ?? windows.first(where: { $0.folder == nil }) {
            current.receive(request)
            current.window?.makeKeyAndOrderFront(nil)
        } else {
            let existed = pending.updateValue(request, forKey: path) != nil
            if !existed {
                if let create { create(request.folder) }
                else if launched { finishLaunch() }
            }
        }
    }

    func register(_ model: ViewerModel, initial: URL?) {
        launching = false
        let first = windows.isEmpty
        models.add(model)
        if let initial {
            model.receive(pending.removeValue(forKey: initial.path) ?? OpenRequest(initial))
        } else if let key = pending.keys.sorted().first, let request = pending.removeValue(forKey: key) {
            model.receive(request)
        }
        if first { for item in pending.values { create?(item.folder) } }
    }

    func unregister(_ model: ViewerModel) {
        model.stop()
        models.remove(model)
        if windows.isEmpty { create = nil }
    }

    /// The app is its viewer windows. When the last one closes, Settings and anything else
    /// still open would keep it running, so quit instead.
    fileprivate func windowWillClose(_ closing: ObjectIdentifier) {
        let open = windows.compactMap { $0.window.map(ObjectIdentifier.init) }
        guard Self.closesLast(closing, open: open, pending: !pending.isEmpty || launching) else { return }
        Task { @MainActor in NSApp.terminate(nil) }
    }

    nonisolated static func closesLast(_ closing: ObjectIdentifier, open: [ObjectIdentifier], pending: Bool) -> Bool {
        open.contains(closing) && open.allSatisfy { $0 == closing } && !pending
    }
}

enum Launch {
    #if DEBUG
    static let snapshots = ProcessInfo.processInfo.environment["GALLERYLENS_SNAPSHOTS"].map { URL(fileURLWithPath: $0) }
    #else
    static let snapshots: URL? = nil
    #endif
}

@MainActor final class ViewerDelegate: NSObject, NSApplicationDelegate {
    private var closing: NSObjectProtocol?

    func applicationWillFinishLaunching(_ notification: Notification) {
        Lens.capturing = Launch.snapshots != nil
        // The harness runs out of sight from the start: no Dock icon, never the active app.
        NSApp.setActivationPolicy(Launch.snapshots == nil ? .regular : .accessory)
        #if DEBUG
        SnapshotHarness.ignorePointer()
        #endif
        Preferences.shared.apply()
        if let path = CommandLine.arguments.dropFirst().first(where: { $0.hasPrefix("/") || (!$0.hasPrefix("-") && FileManager.default.fileExists(atPath: $0)) }) {
            Router.shared.route(URL(fileURLWithPath: path))
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil,
                                                         queue: .main) { note in
            guard let window = note.object as? NSWindow else { return }
            let id = ObjectIdentifier(window)
            MainActor.assumeIsolated { Router.shared.windowWillClose(id) }
        }
        Task { @MainActor in
            // The harness runs out of sight: it never takes the screen from whoever is at the Mac.
            if Launch.snapshots == nil { NSApp.activate(ignoringOtherApps: true) }
            Router.shared.finishLaunch()
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { Router.shared.route(url) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

// Access the NSWindow for document dispatch, keyboard routing and the debug capture harness.
struct WindowConnection: NSViewRepresentable {
    let connected: @MainActor (NSWindow) -> Void
    final class Host: NSView {
        fileprivate var connected: (@MainActor (NSWindow) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            #if DEBUG
            // Before the window is first drawn, every window of a harness run.
            SnapshotHarness.hide(window)
            #endif
            Task { @MainActor in self.connected?(window) }
        }
    }
    func makeNSView(context: Context) -> Host {
        let view = Host()
        view.connected = connected
        return view
    }
    func updateNSView(_ nsView: Host, context: Context) {}
}

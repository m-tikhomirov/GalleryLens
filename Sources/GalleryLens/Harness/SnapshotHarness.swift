#if DEBUG
import AppKit
import MediaIndex
import SwiftUI

@MainActor enum SnapshotHarness {
    /// Made-up items for the Length laps: varied names, days, sizes and lengths, at paths that
    /// don't exist. Live Photos carry a motion clip of their own length.
    static func injected(_ kind: Kind, count: Int) -> [MediaItem] {
        (0..<count).map { i in
            var metadata = Metadata(kind: kind)
            (metadata.width, metadata.height) = i % 3 == 0 ? (1080, 1920) : (1920, 1080)
            let length = Double((i * 7_919) % 1_800) / (i % 5 == 0 ? 1 : 3) + 0.5
            metadata.capture = Capture(Date(timeIntervalSince1970: 1_729_000_000 + Double(i * 977 % 30) * 86_400 + Double(i) * 60),
                                       zone: .gmt, source: .quickTime)
            if kind == .video { metadata.duration = length }
            let base = URL(fileURLWithPath: "/private/tmp/gallerylens-injected/clip \(i * 37 % count)")
            let stamp = FileStamp(url: base.appendingPathExtension(kind == .live ? "heic" : "mov"),
                                  size: Int64(1_000 + i * 4_099 % 900_000_000), modified: nil, created: nil, inode: UInt64(i + 1))
            var motion: MediaFile?
            if kind == .live {
                var clip = Metadata(kind: .video)
                clip.duration = min(length, 3)
                motion = MediaFile(stamp: FileStamp(url: base.appendingPathExtension("mov"), size: 2_000_000, modified: nil,
                                                    created: nil, inode: UInt64(count + i + 1)), metadata: clip)
            }
            return MediaItem(id: "clip \(i)", primary: MediaFile(stamp: stamp, metadata: metadata), motion: motion)
        }
    }

    static var started = false
    /// Held while the harness runs. App Nap would stretch the main thread's timers once the
    /// window can't be seen (a 25 ms wait took 170), and a seek's landing check with them, past
    /// the harness's own waits; an idle display sleeping would stop every glide mid-run.
    private static var activity: NSObjectProtocol?
    /// The frames written this run, by name with case set aside: on a case-insensitive volume a
    /// second "live" would quietly replace "Live".
    private static var frames = Set<String>()

    /// Takes a frame's name for this run; false if a frame already has it.
    static func claim(_ name: String) -> Bool { frames.insert(name.lowercased()).inserted }
    private static var pointer: Any?
    private static var inputs = Set<URL>()
    static func protect(_ folder: URL) {
        if Launch.snapshots != nil { inputs.insert(folder) }
    }

    // realpath on the longest existing prefix also resolves a symlink above a missing directory.
    private static func canonical(_ url: URL) -> [String] {
        var parent = url.standardizedFileURL
        var suffix = [String]()
        while parent.path != "/" {
            if let ptr = realpath(parent.path, nil) {
                defer { free(ptr) }
                parent = URL(fileURLWithPath: String(cString: ptr))
                break
            }
            suffix.insert(parent.lastPathComponent, at: 0)
            parent.deleteLastPathComponent()
        }
        return (parent.pathComponents + suffix).map { $0.lowercased() }
    }

    static func overlaps(_ output: URL, _ input: URL) -> Bool {
        canonical(output).starts(with: canonical(input))
    }

    static func verify(_ output: URL) {
        if inputs.contains(where: { overlaps(output, $0) }) { exit(2) }
    }

    /// Out of sight and out of reach, every window of a run (the policy keeps the Dock icon away
    /// and the app inactive): it stays on screen, fully transparent and floating above the rest,
    /// so it is never covered and keeps getting the display's frames (glides and the wheel run on
    /// them), and clicks pass through it (its hover is `ignorePointer`'s to stop).
    static func hide(_ window: NSWindow) {
        guard Launch.snapshots != nil else { return }
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.level = .floating
    }

    /// The person's pointer goes on moving across a run's unseen windows as they work, and a
    /// window the pointer passes through still has its hover tracked: it would lift tiles, tilt
    /// the gallery and wake the stage's chrome under the run's own checks. Its movements stop
    /// here, for the whole app; a run's pointer is the one it injects.
    static func ignorePointer() {
        guard Launch.snapshots != nil, pointer == nil else { return }
        pointer = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .mouseEntered, .mouseExited, .cursorUpdate]) { _ in nil }
    }

    static func start(_ model: ViewerModel) {
        if let window = model.window { hide(window) }
        guard let out = Launch.snapshots, !started else { return }
        started = true
        // Line by line, so a killed run still leaves its log. Set before the first line: a stream
        // takes no buffering mode once it has been written to.
        setvbuf(stdout, nil, _IOLBF, 0)
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled, .latencyCritical],
                                                         reason: "GalleryLens snapshot harness")
        // A sleeping display or a locked screen runs no scroll animation: every glide then lands
        // by its fallback jump after its landing check, and a run measures only that.
        let locked = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true
        print("Display", CGDisplayIsAsleep(CGMainDisplayID()) != 0 ? "asleep" : "awake", "screen", locked ? "locked" : "unlocked")
        Task {
            do {
                try await Task.sleep(for: .milliseconds(400))
                for _ in 0..<300 where model.loading { try await Task.sleep(for: .milliseconds(100)) }
                verify(out)
                let environment = ProcessInfo.processInfo.environment
                let run = HarnessRun(model: model, out: out, environment: environment)
                // The modes, in this order. Each ends the run or returns; the captures are what's left.
                // GALLERYLENS_EMPTY=1, given no directory: the window waiting for one.
                if environment["GALLERYLENS_EMPTY"] != nil {
                    try await run.snap("empty")
                    NSApp.terminate(nil)
                    return
                }
                if let step = environment["GALLERYLENS_ACCESS"] {
                    try await run.access(step)
                    return
                }
                if try await run.openWithInfo() { return }
                if environment["GALLERYLENS_SWITCH"] != nil { try await run.switches() }
                if let scale = environment["GALLERYLENS_SCALE"] {
                    try await run.scale(scale)
                    return
                }
                try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
                if environment["GALLERYLENS_WHEEL"] != nil { try await run.wheel() }
                if environment["GALLERYLENS_DEAL"] != nil { try await run.deal() }
                if environment["GALLERYLENS_SORTS"] != nil {
                    try await run.sorts()
                    return
                }
                if environment["GALLERYLENS_VIDEO_STEPS"] != nil {
                    try await run.videoSteps()
                    NSApp.terminate(nil)
                    return
                }
                if ProcessInfo.processInfo.environment["GALLERYLENS_CAROUSEL_TEST"] != nil {
                    try await run.carousel()
                    return
                }
                if ProcessInfo.processInfo.environment["GALLERYLENS_PLAYBACK_TEST"] == nil {
                    try await run.captures()
                } else {
                    try await run.playback()
                }
                if let other = ProcessInfo.processInfo.environment["GALLERYLENS_ROUTE_TEST"] {
                    try await run.route(to: other)
                }
                NSApp.terminate(nil)
            } catch {
                FileHandle.standardError.write(Data("\(error)\n".utf8))
                exit(1)
            }
        }
    }
}
#endif

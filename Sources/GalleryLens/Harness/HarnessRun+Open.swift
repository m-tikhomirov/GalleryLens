#if DEBUG
import AppKit
import MediaIndex

extension HarnessRun {
    // GALLERYLENS_OPEN=<file name>: that item open with Info, narrowest and wide.
    /// Whether it ran: it falls through when the named file isn't there.
    func openWithInfo() async throws -> Bool {
        guard let name = environment["GALLERYLENS_OPEN"], let target = model.items.first(where: { $0.name == name }),
              let window = model.window else { return false }
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        model.preferences.info = false
        model.info(target)
        for (label, size) in [("open-info-narrow", CGSize(width: 860, height: 600)), ("open-info-wide", CGSize(width: 1440, height: 900))] {
            window.setContentSize(size)
            try await Task.sleep(for: .milliseconds(900))
            try writePNG(label)
        }
        NSApp.terminate(nil)
        return true
    }
}
#endif

import LensKit
import SwiftUI

/// ⌘/ — the keys that work in this window, on LensKit's glass sheet.
struct ShortcutsSheet: View {
    let model: ViewerModel

    private struct ShortcutGroup: Identifiable {
        let title: String
        let items: [(String, [String])]
        var id: String { title }
    }

    private let groups: [ShortcutGroup] = [
        ShortcutGroup(title: "Directory", items: [
            ("Open directory", ["⌘", "O"]),
            ("Gallery … Documents · All", ["⌘", "1 – 7"]),
            ("Sort by Date … Directory", ["⌥", "⌘", "1 – 7"]),
            ("Reverse order", ["⌥", "⌘", "R"]),
            ("Info", ["I"]),
            ("Show in Finder", ["⇧", "⌘", "R"]),
            ("Copy", ["⌘", "C"]),
            ("Delete (to the Trash)", ["⌫"]),
            ("Light / dark", ["⇧", "⌘", "D"]),
            ("Settings", ["⌘", ","]),
            ("This sheet", ["⌘", "/"]),
        ]),
        ShortcutGroup(title: "Gallery", items: [
            ("Move selection", ["←", "→", "↑", "↓"]),
            ("…or", ["W", "A", "S", "D"]),
            ("Open", ["↩"]),
            ("Open full screen", ["Space"]),
            ("Go to top · bottom", ["⌘", "↑", "↓"]),
            ("…or", ["Home", "End"]),
            ("Autoscroll", ["Middle-click"]),
            ("Open a directory or file", ["Drop"]),
            ("Close this sheet", ["esc"]),
        ]),
        ShortcutGroup(title: "Open", items: [
            ("Previous / next", ["←", "→"]),
            ("…or", ["A", "D"]),
            ("…or", ["K", "J"]),
            ("…or swipe, drag or scroll", ["↔"]),
            ("Full screen", ["Space"]),
            ("…or", ["Double-click"]),
            ("Play video · Live Photo", ["P"]),
            ("Mute", ["M"]),
            ("Zoom in / out", ["⌘", "+", "−"]),
            ("Fit · actual size", ["⌘", "0", "⌥"]),
            ("Fit ⇄ actual", ["⌥", "Double-click"]),
            ("Back, one step at a time", ["esc"]),
        ]),
        ShortcutGroup(title: "Slideshow", items: [
            ("Start", ["⇧", "⌘", "F"]),
            ("Pause · play", ["P"]),
            ("Previous / next", ["←", "→"]),
            ("Full screen", ["Space"]),
            ("Mute", ["M"]),
            ("End (in full screen, Esc leaves it first)", ["esc"]),
        ]),
    ]

    /// Three columns: Folder · Gallery and Slideshow · Open.
    private var columns: [[ShortcutGroup]] {
        let named = Dictionary(uniqueKeysWithValues: groups.map { ($0.title, $0) })
        return [["Directory"], ["Gallery", "Slideshow"], ["Open"]].map { $0.compactMap { named[$0] } }
    }

    var body: some View {
        ZStack {
            LensTheme.veil.opacity(0.5)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { model.shortcuts = false }
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 26) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Keyboard")
                        .font(.display(34, weight: .bold))
                        .tracking(-1)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { model.shortcuts = false } label: { Lens.Keycap("esc") }
                        .buttonStyle(.plain)
                        .help("Close  esc")
                        .accessibilityLabel("Close")
                }
                // At the smallest window the columns don't all fit: they scroll then, under the title.
                ViewThatFits(in: .vertical) {
                    columnStack
                    ScrollView { columnStack }
                        .scrollIndicators(.hidden)
                }
            }
            .padding(32)
            .frame(maxWidth: 960)
            .glassSurface(RoundedRectangle(cornerRadius: 34, style: .continuous), frost: LensTheme.frostHeavy)
            .shadow(color: .black.opacity(0.18), radius: 60, y: 30)
            .padding(24)
        }
    }

    private var columnStack: some View {
        HStack(alignment: .top, spacing: 34) {
            ForEach(Array(columns.enumerated()), id: \.offset) { _, column in
                VStack(alignment: .leading, spacing: 22) {
                    ForEach(column) { group in
                        VStack(alignment: .leading, spacing: 10) {
                            Lens.SectionLabel(text: group.title)
                            // By position: several rows share a title ("…or").
                            ForEach(Array(group.items.enumerated()), id: \.offset) { _, row in
                                let (title, keys) = row
                                HStack {
                                    Text(title).font(.rounded(13, weight: .medium))
                                    Spacer(minLength: 16)
                                    HStack(spacing: 3) {
                                        ForEach(keys, id: \.self) { Lens.Keycap($0) }
                                    }
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
    }
}

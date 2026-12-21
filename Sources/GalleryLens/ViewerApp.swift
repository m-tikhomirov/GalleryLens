import SwiftUI
import MediaIndex

struct ViewerApp: App {
    @NSApplicationDelegateAdaptor(ViewerDelegate.self) var delegate
    @Environment(\.openWindow) private var openWindow
    var body: some Scene {
        let _ = Router.shared.launcher = { [openWindow] folder in
            if let folder { openWindow(value: folder) }
            else { openWindow(id: "folder") }
        }
        WindowGroup("GalleryLens", id: "folder", for: URL.self) { value in
            DocumentHost(value: value)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1380, height: 900)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .commands { ViewerCommands() }
        Settings { ViewerSettings(preferences: .shared) }
    }
}

extension FocusedValues {
    @Entry fileprivate var viewer: ViewerModel?
}

private struct DocumentHost: View {
    @Binding var value: URL?
    @State private var model = ViewerModel()
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ViewerRoot(model: model)
            .focusedSceneValue(\.viewer, model)
            .background(WindowConnection { window in
                guard model.window == nil else { return }
                model.window = window
                model.setValue = { [binding = $value] url in binding.wrappedValue = url }
                Router.shared.create = { [openWindow] folder in openWindow(value: folder) }
                Router.shared.register(model, initial: value)
                model.listen()
                #if DEBUG
                SnapshotHarness.start(model)
                #endif
            })
            .onChange(of: model.preferences.interval) { model.slideshow?.refresh() }
            .onChange(of: model.preferences.videos) { model.slideshow?.refresh() }
            .onChange(of: model.shortcuts) { if model.shortcuts { model.preview.stop(owner: model) } }
            .onChange(of: model.preferences.hdr) { model.loadPhotos() }
            .onChange(of: model.preferences.sound) { model.playback.muted = !model.preferences.sound }
            .onDisappear {
                model.unlisten()
                Router.shared.unregister(model)
                model.window = nil
                model.setValue = nil
            }
    }
}

private struct ViewerCommands: Commands {
    @FocusedValue(\.viewer) var model
    let preferences = Preferences.shared

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            // The focused window's, so a refused folder is where the panel starts.
            Button("Open Directory…") { if let model { model.openFolder() } else { Router.shared.choose() } }
                .keyboardShortcut("o")
            Menu("Open Recent") {
                ForEach(preferences.recents, id: \.self) { url in
                    Button(url.path(percentEncoded: false)) { Router.shared.route(url) }
                }
            }.disabled(preferences.recents.isEmpty)
        }
        CommandGroup(replacing: .pasteboard) {
            // In a focused preview, Copy copies what's selected there; otherwise the file.
            Button("Copy") {
                if model?.previewSelection == true { NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil) }
                else if let item = model?.selected { model?.copyFiles(item) }
            }
                .keyboardShortcut("c").disabled(model?.selected == nil)
        }
        CommandMenu("Item") {
            Button("Show in Finder") { if let item = model?.selected { model?.reveal(item) } }
                .keyboardShortcut("r", modifiers: [.command, .shift]).disabled(model?.selected == nil)
            Button("Open With…") { if let item = model?.selected { model?.openWith(item) } }.disabled(model?.selected == nil)
            Button("Share…") { if let item = model?.selected { model?.share(item) } }.disabled(model?.selected == nil)
            Button("Show in Maps") { if let item = model?.selected { model?.maps(item) } }
                .disabled(model?.selected?.metadata.coordinates == nil)
            Divider()
            // Delete alone works too, through the key monitor; ⌘⌫ is Finder's own.
            // Held, the shortcut repeats: only its first press deletes.
            Button("Delete") {
                if !isHeldKey(NSApp.currentEvent), let item = model?.selected { model?.trash(item) }
            }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(model.map { m in m.previewHasFocus || m.selected.map { !m.canDelete($0) } ?? true } ?? true)
            Divider()
            Button("Play / Pause") {
                if let show = model?.slideshow { show.toggle() } else { model?.playback.toggle() }
            }.keyboardShortcut("p", modifiers: []).disabled(model?.canPlay != true && model?.slideshow == nil)
            Button(preferences.sound ? "Mute" : "Unmute") { preferences.sound.toggle() }
                .keyboardShortcut("m", modifiers: []).disabled(model?.canPlay != true)
            // The key monitor handles Space first; the menu shows it and works from the mouse.
            Toggle("Full Screen", isOn: Binding(get: { model?.fullScreen ?? false }, set: { _ in
                if model?.onStage == true { model?.toggleFullScreen() } else { model?.openFullScreen() }
            }))
            .keyboardShortcut(.space, modifiers: [])
            // As Space: on an open item always (an unreadable one included, so full screen can
            // always be left); from the gallery, when the selection can open.
            // Not while a document preview holds the keyboard: Space is the preview's there.
            .disabled(model.map { $0.previewHasFocus || ($0.onStage ? $0.selected == nil : $0.selected.map($0.failed) ?? true) } ?? true)
        }
        CommandGroup(before: .toolbar) {
            ForEach(Array(Filter.allCases.enumerated()), id: \.offset) { i, filter in
                Button(filter.title) { model?.setFilter(filter) }
                    .keyboardShortcut(KeyEquivalent(Character(String(i + 1))))
                    .disabled(model?.visible(filter) != true)
            }
            Menu("Sort By") {
                ForEach(Array(SortOrder.allCases.enumerated()), id: \.offset) { i, order in
                    Toggle(order.title, isOn: Binding(get: { model?.sort.order == order }, set: { _ in model?.setSort(order) }))
                        .keyboardShortcut(KeyEquivalent(Character(String(i + 1))), modifiers: [.command, .option])
                        .disabled(model.map { !order.available(in: $0.filter, recursive: $0.recursive) || $0.sections.isEmpty } ?? true)
                }
                Divider()
                Button("Reverse Order") { model?.reverseSort() }
                    .keyboardShortcut("r", modifiers: [.command, .option])
                    .disabled(model?.sections.isEmpty != false)
            }
            Button("Go to Top") { model?.gallery?.jumpToEdge(top: true) }
                .keyboardShortcut(.upArrow)
                .disabled(model.map { $0.onStage || $0.items.isEmpty } ?? true)
            Button("Go to Bottom") { model?.gallery?.jumpToEdge(top: false) }
                .keyboardShortcut(.downArrow)
                .disabled(model.map { $0.onStage || $0.items.isEmpty } ?? true)
            Toggle("Include Subdirectories", isOn: Binding(get: { model?.recursive ?? false },
                set: { if model?.recursive != $0 { model?.toggleSubfolders() } }))
                .disabled(model?.folder == nil || model?.slideshow != nil)
            Button("Slideshow") { model?.startSlideshow() }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(model?.slides().isEmpty != false || model?.slideshow != nil)
            Button("Info") { model?.toggleInfo() }.keyboardShortcut("i").disabled(model?.selected == nil)
            Group {
                Button("Zoom In") { model?.zoomBy(1.25) }.keyboardShortcut("+")
                Button("Zoom Out") { model?.zoomBy(0.8) }.keyboardShortcut("-")
                Button("Fit") { model?.fit() }.keyboardShortcut("0")
                Button("Actual Size") { model?.actualSize() }.keyboardShortcut("0", modifiers: [.command, .option])
            }.disabled(model?.canZoom != true)
            Button("Toggle Appearance") { preferences.toggleAppearance() }
                .keyboardShortcut("d", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .help) {
            Button("Keyboard Shortcuts") { model?.shortcuts.toggle() }.keyboardShortcut("/").disabled(model == nil)
        }
    }
}

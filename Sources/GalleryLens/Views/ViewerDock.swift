import LensKit
import MediaIndex
import SwiftUI

/// The dock while something is open: the same melting droplets as the gallery's, morphed into
/// back, the slideshow and forward, with what you can do to the item after them. Playing, the
/// middle droplet pauses and the rest set the pace.
struct ViewerDock: View {
    let model: ViewerModel
    let show: Slideshow?
    let full: Bool
    @Bindable var preferences: Preferences
    @Environment(\.ambient) private var ambient
    @Environment(\.colorScheme) private var scheme
    @Namespace private var namespace

    var body: some View {
        let item = model.selected
        GlassEffectContainer(spacing: 18) {
            HStack(spacing: 8) {
                droplet("chevron.left", id: "previous", help: "Previous  ←  A") { step(-1) }
                    .accessibilityLabel("Previous")
                primary
                droplet("chevron.right", id: "next", help: "Next  →  D") { step(1) }
                    .accessibilityLabel("Next")
                Color.clear.frame(width: 4, height: 1)
                if let show {
                    intervals
                    videos
                    if let item, item.kind != .still { sound }
                    fullScreenDroplet
                    // Full screen, Esc leaves full screen first, so it isn't this button's key.
                    droplet("xmark", id: "end", help: full ? "End slideshow" : "End slideshow  esc") { model.endSlideshow() }
                        .accessibilityLabel("End slideshow")
                        .onChange(of: preferences.videos) { show.reveal() }
                } else if full {
                    // Full screen keeps only what moves and plays, and the way out to another app.
                    if model.canPlay, let item {
                        playDroplet(item)
                        sound
                    }
                    if let item, item.kind == .document || item.kind == .other || model.failed(item) {
                        droplet("arrow.up.forward.app", id: "openwith", help: "Open With…") { model.openWith(item) }
                            .accessibilityLabel("Open With")
                    }
                } else if let item {
                    let info = preferences.info
                    droplet(info ? "info.circle.fill" : "info.circle", id: "info", active: info,
                            help: info ? "Hide Info  I" : "Show Info  I") { model.toggleInfo() }
                        .accessibilityLabel(info ? "Hide Info" : "Show Info")
                    if model.canPlay {
                        playDroplet(item)
                        sound
                    }
                    if item.kind == .document || item.kind == .other || model.failed(item) {
                        // Always reachable, even if Quick Look shows its own fallback inside.
                        droplet("arrow.up.forward.app", id: "openwith", help: "Open With…") { model.openWith(item) }
                            .accessibilityLabel("Open With")
                    }
                    fullScreenDroplet
                    droplet("square.and.arrow.up", id: "share", help: "Share…") { model.share(item) }
                        .accessibilityLabel("Share")
                    droplet("folder", id: "finder", help: "Show in Finder") { model.reveal(item) }
                        .accessibilityLabel("Show in Finder")
                    droplet("trash", id: "trash", help: "Delete  ⌫") { model.trash(item) }
                        .accessibilityLabel("Delete")
                        .disabled(!model.canDelete(item))
                }
            }
            .background(Capsule().fill(LensTheme.frost).padding(-4))
        }
        .animation(.spring(response: 0.5, dampingFraction: 0.82), value: show == nil)
        .animation(.spring(response: 0.5, dampingFraction: 0.82), value: show?.paused)
    }

    private func step(_ amount: Int) {
        if model.zoom.active { model.fit() }
        model.step(amount)
        show?.reveal()
    }

    /// The wide, tinted droplet: the way into a slideshow, or its pause.
    private var primary: some View {
        let playing = show.map { !$0.paused } ?? false
        let title = show == nil ? "Slideshow" : playing ? "Pause" : "Play"
        let available = show != nil || !model.slides().isEmpty
        return Button {
            if let show { show.toggle(); show.reveal() } else { model.startSlideshow() }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                Text(title)
                    .font(.rounded(13, weight: .semibold))
                    .fixedSize()
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .frame(minHeight: 46)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .background(Capsule().fill(ambient.deep.opacity(0.92)))
        .glassEffect(.lens(tint: ambient.deep(scheme).opacity(0.7), interactive: true), in: .capsule)
        .glassEffectID("primary", in: namespace)
        .disabled(!available)
        .opacity(available ? 1 : 0.45)
        .help(show == nil ? "Slideshow from here  ⇧⌘F" : playing ? "Pause  P" : "Play  P")
        .accessibilityLabel(title)
    }

    private func playDroplet(_ item: MediaItem) -> some View {
        let live = item.kind == .live
        return droplet(live ? "livephoto.play" : "playpause.fill", id: "play",
                       help: live ? "Play Live Photo  P" : "Play / pause  P") { model.playback.toggle() }
            .accessibilityLabel(live ? "Play Live Photo" : "Play or pause")
    }

    private var fullScreenDroplet: some View {
        droplet(full ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", id: "full",
                help: full ? "Exit Full Screen  Space" : "Full Screen  Space, or double-click") {
            model.toggleFullScreen()
            show?.reveal()
        }
        .accessibilityLabel(full ? "Exit Full Screen" : "Full Screen")
    }

    private var sound: some View {
        droplet(preferences.sound ? "speaker.wave.2" : "speaker.slash", id: "sound",
                help: preferences.sound ? "Mute  M" : "Unmute  M") {
            preferences.sound.toggle()
            show?.reveal()
        }
        .accessibilityLabel(preferences.sound ? "Mute" : "Unmute")
    }

    private var intervals: some View {
        HStack(spacing: 2) {
            ForEach([3, 5, 10], id: \.self) { seconds in
                let on = preferences.interval == seconds
                Button { preferences.interval = seconds; show?.reveal() } label: {
                    Text("\(seconds) s")
                        .font(.rounded(12, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(on ? LensTheme.inkInverse : LensTheme.ink.opacity(0.78))
                        .padding(.horizontal, 11)
                        .frame(height: 32)
                        .background(Capsule().fill(on ? LensTheme.ink : .clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(seconds) seconds per photo")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(7)
        .background(Capsule().fill(LensTheme.frostThin))
        .glassEffect(.regular, in: .capsule)
        .glassEffectID("intervals", in: namespace)
        .animation(.spring(response: 0.38, dampingFraction: 0.8), value: preferences.interval)
        .help("Time on each photo")
    }

    private var videos: some View {
        Menu {
            Picker("Videos", selection: $preferences.videos) {
                ForEach(VideoPolicy.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: "video")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(LensTheme.ink)
                .frame(width: 46, height: 46)
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .background(Circle().fill(LensTheme.frostThin))
        .glassEffect(.regular.interactive(), in: .circle)
        .glassEffectID("videos", in: namespace)
        .help("Videos in the slideshow: \(preferences.videos.title)")
        .accessibilityLabel("Videos in the slideshow, \(preferences.videos.title)")
    }

    private func droplet(_ symbol: String, id: String, active: Bool = false, help: String,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(active ? Color.white : LensTheme.ink)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 46, height: 46)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .background(Circle().fill(active ? AnyShapeStyle(ambient.deep.opacity(0.92)) : AnyShapeStyle(LensTheme.frostThin)))
        .glassEffect(.lens(tint: active ? ambient.deep(scheme).opacity(0.7) : nil, interactive: true), in: .circle)
        .glassEffectID(id, in: namespace)
        .help(help)
    }
}

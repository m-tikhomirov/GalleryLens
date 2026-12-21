import LensKit
import SwiftUI

/// Settings (⌘,) in the layout of LensKit's General pane.
struct ViewerSettings: View {
    @Bindable var preferences: Preferences

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            VStack(alignment: .leading, spacing: 12) {
                Lens.SectionLabel(text: "Appearance")
                HStack(spacing: 18) {
                    ForEach(Appearance.allCases, id: \.self) { mode in
                        Button { preferences.appearance = mode } label: {
                            AppearanceSwatch(mode: mode, selected: preferences.appearance == mode)
                        }
                        .buttonStyle(Lens.PressableStyle())
                        .accessibilityLabel("\(mode.title) appearance")
                        .accessibilityAddTraits(preferences.appearance == mode ? .isSelected : [])
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Lens.SectionLabel(text: "Playback")
                switchRow("Show HDR photos and videos in HDR", isOn: $preferences.hdr)
                switchRow("Start videos with sound", isOn: $preferences.sound)
            }

            VStack(alignment: .leading, spacing: 12) {
                Lens.SectionLabel(text: "Slideshow")
                row("Each photo") {
                    Lens.SegmentedPills(items: [3, 5, 10], selection: $preferences.interval, title: { "\($0) s" }, height: 26)
                }
                row("Videos") {
                    Lens.SegmentedPills(items: VideoPolicy.allCases, selection: $preferences.videos, title: \.title, height: 26)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Lens.SectionLabel(text: "Storage")
                row("Thumbnails") {
                    HStack(spacing: 12) {
                        Text(preferences.cacheBytes > 0 ? "\(Copy.bytes(Int64(preferences.cacheBytes))) on this Mac" : "Empty")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                        Button("Clear Cache") {
                            Task { await preferences.clearCache() }
                        }
                        .controlSize(.small)
                        .disabled(preferences.cacheBytes == 0)
                    }
                }
                Text("Thumbnails are kept in your Library so directories reopen quickly. Nothing in your directories changes, except what you delete, which goes to the Trash.")
                    .font(.rounded(11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .font(.rounded(13))
        .padding(28)
        .frame(width: 520, height: 520, alignment: .topLeading)
        .task { await preferences.refreshCache() }
    }

    private func row(_ title: String, @ViewBuilder control: () -> some View) -> some View {
        HStack {
            Text(title)
            Spacer()
            control()
        }
    }

    /// A switch at the trailing edge, as every other control here; VoiceOver reads it, with its
    /// title, once.
    private func switchRow(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title)
                .accessibilityHidden(true)
            Spacer()
            Toggle(title, isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }
}

/// Daylight glass over a pale wash, or smoked glass over a deep one.
private struct AppearanceSwatch: View {
    let mode: Appearance
    let selected: Bool

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                switch mode {
                case .light: preview(dark: false)
                case .dark: preview(dark: true)
                case .system:
                    HStack(spacing: 0) {
                        preview(dark: false)
                        preview(dark: true)
                    }
                }
            }
            .frame(width: 128, height: 82)
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(selected ? LensTheme.ink : LensTheme.hairline, lineWidth: selected ? 2.5 : 1)
            }
            Label(mode.title, systemImage: mode.symbol)
                .font(.rounded(12, weight: selected ? .semibold : .regular))
        }
    }

    private func preview(dark: Bool) -> some View {
        let palette = Palette.at(dark ? 0 : 6)
        return ZStack {
            Lens.MeshArt(palette: palette)
                .saturation(dark ? 1.4 : 0.9)
                .brightness(dark ? -0.2 : 0.25)
            (dark ? Color.black.opacity(0.35) : Color.white.opacity(0.45))
            HStack(spacing: 5) {
                ForEach(0..<3) { index in
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(LinearGradient(colors: [palette[index + 1], palette[index]], startPoint: .top, endPoint: .bottom))
                        .frame(width: 18, height: index == 1 ? 30 : 24)
                        .offset(y: index == 1 ? 0 : -4)
                        .shadow(color: .black.opacity(dark ? 0.5 : 0.15), radius: 4, y: 2)
                }
            }
            Capsule()
                .fill(dark ? Color.black.opacity(0.4) : Color.white.opacity(0.7))
                .overlay(Capsule().strokeBorder(.white.opacity(dark ? 0.2 : 0.9), lineWidth: 0.5))
                .frame(width: 50, height: 9)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 7)
        }
    }
}

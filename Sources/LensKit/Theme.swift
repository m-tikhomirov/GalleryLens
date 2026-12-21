import SwiftUI
import AppKit

/// Keep the two presentations independent while sharing one app model.
public enum Lens {
    @MainActor public static var capturing = false
    public typealias Theme = LensTheme
}

/// A four-colour swatch used for mesh-gradient placeholders and ambient light.
public struct Palette: Hashable, Sendable {
    public init(colors: [Color]) {
        precondition(colors.count == 4)
        self.colors = colors
    }

    public let colors: [Color]

    public subscript(_ index: Int) -> Color { colors[index % colors.count] }

    public static let all: [Palette] = [
        Palette(colors: [Color(hex: 0x2B1E3F), Color(hex: 0xC77D8E), Color(hex: 0xF2C6A0), Color(hex: 0x6A4C93)]), // dusk
        Palette(colors: [Color(hex: 0x0F2C3F), Color(hex: 0x2F7E8C), Color(hex: 0x9ED2C6), Color(hex: 0x1B4965)]), // tide
        Palette(colors: [Color(hex: 0x3D1308), Color(hex: 0xC8553D), Color(hex: 0xF2A65A), Color(hex: 0x7A2E1F)]), // ember
        Palette(colors: [Color(hex: 0x1F2B24), Color(hex: 0x6B8F71), Color(hex: 0xD4E2C6), Color(hex: 0x3E5641)]), // sage
        Palette(colors: [Color(hex: 0x4A2C35), Color(hex: 0xE8A1A8), Color(hex: 0xF7D9D3), Color(hex: 0x9C5B6A)]), // rosewater
        Palette(colors: [Color(hex: 0x0E0E10), Color(hex: 0x3A3A44), Color(hex: 0xC9A15F), Color(hex: 0x1F1F24)]), // noir
        Palette(colors: [Color(hex: 0x1C2A44), Color(hex: 0x7EA6D8), Color(hex: 0xE3EEF7), Color(hex: 0x3C5A8A)]), // glacier
        Palette(colors: [Color(hex: 0x3B2F22), Color(hex: 0xC9A97A), Color(hex: 0xF1E4CC), Color(hex: 0x8A6E4B)]), // sand
    ]

    public static func at(_ index: Int) -> Palette {
        all[((index % all.count) + all.count) % all.count]
    }
}

extension Color {
    public init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }

    /// A colour that resolves against the view's light/dark appearance.
    public init(light: Color, dark: Color) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(dark) : NSColor(light)
        })
    }
}

extension Color {
    /// Straight sRGB blend. Palette colours are static, so this resolves once.
    public func blended(with other: Color, by amount: Double) -> Color {
        guard let a = NSColor(self).usingColorSpace(.sRGB),
              let b = NSColor(other).usingColorSpace(.sRGB) else { return self }
        let t = CGFloat(max(0, min(1, amount)))
        return Color(.sRGB,
                     red: Double(a.redComponent + (b.redComponent - a.redComponent) * t),
                     green: Double(a.greenComponent + (b.greenComponent - a.greenComponent) * t),
                     blue: Double(a.blueComponent + (b.blueComponent - a.blueComponent) * t),
                     opacity: 1)
    }
}

/// Design tokens. Lens has no brand accent: structure is black and white, and every
/// tint comes from the photograph in focus (see `Palette.accent`).
public enum LensTheme {
    /// Base under the immersive backdrop: pale daylight, or near-black.
    public static let canvas = Color(light: Color(hex: 0xEDEFF3), dark: Color(hex: 0x040406))
    public static let ink = Color(light: Color(hex: 0x0A0A0C), dark: .white)
    public static let inkInverse = Color(light: .white, dark: Color(hex: 0x0A0A0C))

    /// Washes the blurred photo: airy white in light, smoke in dark.
    public static let veil = Color(light: Color.white.opacity(0.5), dark: Color.black.opacity(0.4))
    /// Faint fill under glass so panels still read where glass can't render.
    public static let frost = Color(light: Color.white.opacity(0.36), dark: Color(hex: 0x0D0D11, opacity: 0.34))
    public static let frostThin = Color(light: Color.white.opacity(0.2), dark: Color(hex: 0x0D0D11, opacity: 0.18))
    /// Frost for glass sitting directly on a photo (always over the picture, so always smoked).
    public static let frostOnPhoto = Color.black.opacity(0.24)
    /// Denser frost for sheets that sit over busy content (palette, shortcuts).
    public static let frostHeavy = Color(light: Color.white.opacity(0.76), dark: Color(hex: 0x0D0D11, opacity: 0.76))
    /// Glass tint: daylight glass stays clear, dark glass is smoked.
    public static func smoke(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.black.opacity(0.3) : Color.white.opacity(0.1)
    }

    public static let hairline = Color(light: Color.black.opacity(0.07), dark: Color.white.opacity(0.1))
    public static let selection = Color(light: Color.black.opacity(0.06), dark: Color.white.opacity(0.1))
    public static let hover = Color(light: Color.black.opacity(0.035), dark: Color.white.opacity(0.06))
    public static let heart = Color(hex: 0xFF375F)
    public static let online = Color(hex: 0x30D158)

    /// Specular edge for glass: bright where the light hits, fading around the shape.
    public static let rim = LinearGradient(
        colors: [Color(light: Color.white.opacity(0.95), dark: Color.white.opacity(0.4)),
                 Color(light: Color.white.opacity(0.25), dark: Color.white.opacity(0.06)),
                 Color(light: Color.black.opacity(0.05), dark: Color.white.opacity(0.02)),
                 Color(light: Color.white.opacity(0.6), dark: Color.white.opacity(0.16))],
        startPoint: .topLeading, endPoint: .bottomTrailing)

    /// Edge light for photo cards.
    public static let cardRim = LinearGradient(
        colors: [.white.opacity(0.5), .white.opacity(0.06), .white.opacity(0), .white.opacity(0.18)],
        startPoint: .topLeading, endPoint: .bottomTrailing)
}

extension Font {
    /// SF Pro Display: large, confident, tightly set.
    public static func display(_ size: CGFloat, weight: Font.Weight) -> Font {
        .system(size: size, weight: weight, design: .default)
    }

    /// SF Pro Rounded, for small UI.
    public static func rounded(_ size: CGFloat, weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

// MARK: - Photo-derived tints

extension Palette {
    /// UI tint taken from the photo: deepened for daylight, lifted for dark.
    public func accent(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? colors[1].blended(with: .white, by: 0.4) : colors[1].blended(with: .black, by: 0.3)
    }

    /// Saturated fill for tinted glass (sent bubbles, the active dock item). Carries white text.
    public func deep(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? colors[3].blended(with: colors[1], by: 0.35) : colors[1].blended(with: .black, by: 0.24)
    }

    /// Appearance-following versions, for text and fills. Glass tints take the static ones above.
    public var accent: Color { Color(light: accent(.light), dark: accent(.dark)) }
    public var deep: Color { Color(light: deep(.light), dark: deep(.dark)) }

    /// Light the photo casts onto the canvas.
    public var glow: Color { colors[1] }

    /// Iridescent ring made of the palette itself.
    public var ring: AngularGradient {
        AngularGradient(colors: [colors[1], colors[2], colors[3], colors[1]], center: .center)
    }
}

extension EnvironmentValues {
    /// Palette of the photo currently in focus; drives tints across the window.
    @Entry public var ambient: Palette = .at(6)
}

// MARK: - Glass

extension Glass {
    /// Regular glass, optionally tinted. A snapshot capture can't draw tinted glass at all
    /// (the whole window comes out blank), so captures get it untinted; the fill under each glass
    /// surface still carries the colour there.
    @MainActor
    public static func lens(tint: Color? = nil, interactive: Bool = false) -> Glass {
        var glass = Glass.regular
        #if DEBUG
        let capturing = Lens.capturing
        #else
        let capturing = false
        #endif
        if let tint, !capturing { glass = glass.tint(tint) }
        if interactive { glass = glass.interactive() }
        return glass
    }
}

struct GlassSurface<S: InsettableShape>: ViewModifier {
    public let shape: S
    public let tint: Color?
    public let frost: Color
    public let interactive: Bool
    @Environment(\.colorScheme) private var scheme

    public func body(content: Content) -> some View {
        // Concrete ink rather than `.primary`, so labels (and `.secondary`, which derives from it)
        // never pick up vibrancy that can't resolve, e.g. in snapshot captures.
        content
            .foregroundStyle(scheme == .dark ? Color.white : Color(hex: 0x0A0A0C))
            .background(shape.fill(frost))
            .overlay(shape.strokeBorder(LensTheme.rim, lineWidth: 0.8).allowsHitTesting(false))
            .glassEffect(.lens(tint: tint ?? LensTheme.smoke(scheme), interactive: interactive), in: shape)
    }
}

extension View {
    /// Liquid Glass surface: smoked in dark, clear in light, with a specular rim and a faint frost
    /// beneath so the content stays legible where glass can't render (e.g. snapshot captures).
    /// `tint` must be a static colour (see `LensTheme.smoke`).
    public func glassSurface<S: InsettableShape>(_ shape: S, tint: Color? = nil, frost: Color = LensTheme.frost,
                                          interactive: Bool = false) -> some View {
        modifier(GlassSurface(shape: shape, tint: tint, frost: frost, interactive: interactive))
    }

    /// Fades scrolling content out at the top edge instead of hard-clipping it.
    public func softEdges() -> some View {
        scrollEdgeEffectStyle(.soft, for: .top)
    }
}

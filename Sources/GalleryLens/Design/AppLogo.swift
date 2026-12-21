import LensKit
import SwiftUI

/// A gallery wall of photographs, as small landscapes in staggered columns: what the lens looks at.
struct GalleryMosaic: View {
    /// Sky over land or sea, each a photograph's two colours: dawn, sea, forest, dusk and city.
    private static let scenes: [(sky: [UInt32], ground: UInt32)] = [
        ([0xFF7E5F, 0xFEB47B], 0x5B2A2E), ([0x4FACFE, 0x00F2FE], 0x0B4F6C), ([0xA8E063, 0x56AB2F], 0x1E4D2B),
        ([0x8E2DE2, 0xF857A6], 0x2B1340), ([0xF7971E, 0xFFD200], 0x6B3A10), ([0x43CEA2, 0x185A9D], 0x0E2A47),
        ([0xFF9966, 0xFF5E62], 0x4A1C2C), ([0x89F7FE, 0x66A6FF], 0x23395B), ([0xC471F5, 0xFA71CD], 0x3D1F4F),
        ([0xFDC830, 0xF37335], 0x5A2A0C), ([0x2C3E50, 0x4CA1AF], 0x111C24), ([0x00C9FF, 0x92FE9D], 0x13493A),
    ]

    var columns = 6

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let gap = w * 0.016
            let width = (w - gap * CGFloat(columns + 1)) / CGFloat(columns)
            // Tile heights (as a share of the width) and column drops, cycled across the columns.
            let shapes: [CGFloat] = [1.25, 0.9, 1.3, 1.0, 1.1, 0.85, 1.35, 0.95, 1.2]
            let drops: [CGFloat] = [-0.3, -0.75, -0.12, -0.55, -0.9, -0.2, -0.6]
            ZStack(alignment: .topLeading) {
                // One column more than fit, for the half tile the wall is shifted by.
                ForEach(0..<columns + 1, id: \.self) { column in
                    VStack(spacing: gap) {
                        ForEach(0..<8, id: \.self) { row in
                            photo(Self.scenes[(column * 5 + row * 3) % Self.scenes.count], horizon: 0.55 + 0.1 * CGFloat((row + column) % 3))
                                .frame(width: width, height: width * shapes[(column * 2 + row) % shapes.count])
                                .clipShape(RoundedRectangle(cornerRadius: width * 0.12, style: .continuous))
                        }
                    }
                    // Half a tile across, so the middle of the wall is a photograph, not a gap.
                    .offset(x: gap + CGFloat(column) * (width + gap) - width * 0.5, y: drops[column % drops.count] * width)
                }
            }
            .frame(width: w, height: h, alignment: .topLeading)
        }
    }

    private func photo(_ scene: (sky: [UInt32], ground: UInt32), horizon: CGFloat) -> some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                LinearGradient(colors: scene.sky.map { Color(hex: $0) }, startPoint: .top, endPoint: .bottom)
                    .frame(height: geo.size.height * horizon)
                LinearGradient(colors: [Color(hex: scene.ground), Color(hex: scene.ground).opacity(0.85)], startPoint: .top, endPoint: .bottom)
            }
            .overlay {
                // The sun, or its glow, low over the horizon.
                RadialGradient(colors: [.white.opacity(0.55), .clear], center: UnitPoint(x: 0.62, y: horizon - 0.04),
                               startRadius: 0, endRadius: geo.size.width * 0.45)
            }
        }
    }
}

/// The GalleryLens emblem: a glass lens in a black barrel, showing what's given to it (the gallery,
/// magnified) through curved, coated glass. Square; the app icon and the empty window both show it.
struct LensEmblem<Inside: View>: View {
    @ViewBuilder var inside: Inside

    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            let glass = s * 0.84
            ZStack {
                // The barrel: glossy black, lit along its top edge, on its own shadow.
                Circle()
                    .fill(.black.opacity(0.55))
                    .frame(width: s * 0.98, height: s * 0.98)
                    .blur(radius: s * 0.045)
                    .offset(y: s * 0.045)
                Circle()
                    .fill(LinearGradient(colors: [Color(hex: 0x3A3F4D), Color(hex: 0x0B0C12), Color(hex: 0x15171F)],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(width: s, height: s)
                Circle()
                    .strokeBorder(LinearGradient(colors: [.white.opacity(0.85), .white.opacity(0.08), .white.opacity(0.3)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: s * 0.012)
                    .frame(width: s, height: s)
                Circle()
                    .strokeBorder(LinearGradient(colors: [.black.opacity(0.9), .white.opacity(0.25)], startPoint: .top, endPoint: .bottom),
                                  lineWidth: s * 0.01)
                    .frame(width: glass + s * 0.04, height: glass + s * 0.04)

                // Through the glass: what it looks at, bright and sharp.
                inside
                    .saturation(1.35)
                    .brightness(0.04)
                    .frame(width: glass, height: glass)
                    .clipShape(Circle())
                // Curved glass darkening to its rim, the coating's tint at the edge, and the sky's
                // reflection across the top.
                Circle()
                    .fill(RadialGradient(colors: [.clear, .clear, .black.opacity(0.45)], center: UnitPoint(x: 0.45, y: 0.4),
                                         startRadius: 0, endRadius: glass * 0.56))
                    .frame(width: glass, height: glass)
                Circle()
                    .strokeBorder(AngularGradient(colors: [Color(hex: 0xA78BFA), Color(hex: 0x22D3EE), Color(hex: 0x34D399),
                                                           Color(hex: 0xFBBF24), Color(hex: 0xF472B6), Color(hex: 0xA78BFA)],
                                                  center: .center, angle: .degrees(30)), lineWidth: s * 0.018)
                    .blur(radius: s * 0.006)
                    .opacity(0.8)
                    .frame(width: glass, height: glass)
                    .blendMode(.screen)
                Ellipse()
                    .fill(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0)], startPoint: .top, endPoint: .bottom))
                    .frame(width: glass * 0.78, height: glass * 0.42)
                    .offset(y: -glass * 0.25)
                    .mask(Circle().frame(width: glass * 0.97, height: glass * 0.97))
                Capsule()
                    .fill(.white.opacity(0.22))
                    .frame(width: glass * 0.09, height: glass * 0.5)
                    .rotationEffect(.degrees(40))
                    .offset(x: glass * 0.2, y: glass * 0.12)
                    .blur(radius: s * 0.01)
                    .mask(Circle().frame(width: glass, height: glass))
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// The logo's ground: a gallery wall at dusk, its photographs soft and dim, lit warm from below
/// and cool from the top corner. Behind the lens in the app icon and on the empty window's card.
struct LogoBackdrop: View {
    var columns = 7
    /// How soft the wall is, as a share of the larger side.
    var softness: CGFloat = 0.0073

    var body: some View {
        GeometryReader { geo in
            let side = max(geo.size.width, geo.size.height)
            ZStack {
                Color(hex: 0x14172B)
                GalleryMosaic(columns: columns)
                    .blur(radius: side * softness)
                    .opacity(0.5)
                Color.black.opacity(0.25)
                RadialGradient(colors: [Color(hex: 0xF59E5B).opacity(0.5), .clear], center: UnitPoint(x: 0.5, y: 1.05),
                               startRadius: 0, endRadius: side * 0.68)
                RadialGradient(colors: [Color(hex: 0x7C6CF6).opacity(0.35), .clear], center: .topLeading,
                               startRadius: 0, endRadius: side * 0.78)
            }
        }
    }
}

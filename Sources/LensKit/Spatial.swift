import SwiftUI
import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins

extension Lens {
    // MARK: - Immersive canvas

    /// The window's backdrop: whatever photo is in focus, blown up, blurred and washed —
    /// airy daylight in light mode, deep and saturated in dark. Cross-fades as focus moves.
    public struct ImmersiveBackdrop: View {
        public init(focus: Focus, drifts: Bool = true, source: @escaping (Focus) async -> CIImage? = { _ in nil }) {
            self.focus = focus
            self.drifts = drifts
            self.source = source
        }

        let focus: Focus
        /// Pass false to hold the ambient light still (Reduce Motion).
        let drifts: Bool
        let source: (Focus) async -> CIImage?
        @Environment(\.colorScheme) private var scheme

        public var body: some View {
            let dark = scheme == .dark
            ZStack {
                Theme.canvas
                ZStack {
                    ForEach([focus], id: \.self) { focus in
                        layer(focus).transition(.opacity)
                    }
                }
                .saturation(dark ? 1.5 : 1.1)
                .brightness(dark ? -0.14 : 0.08)

                AmbientLight(palette: focus.palette, drifts: drifts)
                Theme.veil

                if dark {
                    RadialGradient(colors: [.clear, .black.opacity(0.55)], center: .center, startRadius: 240, endRadius: 1100)
                } else {
                    LinearGradient(colors: [.white.opacity(0.4), .clear], startPoint: .top, endPoint: .center)
                }
            }
            .animation(.easeInOut(duration: 1.1), value: focus)
            .clipped()
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }

        private func layer(_ focus: Focus) -> some View {
            BlurredPhoto(focus: focus, source: source)
                .scaleEffect(1.08)
        }
    }

    /// The focus photo, blurred once with Core Image rather than with a live blur filter: cheaper,
    /// and it survives snapshot captures. Sits on the photo's mesh until it's ready.
    public struct BlurredPhoto: View {
        public init(focus: Focus, source: @escaping (Focus) async -> CIImage? = { _ in nil }) {
            self.focus = focus
            self.source = source
        }

        let focus: Focus
        let source: (Focus) async -> CIImage?
        @State private var image: NSImage?

        private static let cache: NSCache<NSString, NSImage> = {
            let cache = NSCache<NSString, NSImage>()
            cache.countLimit = 48
            return cache
        }()
        private static let context = CIContext()

        public var body: some View {
            ZStack {
                MeshArt(palette: focus.palette)
                if let image {
                    // Drawn through a Canvas rather than as a bare image layer, which the window
                    // capture can't draw beneath a scroll view.
                    Canvas { context, size in
                        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
                        let scale = max(size.width / CGFloat(cg.width), size.height / CGFloat(cg.height))
                        let width = CGFloat(cg.width) * scale, height = CGFloat(cg.height) * scale
                        context.draw(Image(decorative: cg, scale: 1),
                                     in: CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2,
                                                width: width, height: height))
                    }
                    .transition(.opacity)
                }
            }
            .clipped()
            .task(id: focus) {
                let key = "\(focus.seed)-\(focus.width)x\(focus.height)-\(focus.image.map { ObjectIdentifier($0).hashValue } ?? 0)" as NSString
                if let cached = Self.cache.object(forKey: key) {
                    image = cached
                    return
                }
                guard let blurred = await render(focus) else { return }
                Self.cache.setObject(blurred, forKey: key)
                withAnimation(.easeOut(duration: 0.6)) { image = blurred }
            }
        }

        private func render(_ focus: Focus) async -> NSImage? {
            var source: CIImage?
            if let ns = focus.image, let cg = ns.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                source = CIImage(cgImage: cg)
            } else {
                source = await self.source(focus)
            }
            guard let source, source.extent.width > 0 else { return nil }

            // Work small: the result is a soft field of colour, not detail.
            let scale = 320 / max(source.extent.width, source.extent.height)
            let small = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let blur = CIFilter.gaussianBlur()
            blur.inputImage = small.clampedToExtent()
            blur.radius = 10
            guard let output = blur.outputImage?.cropped(to: small.extent),
                  let cg = Self.context.createCGImage(output, from: small.extent, format: .RGBA8,
                                                 colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) else { return nil }
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }
    }

    /// Two soft pools of the photo's colour drifting across the canvas.
    public struct AmbientLight: View {
        public init(palette: Palette, drifts: Bool = true) {
            self.palette = palette
            self.drifts = drifts
        }

        let palette: Palette
        let drifts: Bool
        @Environment(\.colorScheme) private var scheme
        @State private var drift = false

        public var body: some View {
            GeometryReader { geo in
                let w = geo.size.width, h = geo.size.height
                ZStack {
                    pool(palette[1], radius: w * 0.42)
                        .position(x: w * (drift ? 0.18 : 0.3), y: h * (drift ? 0.28 : 0.12))
                    pool(palette[2], radius: w * 0.36)
                        .position(x: w * (drift ? 0.86 : 0.72), y: h * (drift ? 0.92 : 0.78))
                }
                .opacity(scheme == .dark ? 0.42 : 0.34)
            }
            .animation(.easeInOut(duration: 1.1), value: palette)
            .onAppear {
                if drifts { withAnimation(.easeInOut(duration: 18).repeatForever(autoreverses: true)) { drift = true } }
            }
            .onChange(of: drifts) { _, moving in
                // Replacing the transaction stops the repeating drift where it is.
                if moving { withAnimation(.easeInOut(duration: 18).repeatForever(autoreverses: true)) { drift = true } }
                else { withAnimation(.easeOut(duration: 0.6)) { drift = false } }
            }
        }

        private func pool(_ color: Color, radius: CGFloat) -> some View {
            Circle()
                .fill(RadialGradient(colors: [color, color.opacity(0)], center: .center, startRadius: 0, endRadius: radius))
                .frame(width: radius * 2, height: radius * 2)
        }
    }

    // MARK: - Floating card

    /// A photo that floats in front of the canvas: layered soft shadows tinted by the photo,
    /// a specular edge, and a gentle 3D tilt with a highlight that follows the pointer.
    public struct FloatingCard<Content: View>: View {
        /// `plain` keeps the same view but drops every decoration (rim, sheen, shadows, hover
        /// lift and tilt), so a card can grow into a bare full-screen picture and back.
        public init(cornerRadius: CGFloat = 30, glow: Color = .clear, tilt: Double = 6, interactive: Bool = true,
                    shadow: Shadow = .full, plain: Bool = false, @ViewBuilder content: () -> Content) {
            self.cornerRadius = cornerRadius
            self.glow = glow
            self.tilt = tilt
            self.interactive = interactive
            self.shadow = shadow
            self.plain = plain
            self.content = content()
        }

        public enum Shadow { case full, light, none }

        var cornerRadius: CGFloat = 30
        var glow: Color = .clear
        var tilt: Double = 6
        var interactive = true
        var shadow: Shadow = .full
        var plain = false
        @ViewBuilder var content: Content

        @State private var pointer: CGPoint?
        @State private var size: CGSize = .zero
        @Environment(\.colorScheme) private var scheme

        public var body: some View {
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            let p = plain ? .zero : pointer ?? .zero
            let magnitude = min(1, hypot(p.x, p.y))
            let axis: (x: CGFloat, y: CGFloat, z: CGFloat) = magnitude > 0.001 ? (-p.y, p.x, 0) : (0, 1, 0)

            content
                .clipShape(shape)
                .overlay { sheen(shape, p).opacity(plain ? 0 : 1) }
                .overlay(shape.strokeBorder(Theme.cardRim, lineWidth: 1).opacity(plain ? 0 : 1).allowsHitTesting(false))
                .background { if !plain { shadows(shape, p) } }
                .scaleEffect(pointer == nil || plain ? 1 : 1.012)
                .rotation3DEffect(.degrees(tilt * magnitude), axis: axis, perspective: 0.55)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
                .onContinuousHover { phase in
                    // A snapshot capture can't draw a tilted card in place, so captures
                    // keep cards flat wherever the pointer happens to be.
                    guard interactive, !plain, !Lens.capturing else { return }
                    switch phase {
                    case .active(let location):
                        let next = CGPoint(x: location.x / max(size.width, 1) * 2 - 1,
                                           y: location.y / max(size.height, 1) * 2 - 1)
                        withAnimation(.interactiveSpring(response: 0.4, dampingFraction: 0.82)) { pointer = next }
                    case .ended:
                        withAnimation(.spring(response: 0.8, dampingFraction: 0.6)) { pointer = nil }
                    }
                }
                // A pointer state kept from before going plain would otherwise come back with it.
                .onChange(of: plain) { _, now in if now { pointer = nil } }
        }

        private func sheen(_ shape: RoundedRectangle, _ p: CGPoint) -> some View {
            ZStack {
                LinearGradient(colors: [.white.opacity(0.16), .clear], startPoint: .topLeading,
                               endPoint: UnitPoint(x: 0.5, y: 0.42))
                RadialGradient(colors: [.white.opacity(pointer == nil ? 0 : 0.24), .clear],
                               center: UnitPoint(x: (p.x + 1) / 2, y: (p.y + 1) / 2),
                               startRadius: 0, endRadius: max(size.width, size.height) * 0.65)
            }
            .blendMode(.plusLighter)
            .clipShape(shape)
            .allowsHitTesting(false)
        }

        /// Shadows cast by shapes hidden under the photo: a tight contact shadow, a soft drop,
        /// and a wide bloom in the photo's own colour. They lean away from the pointer.
        @ViewBuilder
        private func shadows(_ shape: RoundedRectangle, _ p: CGPoint) -> some View {
            let dark = scheme == .dark
            let base = shape.inset(by: 2).fill(dark ? Color.black : Color.white)
            switch shadow {
            case .full:
                ZStack {
                    base.shadow(color: glow.opacity(dark ? 0.6 : 0.5), radius: 60, x: -p.x * 16, y: 46 - p.y * 10)
                    base.shadow(color: .black.opacity(dark ? 0.55 : 0.16), radius: 26, x: -p.x * 10, y: 24 - p.y * 6)
                    base.shadow(color: .black.opacity(dark ? 0.5 : 0.1), radius: 3, y: 2)
                }
            case .light:
                base.shadow(color: .black.opacity(dark ? 0.45 : 0.13), radius: 16, y: 10 - p.y * 4)
            case .none:
                EmptyView()
            }
        }
    }

    // MARK: - Transitions

    /// Sections arrive from behind and leave past the viewer, softening as they go.
    public struct DepthTransition: Transition {
        public init(scaleIn: CGFloat = 0.94, scaleOut: CGFloat = 1.04, blur: CGFloat = 16) {
            self.scaleIn = scaleIn
            self.scaleOut = scaleOut
            self.blur = blur
        }

        var scaleIn: CGFloat = 0.94
        var scaleOut: CGFloat = 1.04
        var blur: CGFloat = 16

        public func body(content: Content, phase: TransitionPhase) -> some View {
            content
                .scaleEffect(phase == .willAppear ? scaleIn : phase == .didDisappear ? scaleOut : 1)
                .blur(radius: phase.isIdentity ? 0 : blur)
                .opacity(phase.isIdentity ? 1 : 0)
        }
    }
}

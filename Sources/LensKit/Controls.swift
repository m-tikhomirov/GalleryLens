import SwiftUI

extension Lens {
    /// Mesh gradient in a photo's palette: the placeholder every photo sits on.
    public struct MeshArt: View {
        public init(palette: Palette) {
            self.palette = palette
        }

        let palette: Palette

        public var body: some View {
            let points: [SIMD2<Float>] = [
                [0, 0], [0.54, 0], [1, 0],
                [0, 0.64], [0.5, 0.64], [1, 0.5],
                [0, 1], [0.46, 1], [1, 1],
            ]
            let p = palette.colors
            let colors: [Color] = [p[0], p[3], p[1], p[1], p[2], p[3], p[3], p[1], p[0]]
            return MeshGradient(width: 3, height: 3, points: points, colors: colors)
        }
    }

    /// Round Liquid Glass control that floats over photos or the canvas.
    public struct GlassButton: View {
        public init(symbol: String, size: CGFloat = 38, frost: Color = Theme.frostThin, help: String? = nil, action: @escaping () -> Void) {
            self.symbol = symbol
            self.size = size
            self.frost = frost
            self.help = help
            self.action = action
        }

        let symbol: String
        var size: CGFloat = 38
        var frost: Color = Theme.frostThin
        var help: String?
        let action: () -> Void

        public var body: some View {
            Button(action: action) {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.38, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .frame(width: size, height: size)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glassSurface(Circle(), frost: frost, interactive: true)
            .help(help ?? "")
        }
    }

    /// Quiet icon button for use inside glass panels (no glass on glass).
    public struct IconButton: View {
        public init(symbol: String, size: CGFloat = 30, help: String? = nil, action: @escaping () -> Void) {
            self.symbol = symbol
            self.size = size
            self.help = help
            self.action = action
        }

        let symbol: String
        var size: CGFloat = 30
        var help: String?
        let action: () -> Void
        @State private var hovering = false

        public var body: some View {
            Button(action: action) {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.47, weight: .medium))
                    .foregroundStyle(Theme.ink)
                    .frame(width: size, height: size)
                    .background(Circle().fill(hovering ? Theme.selection : .clear))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .help(help ?? "")
        }
    }

    public struct PressableStyle: ButtonStyle {
        public init() {}

        public func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.94 : 1)
                .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
        }
    }

    public struct SectionLabel: View {
        public init(text: String) {
            self.text = text
        }

        let text: String

        public var body: some View {
            Text(text.uppercased())
                .font(.rounded(10.5, weight: .semibold))
                .tracking(1.3)
                .foregroundStyle(.secondary)
        }
    }

    /// A small glass key, lit from above.
    public struct Keycap: View {
        let key: String

        public init(_ key: String) { self.key = key }

        public var body: some View {
            let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
            Text(key)
                .font(.rounded(11, weight: .semibold))
                .padding(.horizontal, 7)
                .frame(minWidth: 24, minHeight: 24)
                .background(shape.fill(Theme.selection))
                .overlay(shape.strokeBorder(Theme.rim, lineWidth: 0.8))
                .shadow(color: .black.opacity(0.08), radius: 1, y: 1)
        }
    }

    /// Segmented control on a glass capsule; the selection slides as a solid black/white lozenge.
    public struct SegmentedPills<Item: Hashable>: View {
        public init(items: [Item], selection: Binding<Item>, title: @escaping (Item) -> String, symbol: ((Item) -> String)? = nil, height: CGFloat = 30) {
            self.items = items
            self._selection = selection
            self.title = title
            self.symbol = symbol
            self.height = height
        }

        let items: [Item]
        @Binding var selection: Item
        let title: (Item) -> String
        var symbol: ((Item) -> String)?
        var height: CGFloat = 30
        @Namespace private var namespace

        public var body: some View {
            HStack(spacing: 2) {
                ForEach(items, id: \.self) { item in
                    let isOn = item == selection
                    Button {
                        withAnimation(.spring(response: 0.38, dampingFraction: 0.8)) { selection = item }
                    } label: {
                        HStack(spacing: 6) {
                            if let symbol {
                                Image(systemName: symbol(item)).font(.system(size: 11, weight: .semibold))
                            }
                            Text(title(item))
                        }
                        .font(.rounded(12.5, weight: .semibold))
                        .foregroundStyle(isOn ? Theme.inkInverse : Theme.ink.opacity(0.78))
                        .padding(.horizontal, 14)
                        .frame(height: height)
                        .background {
                            if isOn {
                                Capsule()
                                    .fill(Theme.ink)
                                    .matchedGeometryEffect(id: "pill", in: namespace)
                            }
                        }
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
            .glassSurface(Capsule())
        }
    }

    /// Capsule button on glass. Prominent ones are filled with the photo's deep tint.
    public struct PillButton: View {
        public init(title: String, symbol: String? = nil, prominent: Bool = false, small: Bool = false, action: @escaping () -> Void) {
            self.title = title
            self.symbol = symbol
            self.prominent = prominent
            self.small = small
            self.action = action
        }

        let title: String
        var symbol: String?
        var prominent = false
        var small = false
        let action: () -> Void
        @Environment(\.ambient) private var ambient
        @Environment(\.colorScheme) private var scheme
        @Environment(\.isEnabled) private var isEnabled

        public var body: some View {
            let fill = ambient.deep(scheme)
            Button(action: action) {
                HStack(spacing: 6) {
                    if let symbol { Image(systemName: symbol).font(.system(size: small ? 10.5 : 12, weight: .semibold)) }
                    if !title.isEmpty { Text(title).font(.rounded(small ? 12 : 13, weight: .semibold)) }
                }
                .foregroundStyle(prominent ? Color.white : Theme.ink)
                .padding(.horizontal, title.isEmpty ? 0 : (small ? 12 : 16))
                .frame(minWidth: small ? 28 : 36, minHeight: small ? 28 : 36)
                .contentShape(Capsule())
            }
            .buttonStyle(PressableStyle())
            .background(Capsule().fill(prominent ? AnyShapeStyle(fill.opacity(0.94)) : AnyShapeStyle(Theme.selection)))
            .overlay(Capsule().strokeBorder(Theme.rim, lineWidth: 0.8).allowsHitTesting(false))
            .glassEffect(.lens(tint: prominent ? fill.opacity(0.6) : nil, interactive: true), in: .capsule)
            .opacity(isEnabled ? 1 : 0.45)
        }
    }

    /// Wraps children onto new lines, like text.
    public struct FlowLayout: Layout {
        public init(spacing: CGFloat = 8) {
            self.spacing = spacing
        }

        var spacing: CGFloat = 8

        public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let maxWidth = proposal.width ?? .infinity
            var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, width: CGFloat = 0
            for view in subviews {
                let size = view.sizeThatFits(.unspecified)
                if x > 0 && x + size.width > maxWidth {
                    x = 0
                    y += rowHeight + spacing
                    rowHeight = 0
                }
                x += size.width + spacing
                rowHeight = max(rowHeight, size.height)
                width = max(width, x - spacing)
            }
            return CGSize(width: width, height: y + rowHeight)
        }

        public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
            for view in subviews {
                let size = view.sizeThatFits(.unspecified)
                if x > bounds.minX && x + size.width > bounds.maxX {
                    x = bounds.minX
                    y += rowHeight + spacing
                    rowHeight = 0
                }
                view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
                rowHeight = max(rowHeight, size.height)
            }
        }
    }
}

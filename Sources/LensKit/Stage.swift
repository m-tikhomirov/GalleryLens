import SwiftUI

extension Lens {
    public struct StackDepth: ViewModifier {
        public init(depth: Int, reduceMotion: Bool = false) {
            self.depth = depth
            self.reduceMotion = reduceMotion
        }

        let depth: Int
        let reduceMotion: Bool

        public func body(content: Content) -> some View {
            let d = CGFloat(depth)
            content
                .scaleEffect(depth >= 0 ? 1 - 0.07 * d : 0.9)
                .offset(y: depth >= 0 ? -50 * d : 90)
                .blur(radius: reduceMotion || depth == 0 ? 0 : depth > 0 ? 3 * d : 26)
                .brightness(depth > 0 ? -0.06 * d : 0)
                .opacity(depth == 0 ? 1 : depth == 1 ? 0.85 : depth == 2 ? 0.5 : 0)
                .allowsHitTesting(depth == 0)
        }
    }

    /// Big thin frame counter, like a camera's shot count.
    public struct StageCounter: View {
        public init(index: Int, count: Int, heading: String? = nil) {
            self.index = index
            self.count = count
            self.heading = heading
        }

        let index: Int
        let count: Int
        let heading: String?

        public var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                if let heading {
                    Text(heading.uppercased())
                        .font(.rounded(10.5, weight: .semibold))
                        .tracking(1.5)
                        .foregroundStyle(.secondary)
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(String(format: "%02d", index + 1))
                        .font(.display(78, weight: .ultraLight))
                        .tracking(-2)
                        .monospacedDigit()
                        .contentTransition(.numericText(value: Double(index)))
                    Text(heading == nil ? "/ \(count)" : "of \(count)")
                        .font(.rounded(14, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.leading, 6)
        }
    }
}

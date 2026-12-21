import LensKit
import MediaIndex
import SwiftUI

/// The order switch, as glass pills: the orders that apply here, with the black
/// lozenge sliding between them, and a round droplet for the direction beside them.
struct SortSwitch: View {
    let model: ViewerModel
    var height: CGFloat = 30
    /// The lozenge's own choice: it springs across at once, while the gallery's reorder is
    /// committed a moment later outside the pills' animation (the deal animates it instead).
    @State private var chosen: SortOrder?

    var body: some View {
        let orders = SortOrder.allCases.filter { $0.available(in: model.filter, recursive: model.recursive) }
        HStack(spacing: 10) {
            Lens.SegmentedPills(items: orders,
                                 selection: Binding(get: { chosen ?? model.sort.order }, set: { order in
                                     chosen = order
                                     Self.pick(order, in: model)
                                 }),
                                 title: \.title, symbol: \.symbol, height: height)
            DirectionDroplet(model: model, height: height + 8)
        }
        // Changed elsewhere (the menu, a fallback, a refused pick): the lozenge follows.
        .onChange(of: model.sort.order) { _, order in
            if chosen != order { withAnimation(.spring(response: 0.38, dampingFraction: 0.8)) { chosen = order } }
        }
    }
}

extension SortSwitch {
    /// A tap on a pill, the highlighted one included (it saves an order showing only as the
    /// fallback): handed to the model on the next turn, outside the pills' spring, so the
    /// gallery's reorder carries no animation of its own; the deal animates it.
    static func pick(_ order: SortOrder, in model: ViewerModel) {
        Task { @MainActor in
            withTransaction(\.disablesAnimations, true) { model.setSort(order) }
        }
    }
}

/// The direction: an arrow that turns over on a spring, and what it means for this order.
private struct DirectionDroplet: View {
    let model: ViewerModel
    var height: CGFloat = 38

    var body: some View {
        let sort = model.sort
        Button { model.reverseSort() } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 11, weight: .bold))
                    .rotationEffect(.degrees(sort.ascending ? 0 : 180))
                Text(sort.order.direction(ascending: sort.ascending))
                    .font(.rounded(12.5, weight: .semibold))
                    .contentTransition(.interpolate)
            }
            .padding(.horizontal, 14)
            .frame(height: height)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassSurface(Capsule(), interactive: true)
        .animation(.spring(response: 0.45, dampingFraction: 0.7), value: sort)
        .help("Reverse Order  ⌥⌘R")
        .accessibilityLabel("Reverse order, now \(sort.order.direction(ascending: sort.ascending))")
    }
}

/// The switch pinned in the title row once the gallery scrolls past it: the full pills where
/// the middle of the row holds them, else one glass capsule,
/// the order and its direction, that opens a menu of every order and Reverse Order.
struct PinnedSortSwitch: View {
    let model: ViewerModel

    var body: some View {
        ViewThatFits(in: .horizontal) {
            SortSwitch(model: model, height: 26)
            capsule
        }
    }

    private var capsule: some View {
        let sort = model.sort
        return Menu {
            ForEach(SortOrder.allCases) { order in
                Toggle(isOn: Binding(get: { sort.order == order }, set: { _ in model.setSort(order) })) {
                    Label(order.title, systemImage: order.symbol)
                }
                .disabled(!order.available(in: model.filter, recursive: model.recursive))
            }
            Divider()
            Button("Reverse Order") { model.reverseSort() }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: sort.order.symbol)
                    .font(.system(size: 11, weight: .semibold))
                Text(sort.order.title)
                    .font(.rounded(12.5, weight: .semibold))
                Image(systemName: "arrow.up")
                    .font(.system(size: 10, weight: .bold))
                    .rotationEffect(.degrees(sort.ascending ? 0 : 180))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .frame(height: 36)
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .glassSurface(Capsule(), interactive: true)
        .animation(.spring(response: 0.45, dampingFraction: 0.7), value: sort)
        .help("Sort by \(sort.order.title), \(sort.order.direction(ascending: sort.ascending))")
    }
}

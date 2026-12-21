import LensKit
import MediaIndex
import SwiftUI

/// Past fit: the photo edge to edge, dragged or scrolled to pan, double-clicked back to fit.
struct ZoomCanvas: View {
    let model: ViewerModel
    let item: MediaItem
    @State private var thumbnail: CGImage?
    @State private var dragStart: CGSize?
    @State private var pinch: CGFloat?

    var body: some View {
        GeometryReader { geo in
            let size = model.zoom.size
            ZStack {
                if let image = model.deck.images[item.id] ?? thumbnail {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .allowedDynamicRange(model.preferences.hdr ? .high : .standard)
                        .frame(width: size.width, height: size.height)
                        .offset(model.zoom.offset)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1).onChanged { value in
                let start = dragStart ?? model.zoom.offset
                dragStart = start
                model.zoom.pan(to: CGSize(width: start.width + value.translation.width,
                                          height: start.height + value.translation.height))
            }.onEnded { _ in dragStart = nil })
            .simultaneousGesture(MagnifyGesture().onChanged { value in
                let start = pinch ?? model.zoom.scale
                pinch = start
                model.setZoom(start * value.magnification,
                              anchor: CGPoint(x: value.startLocation.x - geo.size.width / 2,
                                              y: value.startLocation.y - geo.size.height / 2))
            }.onEnded { _ in pinch = nil })
            // Past fit, a plain double click is still full screen; Option-double-click fits.
            .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { _ in
                model.doubleClicked(option: NSEvent.modifierFlags.contains(.option))
            })
            .contextMenu { ItemMenu(model: model, item: item) }
        }
        .ignoresSafeArea()
        .task(id: ThumbnailKey(item)) { thumbnail = await model.thumbnail(item)?.image }
        .accessibilityElement()
        .accessibilityLabel("\(Copy.kind(item)) at \(Int((model.zoom.scale * 100).rounded())) percent")
    }
}

/// The zoom level on glass, bottom centre, for a second after it changes.
struct ZoomBadge: View {
    let model: ViewerModel
    @State private var visible = false

    var body: some View {
        let percent = Int((model.zoom.scale * 100).rounded())
        Text("\(percent)%")
            .font(.rounded(13, weight: .semibold))
            .monospacedDigit()
            .contentTransition(.numericText(value: Double(percent)))
            .padding(.horizontal, 16)
            .frame(height: 34)
            .glassSurface(Capsule())
            .opacity(visible && model.zoom.active ? 1 : 0)
            .animation(.easeOut(duration: 0.3), value: visible)
            .task(id: model.zoom.active ? percent : -1) {
                guard model.zoom.active else { visible = false; return }
                visible = true
                try? await Task.sleep(for: .seconds(1))
                if !Task.isCancelled { visible = false }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}


import LensKit
import SwiftUI

/// The app icon, drawn in SwiftUI and exported by `GalleryLens --export-icon`: the lens held over
/// a gallery wall at dusk, the photographs soft and dim around it, magnified and sharp inside it.
struct AppIconView: View {
    var body: some View {
        let side: CGFloat = 824, lens: CGFloat = 600
        let shape = RoundedRectangle(cornerRadius: 185, style: .continuous)
        ZStack {
            LogoBackdrop()
            // The same wall through the lens, a third larger about its centre.
            LensEmblem {
                ZStack {
                    Color(hex: 0x14172B)
                    GalleryMosaic(columns: 7)
                        .frame(width: side, height: side)
                        .scaleEffect(1.3)
                }
                .frame(width: lens * 0.84, height: lens * 0.84)
            }
            .frame(width: lens, height: lens)
            shape.strokeBorder(Color.white.opacity(0.16), lineWidth: 3)
        }
        .frame(width: side, height: side)
        .clipShape(shape)
        .shadow(color: .black.opacity(0.35), radius: 22, y: 12)
        .frame(width: 1024, height: 1024)
    }
}

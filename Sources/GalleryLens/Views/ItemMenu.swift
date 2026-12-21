import MediaIndex
import SwiftUI

/// The context menu for a tile or the stage. Only Delete changes the directory, moving the item
/// to the Trash.
struct ItemMenu: View {
    let model: ViewerModel
    let item: MediaItem

    var body: some View {
        Button("Show in Finder", systemImage: "folder") { model.reveal(item) }
        Button("Open With…", systemImage: "arrow.up.forward.app") { model.openWith(item) }
        Divider()
        Button("Copy", systemImage: "doc.on.doc") { model.copyFiles(item) }
        Button("Share…", systemImage: "square.and.arrow.up") { model.share(item) }
        if item.metadata.coordinates != nil {
            Button("Show in Maps", systemImage: "map") { model.maps(item) }
        }
        Divider()
        Button("Show Info", systemImage: "info.circle") {
            // Info lives on the stage, so a photo opens there first.
            if !model.onStage, !model.failed(item) { model.show(item) }
            model.info(item)
        }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { model.trash(item) }
            .disabled(!model.canDelete(item))
    }
}

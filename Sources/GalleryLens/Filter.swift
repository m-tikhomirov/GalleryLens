import MediaIndex

/// The library's sections, in dock order. Every window starts on Gallery: everything visual.
enum Filter: String, CaseIterable, Identifiable {
    case gallery = "Gallery", photos = "Photos", live = "Live", videos = "Videos"
    case music = "Music", documents = "Documents", all = "All"
    var id: Self { self }
    func includes(_ item: MediaItem) -> Bool {
        switch self {
        case .gallery: item.kind == .still || item.kind == .live || item.kind == .video
        case .photos: item.kind == .live || item.kind == .still
        case .live: item.kind == .live
        case .videos: item.kind == .video
        case .music: item.kind == .audio
        case .documents: item.kind == .document
        case .all: true
        }
    }

    /// Where an item opened from outside the section showing belongs.
    static func home(of item: MediaItem) -> Filter {
        switch item.kind {
        case .still, .live, .video: .gallery
        case .audio: .music
        case .document: .documents
        case .other: .all
        }
    }
}

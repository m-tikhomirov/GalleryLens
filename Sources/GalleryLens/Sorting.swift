import Foundation
import MediaIndex

/// How the gallery is ordered and grouped. Each order has a natural direction and a reverse.
enum SortOrder: String, CaseIterable, Identifiable, Codable, Sendable {
    case date, added, name, type, size, length, folder
    var id: Self { self }

    var title: String {
        switch self {
        case .date: "Date"
        case .added: "Added"
        case .name: "Name"
        case .type: "Type"
        case .size: "Size"
        case .length: "Length"
        case .folder: "Directory"
        }
    }

    var symbol: String {
        switch self {
        case .date: "calendar"
        case .added: "tray.and.arrow.down"
        case .name: "textformat"
        case .type: "square.stack.3d.up"
        case .size: "internaldrive"
        case .length: "timer"
        case .folder: "folder"
        }
    }

    /// Oldest first, A to Z, largest and longest first, newest added first.
    var ascendingByDefault: Bool {
        switch self {
        case .date, .name, .type, .folder: true
        case .added, .size, .length: false
        }
    }

    /// Length only means something where everything plays; Folder only with subfolders.
    func available(in filter: Filter, recursive: Bool) -> Bool {
        switch self {
        case .length: [.videos, .live, .music].contains(filter)
        case .folder: recursive
        default: true
        }
    }

    /// What the direction droplet says.
    func direction(ascending: Bool) -> String {
        switch self {
        case .date, .added, .type: ascending ? "Oldest" : "Newest"
        case .name, .folder: ascending ? "A–Z" : "Z–A"
        case .size: ascending ? "Smallest" : "Largest"
        case .length: ascending ? "Shortest" : "Longest"
        }
    }
}

/// An order and its direction.
struct SortChoice: Hashable, Codable, Sendable {
    var order: SortOrder
    var ascending: Bool
    static let standard = SortChoice(order: .date, ascending: true)
    init(order: SortOrder, ascending: Bool? = nil) {
        self.order = order
        self.ascending = ascending ?? order.ascendingByDefault
    }
}

/// One group under a header: a day, a letter, a kind, a size or length band, a folder, or the
/// leftovers that sort last in either direction.
struct GallerySection: Identifiable, Sendable {
    enum Group: Hashable, Sendable {
        case day(String)
        case added(String, approximate: Bool)
        case letter(String)
        case type(String)
        case size(Int)
        case length(Int)
        case folder(String)
        case leftover(String)
    }

    let group: Group
    let items: [MediaItem]

    /// A day keeps its plain id ("2024-10-18", or "Undated"), as the day sections always had;
    /// other groups say which order they belong to.
    var id: String {
        switch group {
        case .day(let day): day
        case .added(let day, _): "added:\(day)"
        case .letter(let letter): "name:\(letter)"
        case .type(let name): "type:\(name)"
        case .size(let band): "size:\(band)"
        case .length(let band): "length:\(band)"
        case .folder(let path): "folder:\(path)"
        case .leftover(let name): "rest:\(name)"
        }
    }

    /// The capture day, when the group is one.
    var day: String? { if case .day(let day) = group { day } else { nil } }

    /// Earliest to latest by each capture's own clock.
    var localRange: (Capture, Capture)? {
        let captures = items.compactMap(\.metadata.capture)
        func clock(_ c: Capture) -> Date { c.date.addingTimeInterval(Double(c.offset)) }
        guard let first = captures.min(by: { clock($0) < clock($1) }),
              let last = captures.max(by: { clock($0) < clock($1) }) else { return nil }
        return (first, last)
    }

    /// The first visual item, for the header's ring.
    var ringItem: MediaItem? { items.first { Filter.gallery.includes($0) } ?? items.first }
}

extension MediaItem {
    /// A Live Photo's length is its motion clip's.
    var length: Double? {
        switch kind {
        case .live: motion?.metadata.duration
        case .video, .audio: metadata.duration
        default: nil
        }
    }

    /// When the file arrived in its folder, else its creation date (and whether that's what it is).
    var arrival: (date: Date, approximate: Bool)? {
        if let added = primary.stamp.added { return (added, false) }
        return primary.stamp.created.map { ($0, true) }
    }
}

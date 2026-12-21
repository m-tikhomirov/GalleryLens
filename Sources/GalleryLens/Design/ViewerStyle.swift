import AppKit
import LensKit
import MediaIndex
import Observation
import SwiftUI

// MARK: - Palettes from photographs

extension String {
    /// djb2: Swift's own hash is seeded per launch, and a tile shouldn't change colour (or a
    /// slide its drift) between runs.
    var djb2: UInt32 { utf8.reduce(UInt32(5381)) { ($0 &<< 5) &+ $0 &+ UInt32($1) } }
}

extension Palette {
    /// Four colours from a thumbnail's quadrants, arranged the way LensKit's palettes are:
    /// a dark base, a mid tone that glows and tints, a highlight, and a deep shade.
    init(thumbnail: Thumbnail) {
        let swatches = thumbnail.colors.map(Swatch.init).sorted { $0.luminance < $1.luminance }
        let ordered = swatches.count == 4 ? [swatches[0], swatches[2], swatches[3], swatches[1]] : []
        self.init(colors: ordered.count == 4 ? ordered.map(\.color) : Palette.at(6).colors)
    }

    /// A stable placeholder palette for an item that has no thumbnail (yet).
    static func placeholder(for id: String) -> Palette {
        .at(Int(id.djb2 % 8))
    }

    static let neutral = Palette.at(6)

    private struct Swatch {
        let color: Color
        let luminance: Double

        init(_ rgb: UInt32) {
            let r = Double((rgb >> 16) & 0xFF) / 255, g = Double((rgb >> 8) & 0xFF) / 255, b = Double(rgb & 0xFF) / 255
            luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
            // Quadrant averages come out greyer than the photo reads; lift the saturation a little.
            let ns = NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
            color = Color(hue: ns.hueComponent, saturation: min(1, ns.saturationComponent * 1.3),
                          brightness: ns.brightnessComponent)
        }
    }
}

// MARK: - Focus

extension Focus {
    /// The canvas behind everything. The seed carries the file's identity so the blurred
    /// backdrop cache never mixes up two folders' `IMG_0001.HEIC`.
    init(item: MediaItem, palette: Palette) {
        let stamp = item.primary.stamp
        // A package's revision (or its refresh token) too: an edit inside it is a new picture.
        let seed = "\(stamp.url.path)#\(stamp.size)#\(stamp.changed?.timeIntervalSinceReferenceDate ?? 0)"
            + "#\(stamp.revision ?? "")#\(stamp.refresh ?? "")"
        self.init(seed: seed, palette: palette, width: max(1, item.metadata.width), height: max(1, item.metadata.height))
    }

    static var empty: Focus { Focus(seed: "gallerylens-empty", palette: .neutral) }
}

// MARK: - Names and symbols

extension Filter {
    var symbol: String {
        switch self {
        case .gallery: "photo.on.rectangle.angled"
        case .photos: "photo"
        case .live: "livephoto"
        case .videos: "video"
        case .music: "music.note"
        case .documents: "doc.text"
        case .all: "square.grid.2x2"
        }
    }

    var shortcut: String { "⌘\((Filter.allCases.firstIndex(of: self) ?? 0) + 1)" }
    var title: String { self == .live ? "Live Photos" : rawValue }
}

extension Appearance {
    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max"
        case .dark: "moon"
        }
    }
}

extension VideoPolicy {
    var title: String {
        switch self {
        case .play: "Play"
        case .firstTen: "First 10 s"
        case .skip: "Skip"
        }
    }
}

// MARK: - Motion

extension Animation {
    static let lift = Animation.spring(response: 0.4, dampingFraction: 0.75)
    static let settle = Animation.spring(response: 0.55, dampingFraction: 0.86)
}

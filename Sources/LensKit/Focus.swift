import SwiftUI

/// The photograph the canvas is built from: blurred into the backdrop and used for tints.
public struct Focus: Hashable {
    public init(seed: String, palette: Palette, width: Int = 1080, height: Int = 1350, image: NSImage? = nil) {
        self.seed = seed
        self.palette = palette
        self.width = width
        self.height = height
        self.image = image
    }

    public let seed: String
    public let palette: Palette
    public var width = 1080
    public var height = 1350
    public var image: NSImage?

    public var size: CGSize { CGSize(width: width, height: height) }
}

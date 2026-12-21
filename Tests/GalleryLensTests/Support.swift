import AVFoundation
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Observation
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import MediaIndex
@testable import GalleryLens

// Fixtures and helpers the test files share.

/// Waits for a watchdog to have had its say: the condition, or two seconds, so a busy machine
/// can't turn timing into a failure.
@MainActor func eventually(_ condition: @MainActor () -> Bool) async throws {
    for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
}

@MainActor func mock(_ id: String, _ kind: Kind, day: Int = 0) -> MediaItem {
    var m = Metadata(kind: kind)
    m.capture = Capture(Date(timeIntervalSince1970: Double(day) * 86400), zone: .gmt, source: .exif)
    let stamp = FileStamp(url: URL(fileURLWithPath: "/tmp/" + id), size: 1, modified: nil, created: nil, inode: 1)
    return MediaItem(id: id, primary: MediaFile(stamp: stamp, metadata: m))
}

@MainActor func swatch() throws -> Thumbnail {
    let pixel = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    return Thumbnail(image: try #require(pixel?.makeImage()), colors: [0x102030, 0x405060, 0x708090, 0xA0B0C0],
                     representation: .picture)
}

final class Flag: @unchecked Sendable { var raised = false }

@MainActor func sectionItem(_ id: String, _ kind: Kind, day: Int = 0) -> MediaItem {
    var m = Metadata(kind: kind)
    (m.width, m.height) = (1000, 800)
    m.capture = Capture(Date(timeIntervalSince1970: Double(day) * 86_400 + Double(id.djb2 & 0xFFF)), zone: .gmt, source: .exif)
    let stamp = FileStamp(url: URL(fileURLWithPath: "/private/tmp/sections/" + id), size: 1, modified: nil, created: nil, inode: 1)
    return MediaItem(id: id, primary: MediaFile(stamp: stamp, metadata: m))
}

@MainActor func sectionModel(_ items: [MediaItem]) -> ViewerModel {
    let model = ViewerModel(preferences: Preferences(ephemeral: true), deck: PhotoDeck { _ in nil })
    model.replace(items)
    return model
}

/// An item with what each order reads: its name and folder, kind, capture day and hour, size,
/// length, and when it was created and arrived.
@MainActor func file(_ path: String, _ kind: Kind = .still, day: Int? = 1, hour: Int = 12, size: Int64 = 1_000,
                             length: Double? = nil, created: Date? = nil, added: Date? = nil, motion: Double? = nil) -> MediaItem {
    var m = Metadata(kind: kind)
    (m.width, m.height) = (1000, 800)
    m.duration = length
    if let day { m.capture = Capture(Date(timeIntervalSince1970: Double(day) * 86_400 + Double(hour) * 3_600), zone: .gmt, source: .exif) }
    let stamp = FileStamp(url: URL(fileURLWithPath: "/private/tmp/sorts/" + path), size: size, modified: nil, created: created,
                          inode: UInt64(path.djb2 % 100_000), added: added)
    let clip = motion.map { seconds -> MediaFile in
        var c = Metadata(kind: .video)
        c.duration = seconds
        return MediaFile(stamp: FileStamp(url: URL(fileURLWithPath: "/private/tmp/sorts/" + path + ".mov"), size: size,
                                          modified: nil, created: nil, inode: 1), metadata: c)
    }
    return MediaItem(id: path, primary: MediaFile(stamp: stamp, metadata: m), motion: clip)
}

/// A small blank image, for a deck that must decode every photo.
func blankImage() -> CGImage? {
    CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage()
}

@MainActor func bigModel() -> ViewerModel {
    ViewerModel(preferences: Preferences(ephemeral: true), deck: PhotoDeck { _ in blankImage() })
}

@MainActor func settle(_ m: ViewerModel) async throws {
    for _ in 0..<300 where m.arranging { try await Task.sleep(for: .milliseconds(10)) }
    try await Task.sleep(for: .milliseconds(50))
}

func keyDown(_ code: UInt16, _ characters: String = "", repeating: Bool = false) -> NSEvent {
    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                     characters: characters, charactersIgnoringModifiers: characters, isARepeat: repeating, keyCode: code)!
}

func makePhoto(_ number: Int, kind: Kind = .still) -> MediaItem {
    var metadata = Metadata(kind: kind)
    metadata.width = 5000
    metadata.height = 3000
    metadata.hdr = true
    let name = "asset\(number)"
    let stamp = FileStamp(url: URL(fileURLWithPath: "/private/tmp/" + name), size: 1,
                          modified: nil, created: nil, inode: UInt64(number))
    return MediaItem(id: name, primary: MediaFile(stamp: stamp, metadata: metadata))
}

actor Recorder {
    var calls = [PhotoRequest]()
    func image(_ request: PhotoRequest) -> CGImage? {
        calls.append(request)
        return CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage()
    }
}

/// A gallery standing in for the real one: it records what the model asks of it and answers
/// where the pointer is. The model holds its gallery weakly, so a test holds the fake.
@MainActor final class FakeGallery: GalleryControls {
    var revealed = [String]()
    var steps = 0
    var takesWheel = true
    var jumps = [Bool]()
    var takesAutoscroll: (NSEvent) -> Bool = { _ in false }
    var under: (id: String, cover: Bool)?
    var captures = 0

    func reveal(_ id: String) { revealed.append(id) }
    func wheelStep(lines: CGFloat, at point: CGPoint) -> Bool {
        steps += 1
        return takesWheel
    }
    func jumpToEdge(top: Bool) { jumps.append(top) }
    func autoscroll(_ event: NSEvent) -> Bool { takesAutoscroll(event) }
    func underPointer() -> (id: String, cover: Bool)? { under }
    func captureForDeal() { captures += 1 }
}

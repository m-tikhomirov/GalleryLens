import AVFoundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import MediaIndex

struct Fixture {
    let url: URL
    init() throws {
        url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    func remove() { try? FileManager.default.removeItem(at: url) }
    func jpeg(_ name: String) throws {
        let ctx = try #require(CGContext(data: nil, width: 1280, height: 640, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        ctx.setFillColor(red: 0.7, green: 0.3, blue: 0.05, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 1280, height: 640))
        let dest = try #require(CGImageDestinationCreateWithURL(url.appending(path: name) as CFURL,
                                                               UTType.jpeg.identifier as CFString, 1, nil))
        let props = ["Orientation": 6, "{Exif}": ["DateTimeOriginal": "2024:10:19 00:22:00",
                                                  "OffsetTimeOriginal": "+04:00"]] as CFDictionary
        CGImageDestinationAddImage(dest, try #require(ctx.makeImage()), props)
        #expect(CGImageDestinationFinalize(dest))
    }

    func movie(_ name: String) async throws {
        let writer = try AVAssetWriter(url: url.appending(path: name), fileType: .mov)
        writer.metadata = [("content.identifier", "abc123"), ("creationdate", "2024-10-18T23:22:00+0300")].map {
            let tag = AVMutableMetadataItem()
            tag.identifier = AVMetadataIdentifier(rawValue: "mdta/com.apple.quicktime." + $0.0)
            tag.value = $0.1 as NSString
            return tag
        }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 180])
        input.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 180, ty: 0)
        let adapter = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        try #require(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var raw: CVPixelBuffer?
        CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, nil, &raw)
        let pixel = try #require(raw)
        CVPixelBufferLockBaseAddress(pixel, [])
        memset(CVPixelBufferGetBaseAddress(pixel), 110, CVPixelBufferGetDataSize(pixel))
        CVPixelBufferUnlockBaseAddress(pixel, [])
        for i in 0..<3 {
            for _ in 0..<500 where !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(10)) }
            try #require(input.isReadyForMoreMediaData)
            try #require(adapter.append(pixel, withPresentationTime: CMTime(value: Int64(i), timescale: 3)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        try #require(writer.status == .completed)
    }
}

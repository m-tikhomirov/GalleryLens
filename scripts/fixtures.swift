// Generates the synthetic folders the design captures and scale checks run on, so no
// private photos are ever needed:
//
//   swiftc -O scripts/fixtures.swift -o build/fixtures && build/fixtures <out-dir>
//
// <out-dir>/Sample    stills of every shape over two days, a portrait and a landscape movie,
//                     a Live Photo pair, a truncated JPEG and a file nothing can open
// <out-dir>/Carousel  eight stills of different shapes, for the deck captures
// <out-dir>/Scale     5,000 small JPEGs, three folders deep, with varied names, shapes, sizes,
//                     capture dates and file dates, for the scroll and sort checks
// <out-dir>/Mixed     photos and a movie beside a PDF, text, Markdown, a song, an RTFD package,
//                     a web page, an untyped JPEG, a broken JPEG, an unknown file and a bundle
// <out-dir>/Documents 500 documents (text, Markdown and PDFs), for the thumbnail budget
// <out-dir>/Shapes    1,000 photos and documents of every shape, for seeks through mixed pages
import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "fixtures", isDirectory: true)
let manager = FileManager.default

// Never remove or write into anything that's already there: refuse before writing a byte.
for name in ["Sample", "Carousel", "Scale", "Mixed", "Documents", "Shapes"] where manager.fileExists(atPath: out.appending(path: name).path) {
    FileHandle.standardError.write(Data("\(out.appending(path: name).path) already exists. Choose a new output directory.\n".utf8))
    exit(1)
}

/// Dusk, tide, ember, moss…: two-stop palettes for the drawn photos.
let palettes: [(CGColor, CGColor, CGColor)] = [
    (0xF2A07B, 0x7B5EA7, 0xFFE3B3), (0x2E86AB, 0x9BC1BC, 0xF4F1BB), (0xD1495B, 0xEDAE49, 0x00798C),
    (0x3D405B, 0x81B29A, 0xF2CC8F), (0x6A4C93, 0x1982C4, 0x8AC926), (0x264653, 0xE9C46A, 0xF4A261),
    (0x0B132B, 0x5BC0BE, 0xE0FBFC), (0x9B5DE5, 0xF15BB5, 0xFEE440),
].map { (color($0.0), color($0.1), color($0.2)) }

func color(_ hex: Int) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

/// A soft horizon: a sky gradient, a glowing sun and a few hills, in one palette.
func picture(width: Int, height: Int, seed: Int) -> CGImage {
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let (a, b, c) = palettes[seed % palettes.count]
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let sky = CGGradient(colorsSpace: space, colors: [b, a, c] as CFArray, locations: [0, 0.6, 1])!
    ctx.drawLinearGradient(sky, start: CGPoint(x: 0, y: height), end: CGPoint(x: 0, y: 0), options: [])
    let w = CGFloat(width), h = CGFloat(height)
    let sun = CGPoint(x: w * (0.25 + CGFloat(seed * 37 % 50) / 100), y: h * 0.55)
    let glow = CGGradient(colorsSpace: space, colors: [c, c.copy(alpha: 0)!] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: sun, startRadius: 0, endCenter: sun, endRadius: min(w, h) * 0.45, options: [])
    for layer in 0..<3 {
        let base = h * (0.18 + CGFloat(layer) * 0.08)
        ctx.setFillColor(b.copy(alpha: 0.45 + CGFloat(layer) * 0.18)!)
        ctx.move(to: CGPoint(x: 0, y: 0))
        for x in stride(from: 0, through: w, by: max(4, w / 60)) {
            let wave = sin(x / w * .pi * Double(2 + layer + seed % 3) + Double(seed + layer)) * Double(h) * 0.05
            ctx.addLine(to: CGPoint(x: x, y: base - CGFloat(layer) * h * 0.06 + wave))
        }
        ctx.addLine(to: CGPoint(x: w, y: 0))
        ctx.fillPath()
    }
    return ctx.makeImage()!
}

func jpeg(_ url: URL, width: Int, height: Int, seed: Int, taken: Date, zone: String = "+04:00", quality: Double = 0.85) {
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
    formatter.timeZone = TimeZone(secondsFromGMT: 4 * 3600)
    let props = [kCGImageDestinationLossyCompressionQuality: quality,
                 "{Exif}": ["DateTimeOriginal": formatter.string(from: taken), "OffsetTimeOriginal": zone]] as CFDictionary
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, picture(width: width, height: height, seed: seed), props)
    precondition(CGImageDestinationFinalize(dest), "Couldn't write \(url.path)")
}

/// Three seconds of colour bars drifting past a clock, H.264.
func movie(_ url: URL, width: Int, height: Int, seconds: Int, portrait: Bool, taken: Date, identifier: String? = nil) async {
    let writer = try! AVAssetWriter(url: url, fileType: .mov)
    let stamp = ISO8601DateFormatter()
    stamp.timeZone = TimeZone(secondsFromGMT: 4 * 3600)
    stamp.formatOptions = [.withInternetDateTime]
    writer.metadata = ([("creationdate", stamp.string(from: taken))] + (identifier.map { [("content.identifier", $0)] } ?? [])).map {
        let tag = AVMutableMetadataItem()
        tag.identifier = AVMetadataIdentifier(rawValue: "mdta/com.apple.quicktime." + $0.0)
        tag.value = $0.1 as NSString
        return tag
    }
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height])
    if portrait { input.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: CGFloat(height), ty: 0) }
    let adapter = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height])
    writer.add(input)
    precondition(writer.startWriting())
    writer.startSession(atSourceTime: .zero)
    let bars: [CGColor] = [0xFFFFFF, 0xF5E663, 0x63E6F5, 0x63F57A, 0xE663F5, 0xF56363, 0x6363F5, 0x111111].map(color)
    for frame in 0..<(seconds * 15) {
        while !input.isReadyForMoreMediaData { try? await Task.sleep(for: .milliseconds(5)) }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adapter.pixelBufferPool!, &buffer)
        let pixel = buffer!
        CVPixelBufferLockBaseAddress(pixel, [])
        let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pixel), width: width, height: height, bitsPerComponent: 8,
                            bytesPerRow: CVPixelBufferGetBytesPerRow(pixel), space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        let bar = CGFloat(width) / CGFloat(bars.count)
        for (i, c) in bars.enumerated() {
            ctx.setFillColor(c)
            let x = (CGFloat(i) * bar + CGFloat(frame) * 3).truncatingRemainder(dividingBy: CGFloat(width))
            ctx.fill(CGRect(x: x, y: 0, width: bar + 1, height: CGFloat(height)))
            ctx.fill(CGRect(x: x - CGFloat(width), y: 0, width: bar + 1, height: CGFloat(height)))
        }
        CVPixelBufferUnlockBaseAddress(pixel, [])
        precondition(adapter.append(pixel, withPresentationTime: CMTime(value: Int64(frame), timescale: 15)))
    }
    input.markAsFinished()
    await writer.finishWriting()
    precondition(writer.status == .completed, "Couldn't write \(url.path)")
}

func folder(_ name: String) -> URL {
    let url = out.appending(path: name, directoryHint: .isDirectory)
    try! manager.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

let dayOne = ISO8601DateFormatter().date(from: "2024-10-18T08:30:00+04:00")!
let shapes = [(960, 720), (720, 960), (1280, 540), (800, 800), (540, 960), (1200, 800), (900, 1200), (1600, 600)]

// Sample
let sample = folder("Sample")
for i in 1...23 {
    let (w, h) = shapes[i % shapes.count]
    let taken = dayOne.addingTimeInterval(Double(i) * 1_700 + (i > 14 ? 86_400 : 0))
    jpeg(sample.appending(path: "still\(i).jpg"), width: w, height: h, seed: i, taken: taken)
}
let liveAt = dayOne.addingTimeInterval(9_000)
jpeg(sample.appending(path: "live01.jpg"), width: 960, height: 720, seed: 3, taken: liveAt)
await movie(sample.appending(path: "live01.mov"), width: 480, height: 360, seconds: 2, portrait: false, taken: liveAt)
await movie(sample.appending(path: "video01.mp4"), width: 640, height: 360, seconds: 12, portrait: true,
            taken: dayOne.addingTimeInterval(20_000))
await movie(sample.appending(path: "video02.mp4"), width: 640, height: 360, seconds: 4, portrait: false,
            taken: dayOne.addingTimeInterval(110_000))
try! Data((0..<4096).map { UInt8(($0 * 7) & 0xFF) }).write(to: sample.appending(path: "unsupported.bin"))
let whole = try! Data(contentsOf: sample.appending(path: "still2.jpg"))
try! whole.prefix(whole.count / 3).write(to: sample.appending(path: "broken.jpg"))

// Carousel
let carousel = folder("Carousel")
for i in 1...8 {
    let (w, h) = shapes[(i * 3) % shapes.count]
    jpeg(carousel.appending(path: String(format: "Tide-%02d.jpg", i)), width: w, height: h, seed: i * 5,
         taken: dayOne.addingTimeInterval(Double(i) * 600))
}

// Scale: three levels of folders, names that sort naturally and alphabetically apart,
// sizes that differ through JPEG quality, capture days over a month, and file dates of their own.
let scale = folder("Scale")
let words = ["Atlas", "beach", "Coral", "dune", "Ember", "fjord", "Grove", "harbour", "Inlet", "jetty",
             "Kelp", "lagoon", "Mesa", "night", "Oasis", "pier", "quay", "Reef", "souk", "Tide",
             "umbra", "Vale", "wadi", "Xeric", "yacht", "Zenith", "0dawn", "9dusk", "_misc", "éclair"]
for i in 0..<5_000 {
    let area = ["North", "South", "East"][i % 3]
    let trip = "Trip \(i % 7 + 1)"
    let directory = scale.appending(path: "\(area)/\(trip)", directoryHint: .isDirectory)
    try? manager.createDirectory(at: directory, withIntermediateDirectories: true)
    let (w, h) = shapes[(i * 7 + i / 3) % shapes.count]
    let name = "\(words[(i * 13) % words.count]) \(i % 250 + 1).jpg"
    let url = directory.appending(path: name)
    let taken = dayOne.addingTimeInterval(Double(i / 160) * 86_400 + Double(i % 160) * 300)
    jpeg(url, width: w / 8, height: h / 8, seed: i, taken: taken, quality: [0.3, 0.6, 0.95][i % 3])
    let added = dayOne.addingTimeInterval(Double((i * 7_919) % 40) * 86_400)
    try! manager.setAttributes([.creationDate: added, .modificationDate: added], ofItemAtPath: url.path)
}
// Mixed
let mixed = folder("Mixed")
for i in 1...4 {
    let (w, h) = shapes[i * 2 % shapes.count]
    jpeg(mixed.appending(path: "photo\(i).jpg"), width: w, height: h, seed: i * 3, taken: dayOne.addingTimeInterval(Double(i) * 900))
}
await movie(mixed.appending(path: "harbour.mov"), width: 640, height: 360, seconds: 3, portrait: false,
            taken: dayOne.addingTimeInterval(4_000))
do {
    var box = CGRect(x: 0, y: 0, width: 420, height: 595)
    let pdf = CGContext(mixed.appending(path: "Itinerary.pdf") as CFURL, mediaBox: &box, nil)!
    for page in 0..<2 {
        pdf.beginPDFPage(nil)
        pdf.setFillColor(palettes[page + 1].1)
        pdf.fill(CGRect(x: 36, y: 420, width: 348, height: 140))
        pdf.setFillColor(color(0x222222))
        for line in 0..<14 { pdf.fill(CGRect(x: 36, y: 380 - CGFloat(line) * 22, width: CGFloat(200 + (line * 37) % 140), height: 8)) }
        pdf.endPDFPage()
    }
    pdf.closePDF()
}
try! Data("Packing list\n\n- Linen shirt\n- Sunscreen\n- Charger\n".utf8).write(to: mixed.appending(path: "Packing.txt"))
try! Data("# Day one\n\nWalked the creek at dusk; the abra boats kept crossing.\n".utf8).write(to: mixed.appending(path: "Notes.md"))
let rtfd = mixed.appending(path: "Letter.rtfd", directoryHint: .isDirectory)
try! manager.createDirectory(at: rtfd, withIntermediateDirectories: true)
try! Data(#"{\rtf1\ansi\f0\fs28 Dear friend,\par The light here is unreal.}"#.utf8).write(to: rtfd.appending(path: "TXT.rtf"))
try! Data("<html><body><h1>Saved page</h1></body></html>".utf8).write(to: mixed.appending(path: "Saved page.html"))
try! Data(contentsOf: mixed.appending(path: "photo1.jpg")).write(to: mixed.appending(path: "untyped"))
let photo = try! Data(contentsOf: mixed.appending(path: "photo2.jpg"))
try! photo.prefix(photo.count / 3).write(to: mixed.appending(path: "broken.jpg"))
try! Data((0..<2048).map { UInt8(($0 * 53) & 0xFF) }).write(to: mixed.appending(path: "mystery.bin"))
let bundle = mixed.appending(path: "Plugin.bundle", directoryHint: .isDirectory)
try! manager.createDirectory(at: bundle.appending(path: "Contents"), withIntermediateDirectories: true)
try! Data("x".utf8).write(to: bundle.appending(path: "Contents/Info.plist"))
do {
    // A short song: a soft two-note tone, AAC in an M4A.
    let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    let file = try! AVAudioFile(forWriting: mixed.appending(path: "Evening.m4a"), settings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1,
    ])
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100 * 6)!
    buffer.frameLength = 44_100 * 6
    for i in 0..<Int(buffer.frameLength) {
        let t = Double(i) / 44_100
        let note = t.truncatingRemainder(dividingBy: 1) < 0.5 ? 440.0 : 554.37
        buffer.floatChannelData![0][i] = Float(sin(2 * .pi * note * t) * 0.2 * exp(-t.truncatingRemainder(dividingBy: 0.5) * 3))
    }
    try! file.write(from: buffer)
}
func page(_ url: URL, pages: Int, seed: Int) {
    var box = CGRect(x: 0, y: 0, width: 420, height: 595)
    let pdf = CGContext(url as CFURL, mediaBox: &box, nil)!
    for _ in 0..<pages {
        pdf.beginPDFPage(nil)
        pdf.setFillColor(palettes[seed % palettes.count].0)
        pdf.fill(CGRect(x: 36, y: 440, width: 348, height: 120))
        pdf.endPDFPage()
    }
    pdf.closePDF()
}

// Documents
let documents = folder("Documents")
for i in 0..<500 {
    let name = String(format: "%03d", i)
    switch i % 3 {
    case 0: try! Data("Note \(i)\n\nSome words about day \(i % 9).\n".utf8).write(to: documents.appending(path: "note \(name).txt"))
    case 1: try! Data("# Entry \(i)\n\n- one\n- two\n".utf8).write(to: documents.appending(path: "entry \(name).md"))
    default: page(documents.appending(path: "page \(name).pdf"), pages: 1 + i % 4, seed: i)
    }
}

// Shapes
let mixedShapes = folder("Shapes")
for i in 0..<1_000 {
    let name = String(format: "%04d", i)
    let taken = dayOne.addingTimeInterval(Double(i) * 600)
    switch i % 4 {
    case 0: try! Data("Text \(i)\n".utf8).write(to: mixedShapes.appending(path: "text \(name).txt"))
    case 1: page(mixedShapes.appending(path: "page \(name).pdf"), pages: 1, seed: i)
    default:
        let (w, h) = shapes[(i * 5) % shapes.count]
        jpeg(mixedShapes.appending(path: "photo \(name).jpg"), width: w / 6, height: h / 6, seed: i, taken: taken)
    }
}
print("Wrote", out.path)

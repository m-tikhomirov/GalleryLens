import AVFoundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

enum MetadataReader {
    /// Reads what the file's declared family promises. A photo or movie that can't be read
    /// keeps its kind and carries a failure, so it stays where the user expects it.
    static func read(_ stamp: FileStamp, zone: TimeZone) async -> Metadata {
        switch Classifier.family(stamp) {
        case .movie:
            if stamp.readable, let m = try? await movie(stamp.url, zone) { return m }
            // A movie-typed file with no picture that plays is music.
            if stamp.readable, let m = try? await audio(stamp.url, zone) { return m }
            return failed(.video)
        case .still:
            if stamp.readable, let m = autoreleasepool(invoking: { photo(stamp.url, zone) }) { return m }
            return failed(.still)
        case .audio:
            if stamp.readable, let m = try? await audio(stamp.url, zone) { return m }
            return failed(.audio)
        case .document:
            return document(stamp)
        case .other:
            var m = Metadata(kind: .other)
            m.kindName = Classifier.contentType(stamp.url, isPackage: stamp.isPackage)?.localizedDescription
            return m
        }
    }

    static func failed(_ kind: Kind) -> Metadata {
        var m = Metadata(kind: kind)
        m.failure = "Can't open"
        return m
    }

    static func photo(_ url: URL, _ zone: TimeZone) -> Metadata? {
        let opts = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let src = CGImageSourceCreateWithURL(url as CFURL, opts),
              CGImageSourceGetCount(src) > 0,
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, opts) as? [String: Any],
              let w = p["PixelWidth"] as? Int, let h = p["PixelHeight"] as? Int, w > 0, h > 0,
              CGImageSourceGetStatusAtIndex(src, 0).rawValue >= 0 else { return nil }
        var m = Metadata(kind: .still)
        m.rotated = (5...8).contains(p["Orientation"] as? Int ?? 1)
        (m.width, m.height) = m.rotated ? (h, w) : (w, h)
        let exif = p["{Exif}"] as? [String: Any] ?? [:]
        m.capture = Capture.parse(exif["DateTimeOriginal"] as? String, offset: exif["OffsetTimeOriginal"] as? String,
                                  source: .exif, zone: zone)
        m.identifier = (p["{MakerApple}"] as? [String: Any])?["17"] as? String
        m.camera = (p["{TIFF}"] as? [String: Any])?["Model"] as? String
        m.lens = exif["LensModel"] as? String
        m.aperture = exif["FNumber"] as? Double
        m.exposure = exif["ExposureTime"] as? Double
        m.iso = (exif["ISOSpeedRatings"] as? [NSNumber])?.first?.doubleValue
        if let gps = p["{GPS}"] as? [String: Any], let lat = gps["Latitude"] as? Double, let lon = gps["Longitude"] as? Double {
            m.coordinates = Coordinates(gps["LatitudeRef"] as? String == "S" ? -lat : lat,
                                        gps["LongitudeRef"] as? String == "W" ? -lon : lon)
        }
        func has(_ key: CFString) -> Bool { CGImageSourceCopyAuxiliaryDataInfoAtIndex(src, 0, key) != nil }
        m.hdr = has(kCGImageAuxiliaryDataTypeHDRGainMap) || has(kCGImageAuxiliaryDataTypeISOGainMap)
        m.depth = has(kCGImageAuxiliaryDataTypeDepth) || has(kCGImageAuxiliaryDataTypeDisparity)
        return m
    }

    static func movie(_ url: URL, _ zone: TimeZone) async throws -> Metadata? {
        let asset = AVURLAsset(url: url)
        let (duration, tags, playable) = try await asset.load(.duration, .metadata, .isPlayable)
        guard playable, duration.seconds.isFinite, duration.seconds > 0,
              let track = try await asset.loadTracks(withMediaType: .video).first else { return nil }
        let (formats, size, transform) = try await track.load(.formatDescriptions, .naturalSize, .preferredTransform)
        var m = Metadata(kind: .video)
        m.duration = duration.seconds
        let rect = CGRect(origin: .zero, size: size).applying(transform)
        guard rect.width > 0, rect.height > 0, rect.width < 1e7, rect.height < 1e7 else { return nil }
        m.width = Int(rect.width.rounded())
        m.height = Int(rect.height.rounded())
        m.rotated = abs(transform.b) > abs(transform.a)
        m.hdr = formats.contains { format in
            let d = CMFormatDescriptionGetExtensions(format) as? [String: Any]
            let transfer = d?["CVImageBufferTransferFunction"] as? String ?? ""
            let atoms = d?["SampleDescriptionExtensionAtoms"] as? [String: Any]
            return transfer.contains("HLG") || transfer.contains("2084") || atoms?["dvcC"] != nil || atoms?["dvvC"] != nil
        }
        for tag in tags {
            guard let key = tag.identifier?.rawValue.split(separator: "/").last else { continue }
            switch key {
            case "com.apple.quicktime.content.identifier": m.identifier = try? await tag.load(.stringValue)
            case "com.apple.quicktime.model": m.camera = try? await tag.load(.stringValue)
            case "com.apple.quicktime.camera.lens_model": m.lens = try? await tag.load(.stringValue)
            case "com.apple.quicktime.creationdate":
                m.capture = Capture.parse(try? await tag.load(.stringValue), source: .quickTime, zone: zone)
            case "com.apple.quicktime.location.ISO6709":
                if let value = try? await tag.load(.stringValue) {
                    let scan = Scanner(string: value)
                    if let lat = scan.scanDouble(), let lon = scan.scanDouble() { m.coordinates = Coordinates(lat, lon) }
                }
            default: break
            }
        }
        return m
    }

    /// A PDF page's size as whole points, when it is one: a broken or absurd box (infinite,
    /// not a number, beyond any real page) keeps the document's family shape instead.
    static func pageShape(_ width: CGFloat, _ height: CGFloat) -> (Int, Int)? {
        let w = width.rounded(), h = height.rounded()
        guard w >= 1, h >= 1, w < 1e7, h < 1e7 else { return nil }
        return (Int(w), Int(h))
    }

    /// Title, artist, album, artwork and length; music tiles are square.
    static func audio(_ url: URL, _ zone: TimeZone) async throws -> Metadata? {
        let asset = AVURLAsset(url: url)
        let (duration, common, playable) = try await asset.load(.duration, .commonMetadata, .isPlayable)
        guard playable, duration.seconds.isFinite, duration.seconds > 0,
              try await asset.loadTracks(withMediaType: .video).isEmpty,
              try await !asset.loadTracks(withMediaType: .audio).isEmpty else { return nil }
        var m = Metadata(kind: .audio)
        m.duration = duration.seconds
        (m.width, m.height) = (1000, 1000)
        for tag in common {
            switch tag.commonKey {
            case .commonKeyTitle?: m.title = try? await tag.load(.stringValue)
            case .commonKeyArtist?: m.artist = try? await tag.load(.stringValue)
            case .commonKeyAlbumName?: m.album = try? await tag.load(.stringValue)
            case .commonKeyArtwork?: m.artwork = true
            case .commonKeyCreationDate?:
                if let value = try? await tag.load(.stringValue) {
                    m.capture = Capture.parse(value, source: .quickTime, zone: zone)
                }
            default: break
            }
        }
        m.kindName = Classifier.declaredType(url)?.localizedDescription
        return m
    }

    /// A document's shape is fixed here, never by its thumbnail: a PDF's first page, else its
    /// family's page.
    static func document(_ stamp: FileStamp) -> Metadata {
        var m = Metadata(kind: .document)
        let url = stamp.url
        m.kindName = Classifier.contentType(url, isPackage: stamp.isPackage)?.localizedDescription
        (m.width, m.height) = Classifier.documentShape(url, isPackage: stamp.isPackage)
        if stamp.readable, Classifier.declaredType(url)?.conforms(to: .pdf) == true,
           let pdf = CGPDFDocument(url as CFURL) {
            m.pages = pdf.numberOfPages
            if let page = pdf.page(at: 1) {
                let box = page.getBoxRect(.cropBox)
                let turned = page.rotationAngle % 180 != 0
                let (w, h) = turned ? (box.height, box.width) : (box.width, box.height)
                if let shape = pageShape(w, h) { (m.width, m.height) = shape }
            }
            if let info = pdf.info {
                func string(_ key: String) -> String? {
                    var value: CGPDFStringRef?
                    guard CGPDFDictionaryGetString(info, key, &value), let value else { return nil }
                    return CGPDFStringCopyTextString(value) as String?
                }
                m.title = string("Title")
                m.author = string("Author")
            }
        }
        return m
    }
}

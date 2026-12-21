import Foundation
import ImageIO
import Synchronization
import UniformTypeIdentifiers

/// What a file is, decided from its type before anything reads it. One classifier serves the
/// readers, pairing, provisional indexing and the watcher, so they never disagree.
public enum Family: String, Codable, Sendable { case still, movie, audio, document, other }

public enum Classifier {
    /// Types whose previews could load remote content. They come first, before any text or
    /// document rule, so they're never previewed: the viewer makes no network requests.
    static let networkExtensions: Set<String> = [
        "html", "htm", "shtml", "xhtml", "xht", "webarchive", "webloc", "url", "inetloc",
        "svg", "svgz", "eml", "emlx", "mht", "mhtml",
    ]
    static let networkTypes: [UTType] = [
        "public.html", "public.xhtml", "com.apple.webarchive", "com.apple.web-internet-location",
        "com.apple.internet-location", "com.microsoft.internet-shortcut", "public.svg-image",
        "public.email-message", "com.apple.mail.emlx",
    ].compactMap { UTType($0) }

    /// What ImageIO can decode, stills and RAW included.
    static let imageTypes: [UTType] = (CGImageSourceCopyTypeIdentifiers() as? [String] ?? []).compactMap { UTType($0) }

    /// Word, Excel and PowerPoint, old and new.
    public static let officeTypes: [UTType] = [
        "com.microsoft.word.doc", "org.openxmlformats.wordprocessingml.document",
        "com.microsoft.excel.xls", "org.openxmlformats.spreadsheetml.sheet",
        "com.microsoft.powerpoint.ppt", "org.openxmlformats.presentationml.presentation",
    ].compactMap { UTType($0) }

    /// Pages, Keynote and Numbers, as packages and as single files.
    public static let iWorkTypes: [UTType] = [
        "com.apple.iwork.pages.sffpages", "com.apple.iwork.pages.pages",
        "com.apple.iwork.keynote.sffkey", "com.apple.iwork.keynote.key",
        "com.apple.iwork.numbers.sffnumbers", "com.apple.iwork.numbers.numbers",
    ].compactMap { UTType($0) }

    /// Document families: Quick Look previews these, and they have a page shape.
    static let documentTypes: [UTType] = [
        .pdf, .text, .presentation, .spreadsheet, .rtfd, .flatRTFD, .rtf, .font, .archive, .threeDContent,
    ] + officeTypes + iWorkTypes

    /// The document packages GalleryLens previews and walks for a revision. Any other package
    /// (an app, a library, a bundle) stays opaque: never entered.
    static let walkablePackages: [UTType] = iWorkTypes + [.rtfd]

    static func walkable(_ url: URL) -> Bool {
        contentType(url, isPackage: true).map { t in walkablePackages.contains { t.conforms(to: $0) } } == true
    }

    public static func isNetwork(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if networkExtensions.contains(ext) { return true }
        guard let type = UTType(filenameExtension: ext) else { return false }
        return networkTypes.contains { type.conforms(to: $0) }
    }

    /// Extensions that say nothing about the content, so the file counts as untyped.
    static let genericExtensions: Set<String> = ["", "bin", "dat", "data", "tmp", "download"]

    /// The type the file's name declares, unless the name says nothing.
    static func declaredType(_ url: URL) -> UTType? {
        let ext = url.pathExtension.lowercased()
        guard !genericExtensions.contains(ext), let type = UTType(filenameExtension: ext), type.isDeclared else { return nil }
        return type
    }

    /// A file's type: from its name, or for a package (a directory) from the file system, since
    /// a name alone resolves to a file type ("rtfd" on its own isn't `com.apple.rtfd`).
    public static func contentType(_ url: URL, isPackage: Bool) -> UTType? {
        isPackage ? (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType : declaredType(url)
    }

    /// The declared family. `probe` reads only an untyped file's header, through ImageIO.
    public static func family(_ url: URL, isPackage: Bool = false, probe: Bool = true) -> Family {
        if isNetwork(url) { return .other }
        if isPackage { return walkable(url) ? .document : .other }
        if let type = declaredType(url) {
            // An M4A is audio and, through public.mpeg-4, a movie too: audio wins.
            if type.conforms(to: .audio) { return .audio }
            if type.conforms(to: .movie) { return .movie }
            if type.conforms(to: .image), imageTypes.contains(where: { type.conforms(to: $0) }) { return .still }
            if documentTypes.contains(where: { type.conforms(to: $0) }) { return .document }
            return .other
        }
        // No extension, or one that says nothing (".bin"): a JPEG may still be a JPEG.
        return probe && probeImage(url) == true ? .still : .other
    }

    /// The family of a listed file. An untyped file's header is read once per stamp, and the
    /// reader, the watcher and provisional indexing all share that answer.
    public static func family(_ stamp: FileStamp) -> Family {
        if isNetwork(stamp.url) { return .other }
        if stamp.isPackage || declaredType(stamp.url) != nil { return family(stamp.url, isPackage: stamp.isPackage, probe: false) }
        return probe(stamp) == true ? .still : .other
    }

    private enum Probe { case image, notImage, unknown }
    private static let probes = Mutex<[FileStamp: Probe]>([:])
    /// Counts header reads by path for whoever sets one, a test; nothing is kept otherwise.
    final class ProbeCounter: Sendable {
        let reads = Mutex<[String: Int]>([:])
    }
    @TaskLocal static var probeCounter: ProbeCounter?

    /// The cached tri-state probe for one stamp: an unchanged file is never read twice, and a
    /// growing one is read again only because its stamp changed.
    static func probe(_ stamp: FileStamp) -> Bool? {
        if let known = probes.withLock({ $0[stamp] }) { return known == .unknown ? nil : known == .image }
        probeCounter?.reads.withLock { $0[stamp.url.path, default: 0] += 1 }
        let result = probeImage(stamp.url)
        probes.withLock { cache in
            if cache.count > 20_000 { cache.removeAll(keepingCapacity: true) }
            cache[stamp] = result.map { $0 ? .image : .notImage } ?? .unknown
        }
        return result
    }

    /// True for a decodable image, false for anything else, nil while the header can't be read
    /// yet (an empty or partial file).
    static func probeImage(_ url: URL) -> Bool? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        guard let identifier = CGImageSourceGetType(source), let type = UTType(identifier as String) else {
            return CGImageSourceGetStatus(source) == .statusIncomplete || CGImageSourceGetStatus(source) == .statusReadingHeader
                ? nil : false
        }
        return type.conforms(to: .image)
    }

    /// Whether a growing file might be the still of a Live Photo, so a movie that settles
    /// meanwhile must wait for it. Declared stills do; so does an untyped file whose header
    /// can't be read yet. Known documents, packages and the network exclusions never do.
    public static func holdsMovies(_ stamp: FileStamp) -> Bool {
        if stamp.isPackage || isNetwork(stamp.url) { return false }
        if declaredType(stamp.url) != nil { return family(stamp.url, probe: false) == .still }
        guard stamp.size > 0 else { return true }
        return probe(stamp) ?? true
    }

    /// A package is anything Finder shows as one file: an app, a library or a document bundle.
    public static func isPackage(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true
    }

    /// Fixed page shapes, so the grid never re-flows when a thumbnail arrives.
    static func documentShape(_ url: URL, isPackage: Bool = false) -> (width: Int, height: Int) {
        guard let type = contentType(url, isPackage: isPackage) else { return (1000, 1414) }
        let wide = type.conforms(to: .presentation) || type.conforms(to: .spreadsheet)
            || type.identifier.hasPrefix("com.apple.iwork.keynote") || type.identifier.hasPrefix("com.apple.iwork.numbers")
            || type.identifier.contains("presentationml") || type.identifier.contains("spreadsheetml")
            || type.identifier.contains("powerpoint") || type.identifier.contains("excel")
        return wide ? (1200, 900) : (1000, 1414)
    }
}

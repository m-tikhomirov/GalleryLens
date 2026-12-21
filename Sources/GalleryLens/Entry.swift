import SwiftUI
import MediaIndex

@main enum Entry {
    struct Row: Encodable {
        let id, day: String
        let kind: Kind
        let primary: MediaFile
        let motion: MediaFile?
        let pairing: Pairing?
        init(_ item: MediaItem) {
            id = item.id
            day = item.day
            kind = item.kind
            primary = item.primary
            motion = item.motion
            pairing = item.pairing
        }
    }

    @MainActor static func main() {
        let args = CommandLine.arguments
        if args.dropFirst().first == "--scan" {
            Task.detached { await scan(); exit(0) }
            dispatchMain()
        }
        if args.count == 3, args[1] == "--export-icon" {
            let renderer = ImageRenderer(content: AppIconView())
            renderer.scale = 1
            guard let image = renderer.cgImage,
                  let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { exit(1) }
            do { try data.write(to: URL(fileURLWithPath: args[2])) } catch { exit(1) }
            return
        }
        ViewerApp.main()
    }

    static func scan() async {
        let args = CommandLine.arguments
        guard args.count == 3, args[1] == "--scan" else {
            FileHandle.standardError.write(Data("Usage: GalleryLens --scan <directory>\n".utf8))
            exit(64)
        }
        do {
            let items = try await FolderIndex(URL(fileURLWithPath: args[2])).scan()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            encoder.dateEncodingStrategy = .iso8601
            FileHandle.standardOutput.write(try encoder.encode(items.map(Row.init)) + Data([10]))
        } catch {
            FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
}

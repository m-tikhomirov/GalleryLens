import CoreServices
import Foundation

final class FolderMonitor {
    private final class Sink: Sendable {
        let stream = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    private let sink = Sink()
    var events: AsyncStream<Void> { sink.stream.stream }
    private let stream: FSEventStreamRef
    private struct Identity: Sendable {
        let path: String
        let device: dev_t
        let inode: ino_t

        func validate() throws {
            var current = stat()
            if stat(path, &current) != 0 {
                switch errno {
                case EPERM, EACCES: throw FolderError.denied
                case ENOENT, ENOTDIR: throw FolderError.missing
                default: throw FolderError.unreadable
                }
            }
            if current.st_dev != device || current.st_ino != inode { throw FolderError.missing }
        }
    }
    private let identity: Identity?
    func validateRoot() throws { try identity?.validate() }

    private let rootEvents: DispatchSourceFileSystemObject?
    private let pathCheck: DispatchSourceTimer?

    init(_ root: URL) throws {
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(sink).toOpaque(),
            retain: { UnsafeRawPointer(Unmanaged<Sink>.fromOpaque($0!).retain().toOpaque()) },
            release: { Unmanaged<Sink>.fromOpaque($0!).release() }, copyDescription: nil)
        // WatchRoot opens every ancestor, including Desktop when Finder grants only the
        // chosen subfolder. Observe the selected directory itself for moves and removal.
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents)
        guard let stream = FSEventStreamCreate(nil, { _, info, _, _, _, _ in
            guard let info else { return }
            Unmanaged<Sink>.fromOpaque(info).takeUnretainedValue().stream.continuation.yield()
        }, &context, [root.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.15, flags) else {
            throw FolderError.unreadable
        }
        self.stream = stream
        let descriptor = open(root.path, O_EVTONLY | O_CLOEXEC)
        if descriptor >= 0 {
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor,
                eventMask: [.delete, .rename, .revoke, .attrib], queue: .global(qos: .utility))
            source.setEventHandler { [sink] in sink.stream.continuation.yield() }
            source.setCancelHandler { close(descriptor) }
            source.resume()
            rootEvents = source
            // A rename above this folder changes its path without renaming the watched vnode.
            // Compare just the selected path to the original descriptor's identity at low cost.
            var original = stat()
            if fstat(descriptor, &original) == 0 {
                let originalRoot = Identity(path: root.path, device: original.st_dev, inode: original.st_ino)
                identity = originalRoot
                let check = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
                check.schedule(deadline: .now() + 2, repeating: 2, leeway: .milliseconds(250))
                check.setEventHandler { [sink] in
                    do { try originalRoot.validate() }
                    catch { sink.stream.continuation.yield() }
                }
                check.resume()
                pathCheck = check
            } else { pathCheck = nil; identity = nil }
        } else {
            // Enumeration remains responsible for typed missing and denied errors.
            identity = nil
            rootEvents = nil
            pathCheck = nil
        }
        FSEventStreamSetDispatchQueue(stream, DispatchQueue.global(qos: .utility))
        guard FSEventStreamStart(stream) else {
            pathCheck?.cancel()
            rootEvents?.cancel()
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            throw FolderError.unreadable
        }
    }

    func retry() { sink.stream.continuation.yield() }

    func stop() {
        pathCheck?.cancel()
        rootEvents?.cancel()
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        sink.stream.continuation.finish()
    }
}

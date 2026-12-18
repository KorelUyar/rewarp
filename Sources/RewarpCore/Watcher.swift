import CoreServices
import Foundation

/// Reports renames inside the watched folders as (old, new). FSEvents sends one event per side, both with the
/// file's inode, so the two are paired by inode and no list of existing files is needed.
public final class RenameWatcher: @unchecked Sendable {
    private var stream: FSEventStreamRef?
    private let queue = DispatchQueue(label: "rewarp.watcher")
    private var lastPath: [UInt64: String] = [:]
    private let handler: @Sendable (URL, URL) -> Void

    public init(handler: @escaping @Sendable (URL, URL) -> Void) { self.handler = handler }
    deinit { stop() }

    public func start(_ folders: [URL]) {
        stop()
        guard !folders.isEmpty else { return }
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let flags = kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseExtendedData
            | kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagIgnoreSelf
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            let me = Unmanaged<RenameWatcher>.fromOpaque(info!).takeUnretainedValue()
            let items = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as! [[String: Any]]
            for i in 0..<count where flags[i] & UInt32(kFSEventStreamEventFlagItemRenamed) != 0
                && flags[i] & UInt32(kFSEventStreamEventFlagItemIsFile | kFSEventStreamEventFlagItemIsDir) != 0 {
                guard let path = items[i][kFSEventStreamEventExtendedDataPathKey] as? String,
                      let inode = (items[i][kFSEventStreamEventExtendedFileIDKey] as? NSNumber)?.uint64Value else { continue }
                me.renamed(inode, to: path)
            }
        }
        guard let s = FSEventStreamCreate(nil, callback, &ctx, folders.map(\.path) as CFArray,
                                          FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.05, UInt32(flags)) else { return }
        FSEventStreamSetDispatchQueue(s, queue)
        FSEventStreamStart(s)
        stream = s
    }

    public func stop() {
        guard let s = stream else { return }
        FSEventStreamStop(s); FSEventStreamInvalidate(s); FSEventStreamRelease(s)
        stream = nil
        queue.async { self.lastPath = [:] }
    }

    private func renamed(_ inode: UInt64, to path: String) {
        let before = lastPath[inode]
        if lastPath.count > 5_000 { lastPath = [:] }
        lastPath[inode] = path
        guard let before, before != path else { return }
        let old = URL(fileURLWithPath: before), new = URL(fileURLWithPath: path)
        // A move keeps the name; only a new name in the same folder is a request.
        guard old.deletingLastPathComponent().path == new.deletingLastPathComponent().path,
              FileManager.default.fileExists(atPath: path) else { return }
        handler(old, new)
    }
}

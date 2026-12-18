import Foundation

/// The app was called Suffix in its first test builds. Their kept originals move over, so every one of them can still be had back.
public enum Migration {
    /// Moves `old` (the folder with the originals) to `new`. What is already in `new` stays as it is, what can't be moved stays in `old`.
    @discardableResult public static func moveOriginals(from old: URL, to new: URL) -> Int {
        let fm = FileManager.default
        guard let all = try? fm.contentsOfDirectory(at: old, includingPropertiesForKeys: nil), !all.isEmpty else { return 0 }
        try? fm.createDirectory(at: new, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var moved = 0
        for dir in all where UUID(uuidString: dir.lastPathComponent) != nil {
            if (try? Files.moveExclusive(dir, to: new.appendingPathComponent(dir.lastPathComponent, isDirectory: true))) != nil { moved += 1 }
        }
        // Only empty folders go: rmdir refuses anything else.
        rmdir(old.path); rmdir(old.deletingLastPathComponent().path)
        return moved
    }
}

import Darwin
import Foundation

/// The few file operations that must not go wrong.
enum Files {
    struct Stamp: Equatable, Codable, Sendable {
        var inode: UInt64
        var size: Int64
        var seconds: Int
        var nanos: Int

        /// Same file, same bytes as far as the disk knows. A rename changes neither.
        init?(_ url: URL) {
            var s = stat()
            guard lstat(url.path, &s) == 0 else { return nil }
            inode = s.st_ino
            size = s.st_size
            seconds = s.st_mtimespec.tv_sec
            nanos = s.st_mtimespec.tv_nsec
        }
    }

    /// A normal file with content that is really on this Mac.
    static func check(_ url: URL) throws {
        var s = stat()
        guard lstat(url.path, &s) == 0 else { throw errno == EACCES || errno == EPERM ? RewarpError.noPermission : RewarpError.unreadable }
        guard s.st_mode & S_IFMT == S_IFREG, s.st_size > 0 else { throw RewarpError.unreadable }
        // SF_DATALESS: iCloud keeps only the name here; reading would start a download behind the user's back.
        if s.st_flags & 0x4000_0000 != 0 { throw RewarpError.notDownloaded }
        guard access(url.path, R_OK) == 0, access(url.deletingLastPathComponent().path, W_OK) == 0 else { throw RewarpError.noPermission }
    }

    /// Waits until size and time stand still, so a file that is still being written is left alone.
    static func waitUntilQuiet(_ url: URL, quiet: Duration = .milliseconds(250), limit: Duration = .seconds(60)) async throws -> Stamp {
        let end = ContinuousClock.now + limit
        guard var last = Stamp(url) else { throw RewarpError.changedMeanwhile }
        while ContinuousClock.now < end {
            try await Task.sleep(for: quiet)
            guard let now = Stamp(url) else { throw RewarpError.changedMeanwhile }
            if now == last { return now }
            last = now
        }
        throw RewarpError.stillWriting
    }

    /// A copy with everything attached. On the same APFS disk it is a clone: instant, and no space until one side changes.
    static func clone(_ from: URL, to: URL) throws {
        guard copyfile(from.path, to.path, nil, copyfile_flags_t(COPYFILE_ALL | COPYFILE_EXCL | COPYFILE_CLONE)) == 0 else { throw posix() }
        guard let a = Stamp(from), let b = Stamp(to), a.size == b.size else {
            unlink(to.path)
            throw RewarpError.failed("backup")
        }
    }

    /// Puts `new` in the place of `old` in one step: at any moment there is a whole file under that name.
    /// What was there ends up at `new`.
    static func swap(_ new: URL, into old: URL) throws {
        if renamex_np(new.path, old.path, UInt32(RENAME_SWAP)) == 0 { return }
        guard errno == ENOTSUP || errno == EINVAL else { throw posix() }
        // Disks without swap (exFAT sticks, some servers): rename replaces in one step too.
        guard rename(new.path, old.path) == 0 else { throw posix() }
    }

    /// Swap, but only for the file we mean. If somebody saved in the last instant, theirs goes back in, and if even
    /// that fails it is put beside it: it must never stay in the scratch folder, which is deleted.
    static func swap(_ new: URL, into old: URL, expecting stamp: Stamp) throws {
        try swap(new, into: old)
        guard let out = Stamp(new), out != stamp else { return }
        do { try swap(new, into: old) } catch { try? moveExclusive(new, to: free(old)) }
        throw RewarpError.changedMeanwhile
    }

    /// Moves without ever replacing a file that is already there.
    static func moveExclusive(_ from: URL, to: URL) throws {
        if renamex_np(from.path, to.path, UInt32(RENAME_EXCL)) == 0 { return }
        guard errno == ENOTSUP || errno == EINVAL else { throw posix() }
        guard !exists(to) else { throw RewarpError.failed("exists") }
        guard rename(from.path, to.path) == 0 else { throw posix() }
    }

    static func isFolder(_ url: URL) -> Bool { var s = stat(); return lstat(url.path, &s) == 0 && s.st_mode & S_IFMT == S_IFDIR }
    static func exists(_ url: URL) -> Bool { var s = stat(); return lstat(url.path, &s) == 0 }

    /// «photo.jpg», or «photo 2.jpg» when that name is taken, like Finder does it.
    static func free(_ url: URL, except mine: URL? = nil) -> URL {
        if !exists(url) || url.path == mine?.path { return url }
        let folder = url.deletingLastPathComponent(), ext = url.pathExtension, stem = url.deletingPathExtension().lastPathComponent
        for n in 2...9_999 {
            let u = folder.appendingPathComponent(ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)")
            if !exists(u) { return u }
        }
        return folder.appendingPathComponent("\(stem) \(UUID().uuidString).\(ext)")
    }

    static func scratch(near url: URL) throws -> URL {
        do { return try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true) }
        catch { throw RewarpError.noPermission }
    }

    /// The new file stays the same file to its owner: tags, comment, rights, creation date and the quarantine mark.
    static func inherit(from old: URL, to new: URL, private clean: Bool) {
        let size = listxattr(old.path, nil, 0, XATTR_NOFOLLOW)
        if size > 0 {
            var names = [CChar](repeating: 0, count: size)
            let got = listxattr(old.path, &names, size, XATTR_NOFOLLOW)
            for raw in names.prefix(max(0, got)).split(separator: 0) {
                let name = String(decoding: raw.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                // Facts about the old bytes, not about the file.
                if ["com.apple.ResourceFork", "com.apple.TextEncoding", "com.apple.decmpfs"].contains(name) { continue }
                // +nometa also drops where it was downloaded from and any comment; the safety mark stays.
                if clean, !["com.apple.quarantine", "com.apple.metadata:_kMDItemUserTags"].contains(name) { continue }
                let n = getxattr(old.path, name, nil, 0, 0, XATTR_NOFOLLOW)
                guard n >= 0 else { continue }
                var value = [UInt8](repeating: 0, count: n)
                if getxattr(old.path, name, &value, n, 0, XATTR_NOFOLLOW) == n { setxattr(new.path, name, value, n, 0, XATTR_NOFOLLOW) }
            }
        }
        var s = stat()
        if lstat(old.path, &s) == 0 { chmod(new.path, s.st_mode & 0o777) }
        if !clean, let born = (try? FileManager.default.attributesOfItem(atPath: old.path))?[.creationDate] as? Date {
            try? FileManager.default.setAttributes([.creationDate: born], ofItemAtPath: new.path)
        }
    }

    static func posix(_ code: Int32 = errno) -> RewarpError {
        switch code {
        case ENOSPC, EDQUOT: return .noSpace
        case EACCES, EPERM, EROFS: return .noPermission
        case ENOENT: return .changedMeanwhile
        default: return .failed("errno \(code)")
        }
    }
}

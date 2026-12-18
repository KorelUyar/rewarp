import Foundation

/// One finished conversion, and what is needed to take it back.
public struct Record: Codable, Identifiable, Sendable, Equatable {
    public let id: UUID
    public let date: Date
    public let originalName: String
    public let from: Format
    public let to: Format
    public let modifiers: Modifiers
    public let before: Int64
    public let after: Int64
    /// Where the result was put. It may have been moved since.
    public internal(set) var output: URL
    var stamp: Files.Stamp
    var pages: URL?
    public internal(set) var repackaged = false
    public internal(set) var undone = false
    /// Made from a folder: how many files went in. The folder stays, so there is no original to keep.
    public internal(set) var merged: Int?
}

/// Keeps the originals, each in its own folder next to a small record. The folder is the only truth: no index that
/// could disagree with it.
final class Vault: @unchecked Sendable {
    let root: URL
    private let lock = NSLock()
    private var records: [UUID: Record] = [:]

    init(root: URL) throws {
        self.root = root
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for dir in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
            if let d = try? Data(contentsOf: dir.appendingPathComponent("record.json")), let r = try? JSONDecoder().decode(Record.self, from: d) { records[r.id] = r }
        }
    }

    private func folder(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }
    /// Always under a fixed name: the user's file name is never part of a path in here.
    func original(_ id: UUID) -> URL { folder(id).appendingPathComponent("original") }

    func keep(_ file: URL, id: UUID) throws {
        do { try FileManager.default.createDirectory(at: folder(id), withIntermediateDirectories: true) } catch { throw RewarpError.noSpace }
        try Files.clone(file, to: original(id))
    }

    func save(_ r: Record) throws {
        let d = try JSONEncoder().encode(r)
        try FileManager.default.createDirectory(at: folder(r.id), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try d.write(to: folder(r.id).appendingPathComponent("record.json"), options: .atomic)
        lock.withLock { records[r.id] = r }
    }

    func drop(_ id: UUID) {
        lock.withLock { _ = records.removeValue(forKey: id) }
        try? FileManager.default.removeItem(at: folder(id))
    }

    var all: [Record] { lock.withLock { records.values.sorted { $0.date > $1.date } } }
    func get(_ id: UUID) -> Record? { lock.withLock { records[id] } }

    /// The record whose result is this very file, untouched since.
    func match(_ stamp: Files.Stamp) -> Record? { lock.withLock { records.values.filter { !$0.undone && $0.stamp == stamp }.max { $0.date < $1.date } } }

    func expire(before date: Date) { for r in all where r.date < date { drop(r.id) } }

    var bytes: Int64 { all.reduce(0) { $0 + (Files.Stamp(original($1.id))?.size ?? 0) } }
}

extension Record {
    /// For stills of the app only.
    public static func demo(_ old: String, _ output: URL, _ before: Int64, _ after: Int64, from: Format, to: Format, mods: Modifiers = Modifiers(), merged: Int? = nil, ago: TimeInterval = 120) -> Record {
        Record(id: UUID(), date: Date().addingTimeInterval(-ago), originalName: old, from: from, to: to, modifiers: mods,
               before: before, after: after, output: output, stamp: Files.Stamp(URL(fileURLWithPath: "/"))!, pages: nil, repackaged: false, merged: merged)
    }

    public static func demo(_ old: String, _ output: URL, _ before: Int64, _ after: Int64, _ repackaged: Bool) -> Record {
        Record(id: UUID(), date: Date(), originalName: old, from: Format(ext: (old as NSString).pathExtension) ?? .jpg, to: Format(ext: output.pathExtension) ?? .jpg, modifiers: Modifiers(),
               before: before, after: after, output: output, stamp: Files.Stamp(URL(fileURLWithPath: "/"))!, pages: nil, repackaged: repackaged)
    }
}

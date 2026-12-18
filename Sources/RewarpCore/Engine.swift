import Foundation

/// What the app shows about one file, from the rename to the end.
public struct Job: Identifiable, Sendable {
    public enum State: Sendable, Equatable {
        case waiting
        case converting(Double)
        case done(Record)
        case restored                 // renamed back: the original is there again
        case failed(RewarpError)
        case cancelled
    }
    public let id: UUID
    /// The file as the user named it, and as it was called before.
    public let file: URL
    public let oldName: String
    public let from: Format
    public let to: Format
    public let modifiers: Modifiers
    public var state: State = .waiting
    /// A folder that becomes one file.
    public var folder = false

    public init(id: UUID, file: URL, oldName: String, from: Format, to: Format, modifiers: Modifiers, state: State = .waiting) {
        (self.id, self.file, self.oldName, self.from, self.to, self.modifiers, self.state) = (id, file, oldName, from, to, modifiers, state)
    }
}

/// Turns renames into conversions. Order for every file: wait until it is quiet, keep the original, convert into a
/// scratch folder, check nobody touched the file, swap. A crash at any point leaves the user's file whole.
public actor Engine {
    public typealias Update = @Sendable (Job) -> Void

    private let vault: Vault
    private let update: Update
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var busy: Set<UInt64> = []
    private var light = Gate(4), heavy = Gate(1)

    public init(store: URL, update: @escaping Update) throws {
        vault = try Vault(root: store)
        self.update = update
    }

    public static var defaultStore: URL {
        URL.applicationSupportDirectory.appendingPathComponent("Rewarp/Originals", isDirectory: true)
    }

    public var history: [Record] { vault.all }
    public var storedBytes: Int64 { vault.bytes }
    public func expire(before date: Date) { vault.expire(before: date) }

    /// Is this rename a request for us? nil = none of our business, and then nothing is shown either.
    static func request(old: URL, new: URL) -> (from: Format, to: Format, name: ParsedName)? {
        guard let before = ParsedName(old.lastPathComponent), let after = ParsedName(new.lastPathComponent),
              let was = before.format, let to = after.format else { return nil }
        // Asked for something new: another format, or modifiers that were not in the name already.
        let asked = !after.modifiers.isEmpty && after.modifiers != before.modifiers
        guard was != to || asked else { return nil }
        let from = Sniffer.format(of: new) ?? was
        if from == to && after.modifiers.isEmpty { return nil }                    // the name was wrong before, now it is right
        // A text file that gets another text name is somebody's source code, not a document.
        if was == .txt && to == .html || was == .html && to == .txt { return nil }
        return (from, to, after)
    }

    /// Places where files are renamed by programs all day.
    static func isWorkshop(_ url: URL) -> Bool {
        var dir = url.deletingLastPathComponent()
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        while dir.path.count > 1, dir.path != home {
            let name = dir.lastPathComponent
            if name.hasPrefix(".") || name == "node_modules" { return true }
            let ext = dir.pathExtension.lowercased()
            if ["app", "photoslibrary", "musiclibrary", "fcpbundle", "imovielibrary", "bundle", "framework", "xcodeproj", "pages", "numbers", "key", "rtfd"].contains(ext) { return true }
            if Files.exists(dir.appendingPathComponent(".git")) { return true }
            let up = dir.deletingLastPathComponent()
            if up.path == dir.path { break }
            dir = up
        }
        return false
    }

    @discardableResult
    public func renamed(_ old: URL, to new: URL) -> UUID? {
        if let stamp = Files.Stamp(new), let name = ParsedName(new.lastPathComponent), name.modifiers.isEmpty,
           let record = vault.match(stamp), name.format == Format(ext: (record.originalName as NSString).pathExtension) {
            return restoreInPlace(record, at: new, oldName: old.lastPathComponent)
        }
        if Files.isFolder(new) { return folderRenamed(old, to: new) }
        guard !Self.isWorkshop(new), let r = Self.request(old: old, new: new), let stamp = Files.Stamp(new), !busy.contains(stamp.inode) else { return nil }
        busy.insert(stamp.inode)
        let job = Job(id: UUID(), file: new, oldName: old.lastPathComponent, from: r.from, to: r.to, modifiers: r.name.modifiers)
        update(job)
        tasks[job.id] = Task {
            await self.run(job, r.name)
            self.busy.remove(stamp.inode)
            self.tasks[job.id] = nil
        }
        return job.id
    }

    /// `Scans` → `Scans.pdf`: the folder gets its name back and a PDF of what is in it appears next to it.
    private func folderRenamed(_ old: URL, to new: URL) -> UUID? {
        guard !Self.isWorkshop(new), old.pathExtension.isEmpty, let name = ParsedName(new.lastPathComponent), name.modifiers.isEmpty,
              name.format == .pdf, let stamp = Files.Stamp(new), !busy.contains(stamp.inode) else { return nil }
        busy.insert(stamp.inode)
        var job = Job(id: UUID(), file: new, oldName: old.lastPathComponent, from: .pdf, to: .pdf, modifiers: Modifiers())
        job.folder = true
        update(job)
        tasks[job.id] = Task {
            var j = job
            do { j.state = .done(try await self.merge(job, back: old)) }
            catch is CancellationError { j.state = .cancelled }
            catch let e as RewarpError { j.state = .failed(e) }
            catch { j.state = .failed(.failed((error as NSError).domain)) }
            self.update(j)
            self.busy.remove(stamp.inode)
            self.tasks[job.id] = nil
        }
        return job.id
    }

    private func merge(_ job: Job, back old: URL) async throws -> Record {
        // The folder is named back first, so whatever happens next it is where and what it was.
        try? await Task.sleep(for: .milliseconds(300))
        var folder = job.file
        if !Files.exists(old), (try? Files.moveExclusive(job.file, to: old)) != nil { folder = old }
        let files = try Merge.sources(folder)
        let scratch = try Files.scratch(near: folder)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let output = scratch.appendingPathComponent("out.pdf")
        var shown = job
        shown.state = .converting(0)
        update(shown)
        let send = update, pace = Pace(), frozen = shown
        try await Task.detached(priority: .userInitiated) {
            try Merge.pdf(files, output: output) { p in
                guard pace.allows(p) else { return }
                var j = frozen; j.state = .converting(p); send(j)
            }
        }.cancelling()
        pace.close()
        try Task.checkCancellation()
        let final = Files.free(folder.deletingLastPathComponent().appendingPathComponent(job.file.lastPathComponent))
        try Files.moveExclusive(output, to: final)
        guard let made = Files.Stamp(final) else { throw RewarpError.failed("empty") }
        let before = files.reduce(Int64(0)) { $0 + (Files.Stamp($1.0)?.size ?? 0) }
        let record = Record(id: job.id, date: Date(), originalName: folder.lastPathComponent, from: .pdf, to: .pdf, modifiers: Modifiers(),
                            before: before, after: made.size, output: final, stamp: made, pages: nil, repackaged: false, merged: files.count)
        try vault.save(record)
        return record
    }

    public func cancel(_ id: UUID) { tasks[id]?.cancel() }
    /// For tests and for quitting: until nothing runs any more.
    public func idle() async { while let t = tasks.values.first { await t.value; await Task.yield() } }

    private func run(_ job: Job, _ name: ParsedName) async {
        var job = job
        do {
            try Converter.check(from: job.from, to: job.to, mods: job.modifiers)
            let gate = job.from.kind == .video ? heavy : light
            await gate.enter()
            let result: Result<Record, Error>
            do { result = .success(try await perform(job, name)) } catch { result = .failure(error) }
            await gate.leave()
            job.state = .done(try result.get())
        } catch is CancellationError {
            job.state = .cancelled
        } catch let e as RewarpError {
            job.state = .failed(e)
        } catch {
            job.state = .failed((error as NSError).code == NSFileWriteOutOfSpaceError ? .noSpace : .failed((error as NSError).domain))
        }
        update(job)
    }

    private func perform(_ job: Job, _ name: ParsedName) async throws -> Record {
        try Task.checkCancellation()
        try Files.check(job.file)
        let stamp = try await Files.waitUntilQuiet(job.file)

        // Already one of our results and untouched: start from the first original, so quality never drops twice.
        let parent = vault.match(stamp).flatMap { r in Files.exists(vault.original(r.id)) && r.modifiers.isEmpty ? r : nil }
        let scratch = try Files.scratch(near: job.file)
        defer { try? FileManager.default.removeItem(at: scratch) }

        try vault.keep(job.file, id: job.id)
        var committed = false
        defer { if !committed { vault.drop(job.id) } }

        var source = vault.original(job.id), from = job.from
        if let parent, let f = Sniffer.format(of: vault.original(parent.id)) ?? Format(ext: (parent.originalName as NSString).pathExtension),
           (try? Converter.check(from: f, to: job.to, mods: job.modifiers)) != nil {
            source = vault.original(parent.id); from = f
        }
        // Some frameworks go by the extension, so the source gets the right one for the time of reading.
        let input = scratch.appendingPathComponent("in.\(from == .raw ? ((parent?.originalName ?? job.oldName) as NSString).pathExtension : from.rawValue)")
        try Files.clone(source, to: input)
        let output = scratch.appendingPathComponent("out.\(name.ext)")

        var shown = job
        shown.state = .converting(0)
        update(shown)
        let send = update, pace = Pace()
        let frozen = shown
        let made = try await Task.detached(priority: .userInitiated) { [from] in
            try await Converter.convert(input, from: from, to: job.to, mods: job.modifiers, output: output) { p in
                guard pace.allows(p) else { return }
                var j = frozen
                j.state = .converting(p)
                send(j)
            }
        }.cancelling()
        pace.close()

        try Task.checkCancellation()
        Files.inherit(from: job.file, to: output, private: job.modifiers.noMetadata)
        guard Files.Stamp(job.file) == stamp else { throw RewarpError.changedMeanwhile }

        // The record is on disk before the swap, so even a crash in the middle leaves a way back. The result's stamp
        // is known already: a rename keeps inode, size and date.
        guard let made2 = Files.Stamp(output) else { throw RewarpError.failed("empty") }
        let folder = job.file.deletingLastPathComponent()
        let same = name.cleanName == job.file.lastPathComponent
        let final = same ? job.file : Files.free(folder.appendingPathComponent(name.cleanName))
        var record = Record(id: job.id, date: Date(), originalName: job.oldName, from: job.from, to: job.to, modifiers: job.modifiers,
                            before: stamp.size, after: made2.size, output: final, stamp: made2, pages: nil, repackaged: made.repackaged)
        try vault.save(record)
        // First the name, then the content, in two steps that each leave a whole file. To Finder it stays the same
        // file this way: it keeps its place in the window and its selection.
        if !same {
            guard Files.Stamp(job.file) == stamp else { throw RewarpError.changedMeanwhile }
            try Files.moveExclusive(job.file, to: final)
            try? await Task.sleep(for: .milliseconds(300))          // Finder has to see the new name before the new content
        }
        func nameBack() { if !same { try? Files.moveExclusive(final, to: job.file) } }
        do { try Files.swap(output, into: final, expecting: stamp) } catch { nameBack(); throw error }
        committed = true
        if let p = made.pages {
            let to = Files.free(folder.appendingPathComponent("\(name.stem) pages", isDirectory: true))
            if (try? Files.moveExclusive(p, to: to)) != nil { record.pages = to; try? vault.save(record) }
        }
        return record
    }

    // MARK: undo

    /// The result was renamed back: swap the original in under that name.
    private func restoreInPlace(_ record: Record, at file: URL, oldName: String) -> UUID {
        var job = Job(id: UUID(), file: file, oldName: oldName, from: record.to, to: record.from, modifiers: Modifiers())
        do {
            guard Files.exists(vault.original(record.id)) else { throw RewarpError.originalGone }
            let scratch = try Files.scratch(near: file)
            defer { try? FileManager.default.removeItem(at: scratch) }
            let copy = scratch.appendingPathComponent("back")
            try Files.clone(vault.original(record.id), to: copy)
            try Files.swap(copy, into: file, expecting: record.stamp)
            finish(record)
            job.state = .restored
        } catch { job.state = .failed(error as? RewarpError ?? .failed("restore")) }
        update(job)
        return job.id
    }

    /// Undo from the app. Returns where the original is now. A result that was edited since stays next to it.
    @discardableResult
    public func undo(_ id: UUID) throws -> URL {
        guard let record = vault.get(id), !record.undone else { throw RewarpError.originalGone }
        if record.merged != nil {
            // The folder is still there; only the file made from it goes, to the Bin, and only if nobody changed it.
            if Files.Stamp(record.output) == record.stamp { try? FileManager.default.trashItem(at: record.output, resultingItemURL: nil) }
            finish(record)
            return record.output.deletingLastPathComponent().appendingPathComponent(record.originalName)
        }
        guard Files.exists(vault.original(id)) else { throw RewarpError.originalGone }
        let folder = record.output.deletingLastPathComponent()
        let untouched = Files.Stamp(record.output) == record.stamp
        let wanted = folder.appendingPathComponent(record.originalName)
        let scratch: URL
        do { scratch = try Files.scratch(near: folder) } catch { throw RewarpError.noPermission }
        defer { try? FileManager.default.removeItem(at: scratch) }
        let copy = scratch.appendingPathComponent("back")
        try Files.clone(vault.original(id), to: copy)
        var target = wanted
        if untouched, wanted.path == record.output.path {
            try Files.swap(copy, into: wanted, expecting: record.stamp)
        } else {
            target = Files.free(wanted)
            try Files.moveExclusive(copy, to: target)
            if untouched, Files.Stamp(record.output) == record.stamp { unlink(record.output.path) }
        }
        finish(record)
        return target
    }

    private func finish(_ record: Record) {
        var r = record
        r.undone = true
        try? vault.save(r)
        if let p = r.pages { try? FileManager.default.trashItem(at: p, resultingItemURL: nil) }
    }
}

/// Lets a few conversions run side by side, the rest wait in line.
actor Gate {
    private var free: Int
    private var line: [CheckedContinuation<Void, Never>] = []
    init(_ n: Int) { free = n }
    func enter() async {
        if free > 0 { free -= 1; return }
        await withCheckedContinuation { line.append($0) }
    }
    func leave() { if line.isEmpty { free += 1 } else { line.removeFirst().resume() } }
}

/// At most 30 progress updates a second, never backwards, none after the end.
final class Pace: @unchecked Sendable {
    private let lock = NSLock()
    private var last = 0.0, time = ContinuousClock.now - .seconds(1), closed = false
    func allows(_ p: Double) -> Bool {
        lock.withLock {
            let now = ContinuousClock.now
            guard !closed, p > last, now - time > .milliseconds(33) || p >= 1 else { return false }
            last = p; time = now
            return true
        }
    }
    func close() { lock.withLock { closed = true } }
}

extension Task where Failure == Error {
    /// Waits for a detached task and passes a cancel on to it.
    func cancelling() async throws -> Success {
        try await withTaskCancellationHandler { try await value } onCancel: { cancel() }
    }
}

import Foundation
@testable import RewarpCore

/// A folder of its own with an engine on it. Media comes from ffmpeg, which only the tests need.
final class Desk: @unchecked Sendable {
    let dir: URL, store: URL
    private(set) var engine: Engine!
    private let lock = NSLock()
    private var log: [Job] = []

    init() throws {
        let base = URL(fileURLWithPath: "/private/tmp/rewarp-tests/\(UUID().uuidString)")
        dir = base.appendingPathComponent("desk"); store = base.appendingPathComponent("store")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        engine = try Engine(store: store) { [weak self] j in self?.lock.withLock { self?.log.append(j) } }
    }
    deinit { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent()) }

    subscript(_ name: String) -> URL { dir.appendingPathComponent(name) }
    var jobs: [Job] { lock.withLock { log } }
    var last: Job.State? { jobs.last?.state }
    var names: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted() }
    func data(_ n: String) -> Data? { try? Data(contentsOf: self[n]) }
    func size(_ n: String) -> Int { data(n)?.count ?? 0 }

    @discardableResult
    func rename(_ a: String, _ b: String) async throws -> Job.State? {
        try FileManager.default.moveItem(at: self[a], to: self[b])
        let id = await engine.renamed(self[a], to: self[b])
        await engine.idle()
        return id == nil ? nil : jobs.last { $0.id == id }?.state
    }

    func ffmpeg(_ args: String, _ out: String) throws { try sh("/opt/homebrew/bin/ffmpeg", ["-v", "error", "-y"] + args.split(separator: " ").map(String.init) + [self[out].path]) }
    func photo(_ n: String, _ size: String = "1600x1200") throws { try ffmpeg("-f lavfi -i mandelbrot=s=\(size) -frames:v 1 -update 1", n) }
    func heic(_ n: String) throws { try photo("t.png"); try sh("/usr/bin/sips", ["-s", "format", "heic", self["t.png"].path, "--out", self[n].path]); try FileManager.default.removeItem(at: self["t.png"]) }
    func clip(_ n: String, _ seconds: Int = 4, codec: String = "-c:v libx264 -pix_fmt yuv420p", size: String = "1920x1080") throws {
        try ffmpeg("-f lavfi -i testsrc2=s=\(size):r=30:d=\(seconds) -f lavfi -i sine=f=440:d=\(seconds) \(codec) -c:a aac -ac 2", n)
    }
    func sh(_ tool: String, _ args: [String]) throws {
        let p = Process(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = args; p.standardOutput = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        if p.terminationStatus != 0 { throw RewarpError.failed("\(tool) \(args)") }
    }
    func probe(_ n: String, _ entries: String, _ stream: String = "v:0") throws -> String {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/ffprobe")
        p.arguments = ["-v", "error", "-select_streams", stream, "-show_entries", entries, "-of", "csv=p=0", self[n].path]
        p.standardOutput = pipe
        try p.run()
        let d = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        return String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ",")))   // ffprobe ends some lines with a comma
    }
}

extension Job.State {
    var record: Record? { if case .done(let r) = self { return r }; return nil }
    var error: RewarpError? { if case .failed(let e) = self { return e }; return nil }
}

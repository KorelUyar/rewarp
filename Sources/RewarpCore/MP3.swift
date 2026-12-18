import AVFoundation
import Foundation

/// MP3 through LAME, which runs as a program of its own beside the app and gets nothing but plain samples.
enum MP3 {
    /// Inside the app only the program we ship and sign. Outside (tests, command line) the one named by REWARP_LAME.
    private static var program: URL? {
        let app = Bundle.main.bundleURL
        let u = app.pathExtension == "app" ? app.appendingPathComponent("Contents/Helpers/lame") : ProcessInfo.processInfo.environment["REWARP_LAME"].map { URL(fileURLWithPath: $0) }
        return u.flatMap { FileManager.default.isExecutableFile(atPath: $0.path) ? $0 : nil }
    }

    static func convert(_ asset: AVAsset, _ audio: [AVAssetTrack], _ seconds: Double, mods: Modifiers, metadata: [AVMetadataItem], _ output: URL, _ progress: @escaping Progress) async throws {
        guard let program, let d = try await audio[0].load(.formatDescriptions).first, let a = CMAudioFormatDescriptionGetStreamBasicDescription(d)?.pointee else { throw RewarpError.failed("lame") }
        let rate = MediaConverter.commonRate(a.mSampleRate), channels = a.mChannelsPerFrame == 1 ? 1 : 2
        var args = ["--quiet", "-r", "-s", String(rate / 1000), "--bitwidth", "16", "--signed", "--little-endian", "-m", channels == 1 ? "m" : "j"]
        if let limit = mods.maxBytes {
            let steps = rate >= 32_000 ? [32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256] : [8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128]
            guard let k = steps.last(where: { Double($0) * 1000 <= Double(limit) * 8 * 0.97 / seconds }) else { throw RewarpError.tooSmallTarget }
            args += ["--cbr", "-b", String(k)]
        } else { args += ["-V", mods.min ? "6" : "2"] }
        let tag = mods.noMetadata ? Data() : await id3(metadata)
        let raw = output.appendingPathExtension("raw")
        defer { try? FileManager.default.removeItem(at: raw) }

        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderAudioMixOutput(audioTracks: audio, audioSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false,
                                                                                  AVLinearPCMIsBigEndianKey: false, AVNumberOfChannelsKey: channels, AVSampleRateKey: rate])
        guard reader.canAdd(out) else { throw RewarpError.unreadable }
        reader.add(out)
        guard reader.startReading() else { throw RewarpError.unreadable }

        let p = Process(), pipe = Pipe()
        p.executableURL = program
        p.arguments = args + ["-", raw.path]
        p.environment = ["LC_ALL": "en_US.UTF-8"]
        p.standardInput = pipe
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        let to = pipe.fileHandleForWriting
        _ = fcntl(to.fileDescriptor, F_SETNOSIGPIPE, 1)          // if it dies we want an error, not to die with it
        try p.run()
        do {
            while let b = out.copyNextSampleBuffer() {
                try Task.checkCancellation()
                if let block = CMSampleBufferGetDataBuffer(b) { try to.write(contentsOf: block.dataBytes()) }
                progress(min(0.99, CMSampleBufferGetPresentationTimeStamp(b).seconds / seconds))
            }
            guard reader.status == .completed else { throw RewarpError.unreadable }
            try to.close()
        } catch {
            reader.cancelReading(); try? to.close(); p.terminate(); p.waitUntilExit()
            if error is CancellationError || error is RewarpError { throw error }
            throw RewarpError.failed("lame")
        }
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw RewarpError.failed("lame \(p.terminationStatus)") }
        guard FileManager.default.createFile(atPath: output.path, contents: tag) else { throw RewarpError.noSpace }
        let file = try FileHandle(forWritingTo: output), from = try FileHandle(forReadingFrom: raw)
        defer { try? file.close(); try? from.close() }
        try file.seekToEnd()
        while let part = try from.read(upToCount: 1 << 20), !part.isEmpty { try file.write(contentsOf: part) }
        if let limit = mods.maxBytes, let n = try FileManager.default.attributesOfItem(atPath: output.path)[.size] as? Int, n > limit { throw RewarpError.tooSmallTarget }
    }

    /// Title, artist and album as an ID3v2.3 tag. Written here, so no text out of a file ever becomes an argument.
    private static func id3(_ metadata: [AVMetadataItem]) async -> Data {
        var frames = Data()
        func big(_ n: Int) -> [UInt8] { [24, 16, 8, 0].map { UInt8(n >> $0 & 0xFF) } }
        for (id, name) in [(AVMetadataIdentifier.commonIdentifierTitle, "TIT2"), (.commonIdentifierArtist, "TPE1"), (.commonIdentifierAlbumName, "TALB")] {
            guard let text = try? await AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: id).first?.load(.stringValue), !text.isEmpty else { continue }
            let body: [UInt8] = [1, 0xFF, 0xFE] + String(text.prefix(1000)).utf16.flatMap { u -> [UInt8] in [UInt8(u & 0xFF), UInt8(u >> 8)] }        // UTF-16 with its mark
            frames.append(contentsOf: Array(name.utf8) + big(body.count))
            frames.append(contentsOf: [0, 0] + body)
        }
        guard !frames.isEmpty else { return Data() }
        let size = [21, 14, 7, 0].map { UInt8(frames.count >> $0 & 0x7F) }          // seven bits a byte
        let head: [UInt8] = Array("ID3".utf8) + [3, 0, 0] + size
        return Data(head) + frames
    }
}

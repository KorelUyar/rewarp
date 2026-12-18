import AVFoundation
import Foundation
import ImageIO
import VideoToolbox

enum MediaConverter {
    static func fileType(_ f: Format) -> AVFileType? {
        switch f {
        case .mp4: return .mp4
        case .mov: return .mov
        case .m4v: return .m4v
        case .m4a: return .m4a
        case .wav: return .wav
        case .aiff: return .aiff
        case .caf: return .caf
        default: return nil
        }
    }

    static func convert(_ input: URL, from: Format, to: Format, mods: Modifiers, output: URL, progress: @escaping Progress) async throws -> Bool {
        let asset = AVURLAsset(url: input, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true,
                                                        AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue])
        let (duration, protected, tracks, metadata): (CMTime, Bool, [AVAssetTrack], [AVMetadataItem])
        do { (duration, protected, tracks, metadata) = try await asset.load(.duration, .hasProtectedContent, .tracks, .metadata) }
        catch { throw from == .avi ? RewarpError.unknownCodec : .unreadable }      // the length was checked, so it's Xvid or the like
        guard !protected else { throw RewarpError.protected }
        let seconds = duration.seconds
        guard seconds.isFinite, seconds > 0 else { throw RewarpError.unreadable }
        let audio = tracks.filter { $0.mediaType == .audio }, video = tracks.first { $0.mediaType == .video }

        for t in (to.kind == .audio ? audio : [video].compactMap { $0 } + audio) {
            guard (try? await t.load(.isDecodable)) ?? true else { throw RewarpError.unknownCodec }
        }

        if to.kind == .audio {
            guard !audio.isEmpty else { throw RewarpError.noAudio }
            if to == .mp3 { try await MP3.convert(asset, audio, seconds, mods: mods, metadata: metadata, output, progress) }
            else if to == .flac { try await flac(asset, audio, seconds, output, progress) }
            else { try await transcode(asset, video: nil, audio: audio, seconds, to: to, mods: mods, metadata: metadata, output, progress) }
            return false
        }
        guard let video else { throw RewarpError.unreadable }
        if to == .gif { try await gif(asset, seconds, lines: mods.lines, output, progress); return false }

        // Same streams, new container: an iPhone clip becomes an mp4 in a moment and loses nothing.
        if mods.maxBytes == nil, mods.lines == nil, !mods.min, let type = fileType(to),
           await AVAssetExportSession.compatibility(ofExportPreset: AVAssetExportPresetPassthrough, with: asset, outputFileType: type),
           try await plays(tracks), let s = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) {
            s.outputURL = output
            s.outputFileType = type
            s.shouldOptimizeForNetworkUse = true
            if mods.noMetadata { s.metadata = [marker()] }
            let ticker = Task { while !Task.isCancelled { progress(Double(s.progress)); try? await Task.sleep(for: .milliseconds(60)) } }
            await withTaskCancellationHandler { await s.export() } onCancel: { s.cancelExport() }
            ticker.cancel()
            try Task.checkCancellation()
            if s.status == .completed { progress(1); return true }
            try? FileManager.default.removeItem(at: output)
        }
        try await transcode(asset, video: video, audio: audio, seconds, to: to, mods: mods, metadata: metadata, output, progress)
        return false
    }

    /// Codecs an .mp4 is expected to hold. ProRes or MJPEG in an mp4 would be a file nobody can open.
    private static func plays(_ tracks: [AVAssetTrack]) async throws -> Bool {
        for t in tracks where t.mediaType == .video || t.mediaType == .audio {
            for d in try await t.load(.formatDescriptions) {
                let ok: Set<FourCharCode> = [kCMVideoCodecType_H264, kCMVideoCodecType_HEVC, kCMVideoCodecType_HEVCWithAlpha, kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2, kAudioFormatMPEGLayer3, kAudioFormatAC3, kAudioFormatEnhancedAC3]
                if !ok.contains(CMFormatDescriptionGetMediaSubType(d)) { return false }
            }
        }
        return true
    }

    /// An export session with no metadata of its own copies the source's, so give it one harmless line.
    private static func marker() -> AVMetadataItem {
        let m = AVMutableMetadataItem()
        m.identifier = .commonIdentifierSoftware
        m.value = "Rewarp" as NSString
        m.extendedLanguageTag = "und"
        return m
    }

    // MARK: re-encode

    private static func transcode(_ asset: AVAsset, video: AVAssetTrack?, audio: [AVAssetTrack], _ seconds: Double, to: Format, mods: Modifiers,
                                  metadata: [AVMetadataItem], _ output: URL, _ progress: @escaping Progress) async throws {
        guard let type = fileType(to) else { throw RewarpError.unsupported(from: nil, to: to) }
        if mods.maxBytes != nil, to.kind == .audio, to != .m4a { throw RewarpError.modifierNotPossible }
        var limit = mods.maxBytes.map(Double.init)
        for attempt in 0..<3 {
            try? FileManager.default.removeItem(at: output)
            // With a size limit a second pass can be needed. The first one leaves room for it, so the display never
            // stands at 100 % while there is still work to do.
            let from = attempt == 0 ? 0 : 0.9, span = attempt == 0 ? 0.9 : 0.09
            var share: Progress = progress
            if limit != nil { share = { @Sendable (p: Double) in progress(from + p * span) } }
            try await pass(asset, video, audio, seconds, type, to, mods, limit, metadata, output, share)
            guard let wanted = mods.maxBytes else { return }
            let got = (try? FileManager.default.attributesOfItem(atPath: output.path)[.size] as? Int) ?? 0
            if got <= wanted { return }
            // The encoder only aims at a bitrate. Over the limit: aim lower by what it missed.
            limit = (limit ?? 0) * Double(wanted) / Double(got) * 0.95
            if attempt == 2 { throw RewarpError.tooSmallTarget }
        }
    }

    private static func pass(_ asset: AVAsset, _ video: AVAssetTrack?, _ audio: [AVAssetTrack], _ seconds: Double, _ type: AVFileType, _ to: Format, _ mods: Modifiers,
                             _ limit: Double?, _ metadata: [AVMetadataItem], _ output: URL, _ progress: @escaping Progress) async throws {
        let reader: AVAssetReader, writer: AVAssetWriter
        do { reader = try AVAssetReader(asset: asset); writer = try AVAssetWriter(outputURL: output, fileType: type) }
        catch { throw RewarpError.unreadable }
        if !mods.noMetadata { writer.metadata = metadata }
        writer.shouldOptimizeForNetworkUse = type == .mp4 || type == .m4v || type == .m4a
        var pumps: [(AVAssetReaderOutput, AVAssetWriterInput)] = []

        var rate = 44_100.0, channels = 2
        if let first = audio.first, let d = try await first.load(.formatDescriptions).first, let a = CMAudioFormatDescriptionGetStreamBasicDescription(d)?.pointee {
            rate = a.mSampleRate; channels = Int(a.mChannelsPerFrame)
        }
        // 64 kbit/s per channel is where AAC stops sounding like AAC, 128 is the ceiling worth paying for.
        var audioBits = audio.isEmpty ? 0.0 : Double(min(channels, 2)) * (mods.min ? 64_000 : 128_000)
        let budget = limit.map { $0 * 8 * 0.92 / seconds }
        if let budget, !audio.isEmpty { audioBits = video == nil ? min(audioBits, budget) : min(audioBits, max(48_000, budget * 0.15)) }

        if let video {
            let (natural, transform, fps, sourceRate, formats) = try await video.load(.naturalSize, .preferredTransform, .nominalFrameRate, .estimatedDataRate, .formatDescriptions)
            let d = formats.first
            let hevc = d.map { CMFormatDescriptionGetMediaSubType($0) == kCMVideoCodecType_HEVC } ?? false
            let ext = d.flatMap { CMFormatDescriptionGetExtensions($0) as? [CFString: Any] } ?? [:]
            let transfer = ext[kCMFormatDescriptionExtension_TransferFunction] as? String
            let hdr = hevc && [kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String, kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String].contains(transfer ?? "")
            let w = Double(abs(natural.width)), h = Double(abs(natural.height))
            guard w > 0, h > 0 else { throw RewarpError.unreadable }
            let hz: Double = fps > 0 ? Double(min(fps, 120)) : 30
            var k: Double = 1
            if let lines = mods.lines { k = min(1, Double(lines) / min(w, h)) }
            if mods.min, mods.lines == nil { k = min(1, 1080 / min(w, h)) }
            var bits: Double
            if let budget {
                bits = budget - audioBits
                guard bits > 40_000 else { throw RewarpError.tooSmallTarget }
                // Fewer pixels look better than blocks: keep at least 0.045 bits for each pixel of each frame.
                let need: Double = w * h * hz * (hevc ? 0.03 : 0.045)
                k = min(k, max((bits / need).squareRoot(), 144 / min(w, h)))
                bits = min(bits, Double(sourceRate) * 1.05)
            } else {
                let perPixel: Double = (mods.min ? 0.055 : 0.12) * (hevc ? 0.65 : 1)
                bits = w * k * h * k * hz * perPixel
                if sourceRate > 0 { bits = min(bits, Double(sourceRate)) }
            }
            let even = { (v: Double) in max(2, Int((v / 2).rounded()) * 2) }
            var compression: [String: Any] = [AVVideoAverageBitRateKey: Int(bits), AVVideoExpectedSourceFrameRateKey: Int(hz.rounded()), AVVideoMaxKeyFrameIntervalDurationKey: 4]
            compression[AVVideoProfileLevelKey] = hevc ? (hdr ? kVTProfileLevel_HEVC_Main10_AutoLevel as String : kVTProfileLevel_HEVC_Main_AutoLevel as String) : AVVideoProfileLevelH264HighAutoLevel
            var settings: [String: Any] = [AVVideoCodecKey: hevc ? AVVideoCodecType.hevc : .h264, AVVideoWidthKey: even(w * k), AVVideoHeightKey: even(h * k),
                                           AVVideoScalingModeKey: AVVideoScalingModeResize, AVVideoCompressionPropertiesKey: compression]
            if let p = ext[kCMFormatDescriptionExtension_ColorPrimaries], let t = transfer, let m = ext[kCMFormatDescriptionExtension_YCbCrMatrix] {
                settings[AVVideoColorPropertiesKey] = [AVVideoColorPrimariesKey: p, AVVideoTransferFunctionKey: t, AVVideoYCbCrMatrixKey: m]
            }
            let pixel = hdr ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            let out = AVAssetReaderTrackOutput(track: video, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: pixel])
            out.alwaysCopiesSampleData = false
            guard writer.canApply(outputSettings: settings, forMediaType: .video) else { throw RewarpError.failed("video settings") }
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            input.transform = transform
            pumps.append((out, input))
        }
        if !audio.isEmpty {
            let wide = to == .wav || to == .aiff || to == .caf
            let ch = wide ? channels : min(channels, 2)
            let pcm: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false, AVNumberOfChannelsKey: ch]
            let hz = wide ? rate : commonRate(rate)
            let out = AVAssetReaderAudioMixOutput(audioTracks: audio, audioSettings: pcm.merging([AVLinearPCMIsBigEndianKey: false, AVSampleRateKey: hz]) { $1 })
            var settings: [String: Any]
            if wide {
                settings = pcm.merging([AVSampleRateKey: hz, AVLinearPCMIsBigEndianKey: to == .aiff]) { $1 }
            } else {
                settings = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: hz, AVNumberOfChannelsKey: ch, AVEncoderBitRateKey: aac(audioBits, ch, hz)]
            }
            if ch > 2 { throw RewarpError.failed("surround") }
            guard writer.canApply(outputSettings: settings, forMediaType: .audio) else { throw RewarpError.failed("audio settings") }
            pumps.append((out, AVAssetWriterInput(mediaType: .audio, outputSettings: settings)))
        }
        for (o, i) in pumps {
            i.expectsMediaDataInRealTime = false
            guard reader.canAdd(o), writer.canAdd(i) else { throw RewarpError.failed("track") }
            reader.add(o); writer.add(i)
        }
        guard reader.startReading() else { throw RewarpError.unreadable }
        guard writer.startWriting() else { throw RewarpError.failed("write") }
        writer.startSession(atSourceTime: .zero)

        // Each track gets its own pump, or the writer waits for the other track for ever.
        await withTaskGroup(of: Void.self) { group in
            for (n, (o, i)) in pumps.enumerated() {
                let box = Pump(output: o, input: i, seconds: seconds, progress: n == 0 ? progress : nil)
                group.addTask { await box.run() }
            }
        }
        if Task.isCancelled { reader.cancelReading(); writer.cancelWriting(); throw CancellationError() }
        if writer.status == .failed { reader.cancelReading(); throw space(writer.error) }       // our side, not the file
        guard reader.status == .completed else { writer.cancelWriting(); throw RewarpError.unreadable }
        await writer.finishWriting()
        guard writer.status == .completed else { throw space(writer.error) }
        progress(1)
    }

    /// The sample rates AAC and MP3 know; anything in between goes up to the next one.
    static func commonRate(_ rate: Double) -> Double {
        [8_000, 11_025, 12_000, 16_000, 22_050, 24_000, 32_000, 44_100, 48_000].first { $0 >= rate } ?? 48_000
    }

    /// The best bitrate up to `bits` the encoder takes at this sample rate. A voice memo at 16 kHz allows far less than music.
    private static func aac(_ bits: Double, _ channels: Int, _ hz: Double) -> Int {
        var steps: [Int] = []
        if let pcm = AVAudioFormat(standardFormatWithSampleRate: hz, channels: AVAudioChannelCount(channels)),
           let out = AVAudioFormat(settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: hz, AVNumberOfChannelsKey: channels]),
           let c = AVAudioConverter(from: pcm, to: out) { steps = (c.applicableEncodeBitRates ?? []).map(\.intValue).filter { $0 > 0 }.sorted() }
        return steps.last { Double($0) <= bits } ?? steps.first ?? Int(min(bits, hz * Double(channels)))
    }

    private static func space(_ e: Error?) -> RewarpError {
        let n = e as NSError?
        return n?.code == AVError.diskFull.rawValue ? .noSpace : .failed(n.map { "\($0.domain) \($0.code)" } ?? "write")
    }

    private final class Pump: @unchecked Sendable {
        let output: AVAssetReaderOutput, input: AVAssetWriterInput, seconds: Double, progress: Progress?
        init(output: AVAssetReaderOutput, input: AVAssetWriterInput, seconds: Double, progress: Progress?) {
            (self.output, self.input, self.seconds, self.progress) = (output, input, seconds, progress)
        }
        func run() async {
            let flag = Flag()
            await withTaskCancellationHandler {
                await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                    var over = false
                    input.requestMediaDataWhenReady(on: DispatchQueue(label: "rewarp.pump")) { [self] in
                        while !over, input.isReadyForMoreMediaData {
                            guard !flag.isSet, let b = output.copyNextSampleBuffer(), input.append(b) else {
                                over = true
                                input.markAsFinished()
                                done.resume()
                                return
                            }
                            progress?(min(0.99, CMSampleBufferGetPresentationTimeStamp(b).seconds / seconds))
                        }
                    }
                }
            } onCancel: { flag.set() }
        }
    }

    final class Flag: @unchecked Sendable {
        private let lock = NSLock(); private var on = false
        var isSet: Bool { lock.withLock { on } }
        func set() { lock.withLock { on = true } }
    }

    // MARK: FLAC, GIF

    private static func flac(_ asset: AVAsset, _ audio: [AVAssetTrack], _ seconds: Double, _ output: URL, _ progress: Progress) async throws {
        guard let d = try await audio[0].load(.formatDescriptions).first, let a = CMAudioFormatDescriptionGetStreamBasicDescription(d)?.pointee else { throw RewarpError.unreadable }
        let deep = a.mBitsPerChannel > 16 || a.mFormatFlags == kAppleLosslessFormatFlag_24BitSourceData
        let channels = AVAudioChannelCount(min(a.mChannelsPerFrame, 2))
        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderAudioMixOutput(audioTracks: audio, audioSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
                                                                                  AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false, AVNumberOfChannelsKey: channels, AVSampleRateKey: a.mSampleRate])
        reader.add(out)
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: a.mSampleRate, channels: channels, interleaved: true) else { throw RewarpError.unreadable }
        let file = try AVAudioFile(forWriting: output, settings: [AVFormatIDKey: kAudioFormatFLAC, AVSampleRateKey: a.mSampleRate, AVNumberOfChannelsKey: channels,
                                                                 AVLinearPCMBitDepthKey: deep ? 24 : 16], commonFormat: .pcmFormatFloat32, interleaved: true)
        guard reader.startReading() else { throw RewarpError.unreadable }
        while let b = out.copyNextSampleBuffer() {
            try Task.checkCancellation()
            let n = CMSampleBufferGetNumSamples(b)
            guard n > 0, let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)) else { continue }
            pcm.frameLength = AVAudioFrameCount(n)
            guard CMSampleBufferCopyPCMDataIntoAudioBufferList(b, at: 0, frameCount: Int32(n), into: pcm.mutableAudioBufferList) == noErr else { throw RewarpError.unreadable }
            try file.write(from: pcm)
            progress(min(0.99, CMSampleBufferGetPresentationTimeStamp(b).seconds / seconds))
        }
        guard reader.status == .completed else { throw RewarpError.unreadable }
    }

    private static func gif(_ asset: AVAsset, _ seconds: Double, lines: Int?, _ output: URL, _ progress: Progress) async throws {
        // Longer clips would make a GIF bigger than the video and nobody could send it.
        guard seconds <= 60 else { throw RewarpError.modifierNotPossible }
        let step = 1.0 / 12.5
        let count = max(1, Int(seconds / step))
        let g = AVAssetImageGenerator(asset: asset)
        g.appliesPreferredTrackTransform = true
        g.requestedTimeToleranceBefore = .zero
        g.requestedTimeToleranceAfter = CMTime(seconds: step / 2, preferredTimescale: 600)
        let side = lines.map { Double($0) * 2 } ?? 640
        g.maximumSize = CGSize(width: side, height: side)
        guard let dst = CGImageDestinationCreateWithURL(output as CFURL, "com.compuserve.gif" as CFString, count, nil) else { throw RewarpError.failed("encode") }
        CGImageDestinationSetProperties(dst, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for i in 0..<count {
            try Task.checkCancellation()
            let image = try await g.image(at: CMTime(seconds: Double(i) * step, preferredTimescale: 600)).image
            CGImageDestinationAddImage(dst, image, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: step]] as CFDictionary)
            progress(Double(i + 1) / Double(count))
        }
        guard CGImageDestinationFinalize(dst) else { throw RewarpError.failed("encode") }
    }

    static func gifToVideo(_ input: URL, to: Format, output: URL, progress: Progress) throws {
        guard let type = fileType(to), let src = CGImageSourceCreateWithURL(input as CFURL, nil), let first = CGImageSourceCreateImageAtIndex(src, 0, nil) else { throw RewarpError.unreadable }
        let count = CGImageSourceGetCount(src)
        let w = (first.width + 1) / 2 * 2, h = (first.height + 1) / 2 * 2
        let writer = try AVAssetWriter(outputURL: output, fileType: type)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
        writer.add(input)
        guard writer.startWriting() else { throw RewarpError.failed("write") }
        writer.startSession(atSourceTime: .zero)
        var at = 0.0
        for i in 0..<count {
            guard let image = CGImageSourceCreateImageAtIndex(src, i, nil) else { throw RewarpError.unreadable }
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { throw space(writer.error) }
                usleep(2_000)
            }
            var buffer: CVPixelBuffer?
            guard let pool = adaptor.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else { throw RewarpError.failed("write") }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let c = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                 space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue) {
                let r = CGRect(x: 0, y: 0, width: w, height: h)
                c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); c.fill(r); c.draw(image, in: r)
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(seconds: at, preferredTimescale: 600))
            let g = (CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any])?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let delay = g?[kCGImagePropertyGIFUnclampedDelayTime] as? Double ?? g?[kCGImagePropertyGIFDelayTime] as? Double ?? 0.1
            at += delay < 0.011 ? 0.1 : delay
            progress(Double(i + 1) / Double(count))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(seconds: at, preferredTimescale: 600))
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        guard writer.status == .completed else { throw space(writer.error) }
    }
}

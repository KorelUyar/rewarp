import AVFoundation
import Foundation
import Speech

/// Speech in a recording, written down on this Mac: `talk.m4a` → `talk.txt`, `lecture.mp4` → `lecture.srt`.
/// Nothing leaves the Mac; macOS loads the language model once, the first time a language is needed.
enum Transcript {
    struct Word: Equatable { var text: String; var start: Double; var end: Double }

    static func write(_ input: URL, from: Format, to: Format, mods: Modifiers, output: URL, progress: @escaping Progress) async throws {
        guard NewMac.hasTranslation, #available(macOS 26, *) else { throw RewarpError.needsNewerMac(.transcript) }
        let scratch = output.deletingLastPathComponent()
        let sound = try await audioFile(input, from: from, scratch: scratch, progress: progress)
        defer { if sound != input { try? FileManager.default.removeItem(at: sound) } }
        let words = try await Speaker.words(in: sound, language: mods.language, progress: { progress(0.1 + 0.9 * $0) })
        guard !words.isEmpty else { throw RewarpError.noSpeech }
        var text: String
        if let language = mods.translate {
            // Translated after the words are written down: whole cues, so a sentence is not cut in the middle.
            var cs = cues(words)
            if to == .txt { text = try await Translate.lines(plain(words), to: language) { _ in } }
            else {
                let done = try await Translate.strings(cs.map { $0.lines.joined(separator: " ") }, to: language) { _ in }
                for i in cs.indices { cs[i].lines = wrap(done[i].split(separator: " ").map(String.init)) }
                text = to == .srt ? srt(cs) : vtt(cs)
            }
        } else {
            switch to {
            case .srt: text = srt(cues(words))
            case .vtt: text = vtt(cues(words))
            default: text = plain(words)
            }
        }
        try text.write(to: output, atomically: false, encoding: .utf8)
        progress(1)
    }

    /// A file AVAudioFile reads. Video and the odd containers are first copied out as plain sound.
    private static func audioFile(_ input: URL, from: Format, scratch: URL, progress: @escaping Progress) async throws -> URL {
        if from.kind == .audio, (try? AVAudioFile(forReading: input)) != nil { return input }
        let step = scratch.appendingPathComponent("speech.m4a")
        _ = try await MediaConverter.convert(input, from: from, to: .m4a, mods: Modifiers(), output: step, progress: { progress(0.1 * $0) })
        return step
    }

    // MARK: Writing it out

    /// Running text: one paragraph per pause of more than 1.5 s.
    static func plain(_ words: [Word]) -> String {
        var out = "", last: Double?
        for w in words {
            let t = w.text.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty else { continue }
            if let l = last { out += w.start - l > 1.5 && out.last.map { ".!?".contains($0) } == true ? "\n\n" : " " }
            out += t
            last = w.end
        }
        return out + "\n"
    }

    struct Cue: Equatable { var start: Double; var end: Double; var lines: [String] }

    /// Subtitles people can read: at most two lines of 42 characters, at most 6 s, split at sentence ends and pauses.
    static func cues(_ words: [Word]) -> [Cue] {
        var out: [Cue] = [], cur: [Word] = []
        func flush() {
            guard let a = cur.first, let b = cur.last else { return }
            out.append(Cue(start: a.start, end: max(b.end, a.start + 0.7), lines: wrap(cur.map { $0.text.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })))
            cur = []
        }
        for w in words {
            if let a = cur.first, let b = cur.last {
                let length = cur.map(\.text.count).reduce(0, +) + w.text.count
                let ended = b.text.last.map { ".!?".contains($0) } ?? false
                if w.end - a.start > 6 || length > 80 || w.start - b.end > 1.0 || ended && b.end - a.start > 1.2 { flush() }
            }
            cur.append(w)
        }
        flush()
        for i in out.indices.dropLast() where out[i].end > out[i + 1].start { out[i].end = out[i + 1].start }
        return out
    }

    /// Two lines as even as the words allow.
    static func wrap(_ words: [String]) -> [String] {
        let all = words.joined(separator: " ")
        guard all.count > 42, words.count > 1 else { return [all] }
        var best = (score: Int.max, at: 1)
        for i in 1..<words.count {
            let a = words[..<i].joined(separator: " ").count, b = words[i...].joined(separator: " ").count
            let score = abs(a - b) + (max(a, b) > 42 ? 1000 : 0)
            if score < best.score { best = (score, i) }
        }
        return [words[..<best.at].joined(separator: " "), words[best.at...].joined(separator: " ")]
    }

    static func stamp(_ s: Double, _ comma: Bool) -> String {
        let ms = Int((max(0, s) * 1000).rounded())
        return String(format: "%02d:%02d:%02d%@%03d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, comma ? "," : ".", ms % 1000)
    }

    static func srt(_ cues: [Cue]) -> String {
        cues.enumerated().map { i, c in "\(i + 1)\n\(stamp(c.start, true)) --> \(stamp(c.end, true))\n\(c.lines.joined(separator: "\n"))\n" }.joined(separator: "\n")
    }

    static func vtt(_ cues: [Cue]) -> String {
        "WEBVTT\n\n" + cues.map { c in "\(stamp(c.start, false)) --> \(stamp(c.end, false))\n\(c.lines.joined(separator: "\n"))\n" }.joined(separator: "\n")
    }
}

@available(macOS 26, *)
public enum Speaker {
    nonisolated(unsafe) private static var yes: Set<String> = []
    private static let lock = NSLock()
    private static func allowed(_ l: Locale) -> Bool { lock.withLock { yes.contains(l.identifier) } }

    /// The person said yes: load Apple's speech model for this language now.
    public static func install(_ identifier: String) async throws {
        lock.withLock { _ = yes.insert(identifier) }
        let module = SpeechTranscriber(locale: Locale(identifier: identifier), preset: .transcription)
        if let r = try await AssetInventory.assetInstallationRequest(supporting: [module]) { try await r.downloadAndInstall() }
    }

    /// Every word with its time. The language: the one in the name (`talk+de.srt`), else the one of the user's languages
    /// the first half minute sounds most sure in.
    static func words(in url: URL, language: String?, progress: @escaping Progress) async throws -> [Transcript.Word] {
        let file = try open(url)
        let seconds = Double(file.length) / file.processingFormat.sampleRate
        guard seconds > 0 else { throw RewarpError.noSpeech }
        var candidates: [Locale] = []
        for id in (language.map { [$0] } ?? Locale.preferredLanguages + [Locale.current.identifier]) {
            guard let l = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: id)),
                  !candidates.contains(where: { $0.language.languageCode == l.language.languageCode }) else { continue }
            candidates.append(l)
        }
        guard !candidates.isEmpty else { throw RewarpError.noLanguage }
        var locale = candidates[0]
        if candidates.count > 1 {
            let sample = url.deletingLastPathComponent().appendingPathComponent("sample.caf")
            defer { try? FileManager.default.removeItem(at: sample) }
            try cut(file, seconds: 30, to: sample)
            var best = -1.0
            for l in candidates.prefix(3) {
                let (_, sure) = try await run(open(sample), l, length: min(30, seconds)) { _ in }
                if sure > best { (best, locale) = (sure, l) }
            }
        }
        progress(0.05)
        return try await run(open(url), locale, length: seconds, progress).words
    }

    private static func open(_ url: URL) throws -> AVAudioFile {
        do { return try AVAudioFile(forReading: url) } catch { throw RewarpError.unreadable }
    }

    private static func cut(_ file: AVAudioFile, seconds: Double, to url: URL) throws {
        let format = file.processingFormat
        let frames = AVAudioFrameCount(min(Double(file.length), seconds * format.sampleRate))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { throw RewarpError.unreadable }
        file.framePosition = 0
        try file.read(into: buffer, frameCount: frames)
        let out = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: format.commonFormat, interleaved: format.isInterleaved)
        try out.write(from: buffer)
    }

    private static func run(_ file: AVAudioFile, _ locale: Locale, length: Double, _ progress: @escaping Progress) async throws -> (words: [Transcript.Word], sure: Double) {
        let module = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange, .transcriptionConfidence])
        // Apple's model for the language comes from Apple, once, and only after the person said yes.
        if let install = try? await AssetInventory.assetInstallationRequest(supporting: [module]) {
            guard allowed(locale) else { throw RewarpError.needsSpeech(locale.identifier) }
            do { try await install.downloadAndInstall() } catch { throw RewarpError.noLanguage }
        }
        let collect = Task {
            var words: [Transcript.Word] = [], sure = 0.0, n = 0.0
            for try await r in module.results {
                for run in r.text.runs {
                    let s = String(r.text[run.range].characters)
                    if let c = run.transcriptionConfidence { sure += c; n += 1 }
                    if let t = run.audioTimeRange { words.append(.init(text: s, start: t.start.seconds, end: t.end.seconds)) }
                    else if !words.isEmpty { words[words.count - 1].text += s }      // punctuation without a time of its own
                }
                progress(min(1, r.range.end.seconds / max(length, 0.1)))
            }
            return (words, n > 0 ? sure / n : 0)
        }
        let analyzer = SpeechAnalyzer(modules: [module])
        do {
            if let last = try await analyzer.analyzeSequence(from: file) { try await analyzer.finalizeAndFinish(through: last) }
            else { await analyzer.cancelAndFinishNow() }
        } catch {
            collect.cancel()
            throw error is CancellationError ? error : RewarpError.unreadable
        }
        return try await collect.value
    }
}

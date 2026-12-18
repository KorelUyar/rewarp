import Foundation

/// Every reason a conversion can stop. The app turns these into words; the engine never shows text.
public enum RewarpError: Error, Equatable, Sendable {
    case unsupported(from: Format?, to: Format)
    case modifierNotPossible          // e.g. +nobg on a song
    case unreadable                   // damaged, empty or not what it claims
    case unknownCodec                 // whole, but made with something macOS can't open (Xvid, some cameras' raw)
    case protected                    // DRM or a password
    case noAudio
    case noText                       // a picture without any writing in it
    case sameLanguage                 // brief.de.docx of a text that is German already
    case needsLanguage(from: String, to: String)   // macOS can translate it once the languages are loaded
    case emptyFolder                  // Scans.pdf from a folder without pictures or PDFs
    case tooBig
    case protectedPart(String)
    case unreadablePart(String)
    case needsSpeech(String)          // Apple's speech model for this language is not on the Mac yet
    case noSpeech                     // a transcript of a recording nobody speaks in
    case noLanguage                   // the language can't be written down on this Mac
    case cantTranslate                // macOS has no translation between these two languages
    case needsNewerMac(Feature)       // the feature is there from macOS 26 on
    case noSubject                    // +nobg found nothing in front
    case tooSmallTarget               // the size limit cannot be reached
    case noSmaller                    // +min on a format without loss: nothing to gain
    case changedMeanwhile             // somebody wrote to the file while we worked
    case stillWriting                 // never became quiet
    case notDownloaded                // iCloud placeholder
    case noSpace
    case noPermission
    case originalGone                 // undo: the backup is not there any more
    case failed(String)

    /// What a newer macOS brings: each has its own sentence, never another feature's.
    public enum Feature: Sendable, Equatable { case translation, transcript }
}

/// The macOS 26 features, and a switch for the tests to play a Mac on macOS 14 or 15.
public enum NewMac {
    nonisolated(unsafe) public static var pretendOld = false
    public static var hasTranslation: Bool { if pretendOld { return false }; if #available(macOS 26, *) { return true }; return false }
}

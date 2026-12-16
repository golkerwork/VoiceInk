import AppKit
import Foundation

/// Public links for My Whisper. GPL-3 requires offering the source to everyone who gets the app.
enum MyWhisperLinks {
    /// "owner/name" of the public repository, for the gh CLI.
    static let repositorySlug = "golkerwork/VoiceInk"
    static let repository = URL(string: "https://github.com/golkerwork/VoiceInk")!
    static let sourceCode = URL(string: "https://github.com/golkerwork/VoiceInk/tree/my-whisper")!
    static let reportProblem = URL(string: "https://github.com/golkerwork/VoiceInk/issues/new")!
    #if LOCAL_BUILD
    static let changelog = "https://github.com/golkerwork/VoiceInk/releases"
    #else
    static let changelog = "https://github.com/Beingpax/VoiceInk/releases"
    #endif
    static let latestRelease = URL(string: "https://github.com/golkerwork/VoiceInk/releases/latest")!
    static let license = URL(string: "https://github.com/golkerwork/VoiceInk/blob/my-whisper/LICENSE")!

    /// Copies system info for the report, then opens a new GitHub issue.
    @MainActor
    static func openProblemReport() {
        SystemInfoService.shared.copySystemInfoToClipboard()
        NSWorkspace.shared.open(reportProblem)
    }
}

import AVFoundation
import Foundation
import os

enum MeetingAudioStorageError: LocalizedError {
    case unsupportedFormat
    case emptyAudio

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat:
            return String(localized: "This audio format can't be compressed")
        case .emptyAudio:
            return String(localized: "The audio file is empty")
        }
    }
}

/// Keeps meeting audio small. Raw call tracks take about 1.4 GB per hour; compressed AAC copies are about 5% of that.
/// Raw tracks are only compressed or deleted when the user picks that in Meetings, and only after notes are saved.
enum MeetingAudioStorage {
    enum RawAudioPolicy: String, CaseIterable, Identifiable {
        case keep
        case compress
        case delete

        var id: String { rawValue }

        var title: String {
            switch self {
            case .keep: return String(localized: "Keep original (about 1.4 GB per hour)")
            case .compress: return String(localized: "Compress (about 60 MB per hour)")
            case .delete: return String(localized: "Delete")
            }
        }
    }

    static let rawAudioPolicyKey = "MeetingRawAudioPolicy"
    static let mixedFileName = "meeting.m4a"
    static let legacyMixedFileName = "meeting.wav"
    private static let rawTrackNames = ["system", "microphone"]

    private static let logger = Logger(subsystem: "com.prakashjoshipax.voiceink", category: "MeetingAudioStorage")

    static var rawAudioPolicy: RawAudioPolicy {
        RawAudioPolicy(rawValue: UserDefaults.standard.string(forKey: rawAudioPolicyKey) ?? "") ?? .keep
    }

    static var meetingsDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.prakashjoshipax.VoiceInk")
            .appendingPathComponent("Meetings")
    }

    // MARK: - Writing

    /// Writes mono samples as compressed AAC. Throws if the encoder fails, so callers can fall back to WAV.
    static func writeCompressed(samples: [Float], sampleRate: Double, to url: URL) throws {
        guard !samples.isEmpty else { throw MeetingAudioStorageError.emptyAudio }
        guard
            let format = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: sampleRate,
                channels: 1,
                interleaved: false
            )
        else {
            throw MeetingAudioStorageError.unsupportedFormat
        }

        try? FileManager.default.removeItem(at: url)
        let file = try AVAudioFile(
            forWriting: url,
            settings: aacSettings(sampleRate: sampleRate, channels: 1),
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )

        let framesPerWrite = Int(sampleRate) * 30
        var start = 0
        while start < samples.count {
            let count = min(framesPerWrite, samples.count - start)
            guard
                let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
                let channel = buffer.floatChannelData?[0]
            else {
                throw MeetingAudioStorageError.unsupportedFormat
            }
            samples.withUnsafeBufferPointer { source in
                if let base = source.baseAddress {
                    channel.update(from: base + start, count: count)
                }
            }
            buffer.frameLength = AVAudioFrameCount(count)
            try file.write(from: buffer)
            start += count
        }
    }

    /// Re-encodes an audio file as AAC next to it (same name, .m4a). The original is removed only after
    /// the compressed copy is complete, so a failure never loses audio.
    @discardableResult
    static func compressFile(at source: URL) throws -> URL {
        let directory = source.deletingLastPathComponent()
        let name = source.deletingPathExtension().lastPathComponent
        let destination = directory.appendingPathComponent(name).appendingPathExtension("m4a")
        let partial = directory.appendingPathComponent("\(name)-partial").appendingPathExtension("m4a")

        try? FileManager.default.removeItem(at: partial)
        do {
            try encode(source, to: partial)
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.moveItem(at: partial, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: partial)
            throw error
        }
        try FileManager.default.removeItem(at: source)
        return destination
    }

    /// Kept in its own function so both files are closed (and the AAC file finalized) when it returns.
    private static func encode(_ source: URL, to destination: URL) throws {
        let input = try AVAudioFile(forReading: source)
        guard input.length > 0 else { throw MeetingAudioStorageError.emptyAudio }
        let format = input.processingFormat

        let output = try AVAudioFile(
            forWriting: destination,
            settings: aacSettings(sampleRate: format.sampleRate, channels: Int(format.channelCount)),
            commonFormat: format.commonFormat,
            interleaved: format.isInterleaved
        )
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 65_536) else {
            throw MeetingAudioStorageError.unsupportedFormat
        }

        while input.framePosition < input.length {
            try input.read(into: buffer)
            if buffer.frameLength == 0 { break }
            try output.write(from: buffer)
        }
    }

    private static func aacSettings(sampleRate: Double, channels: Int) -> [String: Any] {
        [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue,
        ]
    }

    // MARK: - Raw tracks

    /// The two raw call tracks (you and the others) in a meeting folder, original or compressed.
    static func rawTrackURLs(in directory: URL) -> [URL] {
        rawTrackNames
            .flatMap { name in
                ["caf", "m4a"].map { directory.appendingPathComponent(name).appendingPathExtension($0) }
            }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Applies the user's choice to the raw tracks of one meeting. Never deletes unless the user chose Delete.
    static func applyRawAudioPolicy(_ policy: RawAudioPolicy, in directory: URL) {
        guard policy != .keep else { return }
        for url in rawTrackURLs(in: directory) {
            do {
                switch policy {
                case .keep:
                    return
                case .compress:
                    if url.pathExtension == "caf" {
                        try compressFile(at: url)
                    }
                case .delete:
                    try FileManager.default.removeItem(at: url)
                }
            } catch {
                logger.error(
                    "Could not \(policy.rawValue, privacy: .public) \(url.lastPathComponent, privacy: .public): \(error, privacy: .public)"
                )
            }
        }
    }

    // MARK: - Deleting

    /// Deletes a History recording. For a meeting, the whole meeting folder goes, so raw tracks don't stay behind.
    static func removeAudio(at url: URL) throws {
        let folder = url.deletingLastPathComponent()
        if isMeetingFolder(folder) {
            try FileManager.default.removeItem(at: folder)
        } else {
            try FileManager.default.removeItem(at: url)
        }
    }

    static func isMeetingFolder(_ folder: URL) -> Bool {
        folder.deletingLastPathComponent().standardizedFileURL.path == meetingsDirectory.standardizedFileURL.path
    }

    // MARK: - Size

    static func meetingFolders() -> [URL] {
        let contents =
            (try? FileManager.default.contentsOfDirectory(
                at: meetingsDirectory,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )) ?? []
        return contents.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
    }

    static func size(of url: URL) -> Int64 {
        guard
            let enumerator = FileManager.default.enumerator(
                at: url,
                includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            )
        else { return 0 }

        var total: Int64 = 0
        for case let file as URL in enumerator {
            let values = try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
            total += Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
        }
        return total
    }
}

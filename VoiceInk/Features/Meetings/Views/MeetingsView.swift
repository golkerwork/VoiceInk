import AppKit
import SwiftData
import SwiftUI

struct MeetingsView: View {
    @EnvironmentObject private var aiService: AIService
    @ObservedObject private var meetingNotes = MeetingNotesCoordinator.shared
    @Query(
        filter: #Predicate<Transcription> { $0.modeEmoji == "🗓️" },
        sort: \Transcription.timestamp,
        order: .reverse
    )
    private var meetings: [Transcription]
    @State private var expandedMeetingID: UUID?
    @Environment(\.modelContext) private var modelContext
    @AppStorage(MeetingAudioStorage.rawAudioPolicyKey)
    private var rawAudioPolicy: MeetingAudioStorage.RawAudioPolicy = .keep
    @State private var storageBytes: Int64?
    @State private var isTidying = false
    @State private var showsTidyConfirmation = false
    @State private var tidyResult: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                CompactHeroSection(
                    icon: "person.2.wave.2.fill",
                    title: "Meetings",
                    description:
                        "Records your calls without a bot joining, then writes a transcript and notes with decisions and action items.",
                    maxDescriptionWidth: 480
                )

                controlCard
                storageCard
                meetingsList
            }
            .padding(24)
        }
    }

    // MARK: - Controls

    private var controlCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                statusView
                Spacer()
                actionButton
            }

            Divider()

            Toggle("Offer to take notes when a call starts", isOn: $meetingNotes.isDetectionEnabled)
                .toggleStyle(.switch)

            notesModelStatus
        }
        .padding(16)
        .background(AppCardBackground())
    }

    // MARK: - Storage

    private var storageCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Meeting audio")
                    .font(.system(size: 13.5, weight: .semibold))
                Spacer()
                if let storageBytes {
                    Text(
                        String(
                            format: String(localized: "%@ on this Mac"),
                            ByteCountFormatter.string(fromByteCount: storageBytes, countStyle: .file)
                        )
                    )
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                }
            }

            Picker("Raw call audio after notes are written", selection: $rawAudioPolicy) {
                ForEach(MeetingAudioStorage.RawAudioPolicy.allCases) { policy in
                    Text(policy.title).tag(policy)
                }
            }

            Text("Transcripts, notes and a small playable copy of every meeting are always kept.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                Button("Apply to Past Meetings…") {
                    showsTidyConfirmation = true
                }
                .disabled(rawAudioPolicy == .keep || isTidying || meetingNotes.state != .idle)

                Button("Show in Finder") {
                    try? FileManager.default.createDirectory(
                        at: MeetingAudioStorage.meetingsDirectory,
                        withIntermediateDirectories: true
                    )
                    NSWorkspace.shared.open(MeetingAudioStorage.meetingsDirectory)
                }

                if isTidying {
                    ProgressView()
                        .controlSize(.small)
                }
                if let tidyResult {
                    Text(tidyResult)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
        .background(AppCardBackground())
        .task {
            await refreshStorageSize()
        }
        .confirmationDialog(
            rawAudioPolicy == .delete
                ? "Delete the raw call audio of past meetings?"
                : "Compress the raw call audio of past meetings?",
            isPresented: $showsTidyConfirmation
        ) {
            Button(
                rawAudioPolicy == .delete ? "Delete Raw Audio" : "Compress",
                role: rawAudioPolicy == .delete ? .destructive : nil
            ) {
                applyToPastMeetings()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                rawAudioPolicy == .delete
                    ? "This can't be undone. Transcripts, notes and a small playable copy stay. Recordings that never got notes are compressed, not deleted."
                    : "Transcripts, notes and playback stay. Recordings that never got notes are compressed too, never deleted."
            )
        }
    }

    private func refreshStorageSize() async {
        storageBytes = await Task.detached(priority: .utility) {
            MeetingAudioStorage.size(of: MeetingAudioStorage.meetingsDirectory)
        }.value
    }

    /// Applies the chosen setting to meetings recorded before it was set.
    private func applyToPastMeetings() {
        let policy = rawAudioPolicy
        var linked: [String: Transcription] = [:]
        for meeting in meetings {
            guard let audioFileURL = meeting.audioFileURL, let url = URL(string: audioFileURL) else { continue }
            linked[url.deletingLastPathComponent().standardizedFileURL.path] = meeting
        }
        let meetingsWithNotes = linked
        let linkedPaths = Set(linked.keys)
        let sizeBefore = storageBytes

        isTidying = true
        tidyResult = nil

        Task {
            let converted = await Task.detached(priority: .utility) { () -> [String: URL] in
                var converted: [String: URL] = [:]
                for folder in MeetingAudioStorage.meetingFolders() {
                    let path = folder.standardizedFileURL.path
                    let hasNotes = linkedPaths.contains(path)
                    // A recording without notes may be the only copy of that call: compress it, never delete it.
                    MeetingAudioStorage.applyRawAudioPolicy(hasNotes ? policy : .compress, in: folder)

                    let wavURL = folder.appendingPathComponent(MeetingAudioStorage.legacyMixedFileName)
                    if hasNotes, FileManager.default.fileExists(atPath: wavURL.path),
                        let compressedURL = try? MeetingAudioStorage.compressFile(at: wavURL)
                    {
                        converted[path] = compressedURL
                    }
                }
                return converted
            }.value

            for (path, url) in converted {
                if let meeting = meetingsWithNotes[path] {
                    meeting.audioFileURL = url.absoluteString
                }
            }
            try? modelContext.save()

            await refreshStorageSize()
            isTidying = false
            if let sizeBefore, let storageBytes, sizeBefore > storageBytes {
                tidyResult = String(
                    format: String(localized: "Freed %@"),
                    ByteCountFormatter.string(fromByteCount: sizeBefore - storageBytes, countStyle: .file)
                )
            } else {
                tidyResult = String(localized: "Done")
            }
        }
    }

    @ViewBuilder
    private var statusView: some View {
        switch meetingNotes.state {
        case .idle:
            Label("Not recording", systemImage: "circle")
                .foregroundStyle(.secondary)
        case .starting:
            Label("Starting…", systemImage: "hourglass")
        case .recording(let since, let appName):
            TimelineView(.periodic(from: since, by: 1)) { context in
                Label(
                    recordingLabel(elapsed: context.date.timeIntervalSince(since), appName: appName),
                    systemImage: "record.circle.fill"
                )
                .foregroundStyle(AppTheme.Status.error)
            }
        case .processing(let phase):
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(phase)
            }
        }
    }

    @ViewBuilder
    private var actionButton: some View {
        switch meetingNotes.state {
        case .idle:
            Button("Start Meeting Notes") {
                meetingNotes.startRecording()
            }
            .buttonStyle(.borderedProminent)
        case .recording:
            Button("Stop and Write Notes") {
                meetingNotes.stopRecording()
            }
            .buttonStyle(.borderedProminent)
            .tint(AppTheme.Status.error)
        case .starting, .processing:
            EmptyView()
        }
    }

    @ViewBuilder
    private var notesModelStatus: some View {
        if let notesModel = MeetingNotesProcessor.notesModel(for: aiService) {
            Text(
                String(
                    format: String(localized: "Notes are written by %@ (%@)."),
                    notesModel.provider.rawValue,
                    notesModel.model
                )
            )
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
        } else {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(AppTheme.Status.warningStrong)
                Text("Choose an AI model to get meeting notes. Without one you only get the transcript.")
                    .font(.system(size: 12))
                Spacer()
                Button("AI Models") {
                    MainWindowNavigation.shared.navigate(to: .models)
                }
            }
        }
    }

    private func recordingLabel(elapsed: TimeInterval, appName: String?) -> String {
        let minutes = Int(elapsed) / 60
        let seconds = Int(elapsed) % 60
        let time = String(format: "%d:%02d", minutes, seconds)
        if let appName {
            return String(format: String(localized: "Recording %@ · %@"), appName, time)
        }
        return String(format: String(localized: "Recording · %@"), time)
    }

    // MARK: - List

    @ViewBuilder
    private var meetingsList: some View {
        if meetings.isEmpty {
            Text("Your meetings will show up here.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("Past meetings")
                    .font(.system(size: 15, weight: .semibold))

                ForEach(meetings) { meeting in
                    MeetingRow(
                        meeting: meeting,
                        isExpanded: expandedMeetingID == meeting.id,
                        onToggle: {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                expandedMeetingID = expandedMeetingID == meeting.id ? nil : meeting.id
                            }
                        }
                    )
                }
            }
        }
    }
}

private struct MeetingRow: View {
    let meeting: Transcription
    let isExpanded: Bool
    let onToggle: () -> Void

    @State private var showsTranscript = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(action: onToggle) {
                HStack(spacing: 10) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 12)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(meeting.modeName ?? String(localized: "Meeting"))
                            .font(.system(size: 13.5, weight: .semibold))
                        Text(subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }

                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                expandedContent
            }
        }
        .padding(14)
        .background(AppCardBackground(isSelected: isExpanded))
    }

    @ViewBuilder
    private var expandedContent: some View {
        if let notes = meeting.enhancedText, !notes.isEmpty {
            HStack {
                Text("Notes")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                CopyIconButton(textToCopy: notes)
            }
            MarkdownContentView(notes, fontSize: 13, foregroundColor: .primary)
        }

        HStack {
            Button(showsTranscript ? "Hide Transcript" : "Show Transcript") {
                showsTranscript.toggle()
            }
            .buttonStyle(.link)
            Spacer()
            CopyIconButton(textToCopy: meeting.text)
        }

        if showsTranscript {
            Text(meeting.text)
                .font(.system(size: 12.5))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var subtitle: String {
        let date = meeting.timestamp.formatted(date: .abbreviated, time: .shortened)
        let minutes = max(1, Int((meeting.duration / 60).rounded()))
        return String(format: String(localized: "%@ · %lld min"), date, Int64(minutes))
    }
}

import SwiftUI

/// Dashboard card that walks someone who downloaded My Whisper through turning on local AI:
/// get Ollama, start it, and download the cleanup model, with progress. Hidden once everything works.
struct LocalAISetupCard: View {
    @ObservedObject private var setup = LocalAISetupModel.shared
    @EnvironmentObject private var aiService: AIService
    @EnvironmentObject private var enhancementService: AIEnhancementService

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(AppTheme.Accent.gradient)
                Image(systemName: iconName)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 34, height: 34)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))

                Text(message)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if setup.stage == .downloading {
                    downloadProgress
                        .padding(.top, 4)
                }

                actions
                    .padding(.top, 6)
            }

            Spacer(minLength: 0)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppCardBackground())
        .animation(.easeOut(duration: 0.2), value: setup.stage)
    }

    // MARK: - Content

    private var iconName: String {
        switch setup.stage {
        case .failed:
            return "exclamationmark.triangle.fill"
        case .downloading:
            return "arrow.down"
        default:
            return "sparkles"
        }
    }

    private var title: String {
        switch setup.stage {
        case .ollamaNotRunning:
            return String(localized: "Start Ollama to turn on AI cleanup")
        case .modelMissing:
            return String(localized: "Download the AI model")
        case .downloading:
            return String(localized: "Downloading the AI model")
        case .failed:
            return String(localized: "AI setup didn't finish")
        default:
            return String(localized: "Turn on AI cleanup and meeting notes")
        }
    }

    private var message: String {
        switch setup.stage {
        case .ollamaNotRunning:
            return String(
                localized:
                    "Ollama is installed but not running. My Whisper needs it to clean up your dictation and write meeting notes."
            )
        case .modelMissing:
            return String(
                localized:
                    "One-time download of \(setup.recommendedModel), about \(setup.recommendedDownloadSize). After that, cleanup and meeting notes work offline."
            )
        case .downloading:
            return setup.statusText
        case .failed(let reason):
            return reason
        default:
            return String(
                localized:
                    "My Whisper uses Ollama, a free app that runs AI on this Mac. Nothing you say leaves your computer. Install it, then come back here."
            )
        }
    }

    private var downloadProgress: some View {
        VStack(alignment: .leading, spacing: 4) {
            ProgressView(value: setup.progress)
                .progressViewStyle(.linear)
                .tint(AppTheme.Palette.accent)
                .frame(maxWidth: 360)

            if setup.totalBytes > 0 {
                Text(
                    verbatim:
                        "\(Self.bytes(setup.downloadedBytes)) / \(Self.bytes(setup.totalBytes))"
                )
                .font(.system(size: 11.5).monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var actions: some View {
        HStack(spacing: 8) {
            switch setup.stage {
            case .ollamaMissing:
                AppActionButton("Get Ollama", kind: .primary) {
                    setup.openDownloadPage()
                }
                AppActionButton("Check Again") {
                    Task { await setup.check(aiService: aiService, enhancementService: enhancementService) }
                }
                .disabled(setup.isChecking)
                notNowButton
            case .ollamaNotRunning:
                AppActionButton("Open Ollama", kind: .primary) {
                    setup.openOllama(aiService: aiService, enhancementService: enhancementService)
                }
                .disabled(setup.isChecking)
                notNowButton
            case .modelMissing:
                AppActionButton("Download", kind: .primary) {
                    setup.downloadModel(aiService: aiService, enhancementService: enhancementService)
                }
                notNowButton
            case .downloading:
                AppActionButton("Cancel") {
                    setup.cancelDownload()
                }
            case .failed:
                AppActionButton("Try Again", kind: .primary) {
                    Task { await setup.check(aiService: aiService, enhancementService: enhancementService) }
                }
                .disabled(setup.isChecking)
                notNowButton
            case .unknown, .ready:
                EmptyView()
            }

            if setup.isChecking {
                ProgressView()
                    .controlSize(.small)
                    .padding(.leading, 4)
            }
        }
    }

    private var notNowButton: some View {
        Button("Not Now") {
            setup.isDismissedForSession = true
        }
        .buttonStyle(.link)
        .padding(.leading, 4)
        .help("Dictation still works without AI. Your words are pasted as they were heard.")
    }

    private static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }
}

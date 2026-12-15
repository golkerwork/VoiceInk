import SwiftUI

struct AppSidebar: View {
    @Binding var selectedView: ViewType

    var body: some View {
        ZStack(alignment: .trailing) {
            sidebarBackground
            sidebarDivider
            sidebarContent
        }
        .frame(width: 220)
        .frame(maxHeight: .infinity)
        .onAppear {
            ViewType.assertSidebarItemsCoverAllCases()
        }
    }

    private var sidebarContent: some View {
        VStack(spacing: 0) {
            sidebarHeader
                .padding(.top, 12)
                .padding(.bottom, 10)

            sidebarSection(ViewType.primaryItems)

            Spacer(minLength: 16)

            sidebarSection(ViewType.secondaryItems)
                .padding(.bottom, 10)

            #if LOCAL_BUILD
                localOnlyBadge
                    .padding(.horizontal, 10)
                    .padding(.bottom, 14)
            #endif
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var sidebarHeader: some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(AppTheme.Palette.accent)
                Image(systemName: "waveform")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 28, height: 28)

            Text(verbatim: "My Whisper")
                .font(.system(size: 14.5, weight: .semibold))
                .lineLimit(1)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .accessibilityElement(children: .combine)
    }

    #if LOCAL_BUILD
        /// The local build never sends audio or text to a cloud AI, so say it where people look every day.
        private var localOnlyBadge: some View {
            HStack(spacing: 7) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(AppTheme.Status.positive)
                Text(verbatim: "100% on this Mac")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(AppTheme.Palette.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(AppTheme.Palette.surfaceRaised)
            )
            .help("Transcription, cleanup and meeting notes all run on this Mac.")
        }
    #endif

    private var sidebarBackground: some View {
        AppTheme.Palette.sidebar
            .ignoresSafeArea(.container, edges: .top)
    }

    private var sidebarDivider: some View {
        Rectangle()
            .fill(AppTheme.Palette.border)
            .frame(width: 1)
            .ignoresSafeArea(.container, edges: .top)
    }

    private func sidebarSection(_ items: [ViewType]) -> some View {
        VStack(spacing: 3) {
            ForEach(items) { viewType in
                SidebarItemButton(
                    viewType: viewType,
                    isSelected: selectedView == viewType
                ) {
                    selectedView = viewType
                }
            }
        }
        .padding(.horizontal, 10)
    }
}

private extension ViewType {
    var title: LocalizedStringKey {
        switch self {
        case .transcribeAudio:
            return "Transcribe"
        default:
            return LocalizedStringKey(rawValue)
        }
    }

    static let primaryItems: [ViewType] = [
        .dashboard,
        .meetings,
        .modes,
        .transcribeAudio,
        .history,
        .dictionary,
        .models,
        .audio,
    ]

    // Local builds are already unlocked, so the license page would only be an upsell.
    #if LOCAL_BUILD
        static let secondaryItems: [ViewType] = [.settings]
        private static let hiddenItems: Set<ViewType> = [.license]
    #else
        static let secondaryItems: [ViewType] = [
            .settings,
            .license,
        ]
        private static let hiddenItems: Set<ViewType> = []
    #endif

    static func assertSidebarItemsCoverAllCases() {
        #if DEBUG
            let sidebarItems = primaryItems + secondaryItems
            assert(
                Set(sidebarItems).union(hiddenItems) == Set(allCases)
                    && sidebarItems.count + hiddenItems.count == allCases.count
            )
        #endif
    }

    var icon: String {
        switch self {
        case .dashboard: return "gauge.medium"
        case .meetings: return "person.2.wave.2.fill"
        case .transcribeAudio: return "waveform.path"
        case .history: return "doc.text.fill"
        case .models: return "cpu"
        case .modes: return "sparkles.square.fill.on.square"
        case .audio: return "mic.fill"
        case .dictionary: return "text.book.closed.fill"
        case .settings: return "gearshape.fill"
        case .license: return "checkmark.seal.fill"
        }
    }

    private var sidebarColor: Color {
        switch self {
        case .dashboard: return AppTheme.Sidebar.dashboard
        case .meetings: return AppTheme.Sidebar.meetings
        case .modes: return AppTheme.Sidebar.modes
        case .transcribeAudio: return AppTheme.Sidebar.transcribeAudio
        case .history: return AppTheme.Sidebar.fallback
        case .dictionary: return AppTheme.Sidebar.dictionary
        case .models: return AppTheme.Sidebar.models
        case .audio: return AppTheme.Sidebar.audio
        case .settings: return AppTheme.Sidebar.fallback
        case .license: return AppTheme.Sidebar.license
        }
    }

    // Apple Settings style: every page keeps its own colored tile, and the selected row gets a soft violet fill.
    func sidebarIconStyle(isSelected: Bool) -> SidebarIconStyle {
        .init(background: sidebarColor, foreground: .white)
    }
}

private struct SidebarIconStyle {
    let background: Color
    var foreground: Color = .white
}

private struct SidebarItemButton: View {
    let viewType: ViewType
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                SidebarIconTile(
                    systemName: viewType.icon,
                    style: viewType.sidebarIconStyle(isSelected: isSelected)
                )

                Text(viewType.title)
                    .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)

                Spacer(minLength: 0)
            }
            .foregroundStyle(isSelected ? Color.primary : AppTheme.Palette.textSecondary)
            .padding(.leading, 8)
            .padding(.trailing, 10)
            .frame(height: 38)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(rowBackground)
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(viewType.title)
        .accessibilityLabel(viewType.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .animation(.easeInOut(duration: 0.12), value: isSelected)
    }

    private var rowBackground: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(rowBackgroundColor)
    }

    private var rowBackgroundColor: Color {
        isSelected ? AppTheme.Selection.fill : .clear
    }
}

private struct SidebarIconTile: View {
    let systemName: String
    let style: SidebarIconStyle

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(style.background)

            Image(systemName: systemName)
                .font(.system(size: 13, weight: .semibold))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(style.foreground)
        }
        .frame(width: 26, height: 26)
    }
}

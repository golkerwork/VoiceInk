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
            sidebarSection(ViewType.primaryItems)
                .padding(.top, 10)

            Spacer(minLength: 16)

            sidebarSection(ViewType.secondaryItems)
                .padding(.bottom, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // Translucent, like the sidebar in Finder, Mail and System Settings.
    private var sidebarBackground: some View {
        VisualEffectView(material: .sidebar, blendingMode: .behindWindow)
            .ignoresSafeArea(.container, edges: .top)
    }

    private var sidebarDivider: some View {
        Rectangle()
            .fill(AppTheme.Palette.border)
            .frame(width: 0.5)
            .ignoresSafeArea(.container, edges: .top)
    }

    private func sidebarSection(_ items: [ViewType]) -> some View {
        VStack(spacing: 2) {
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

    /// Each page has its own clear color, like the icons in System Settings.
    var tint: Color {
        switch self {
        case .dashboard: return AppTheme.Sidebar.dashboard
        case .meetings: return AppTheme.Sidebar.meetings
        case .modes: return AppTheme.Sidebar.modes
        case .transcribeAudio: return AppTheme.Sidebar.transcribeAudio
        case .history: return AppTheme.Sidebar.history
        case .dictionary: return AppTheme.Sidebar.dictionary
        case .models: return AppTheme.Palette.accent
        case .audio: return AppTheme.Sidebar.audio
        case .settings: return AppTheme.Sidebar.settings
        case .license: return AppTheme.Sidebar.license
        }
    }

    func sidebarIconStyle(isSelected: Bool) -> SidebarIconStyle {
        .init(background: tint, foreground: .white)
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
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .lineLimit(1)

                Spacer(minLength: 0)
            }
            .foregroundStyle(Color.primary.opacity(isSelected ? 1 : 0.85))
            .padding(.leading, 8)
            .padding(.trailing, 10)
            .frame(height: 34)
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
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(rowBorderColor, lineWidth: 1)
            }
    }

    private var rowBackgroundColor: Color {
        isSelected ? AppTheme.Sidebar.selectedRow : .clear
    }

    private var rowBorderColor: Color {
        .clear
    }
}

private struct SidebarIconTile: View {
    let systemName: String
    let style: SidebarIconStyle

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(style.background.gradient)
                .shadow(color: style.background.opacity(0.25), radius: 1.5, y: 0.5)

            Image(systemName: systemName)
                .font(.system(size: 12, weight: .semibold))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(style.foreground)
        }
        .frame(width: 22, height: 22)
    }
}

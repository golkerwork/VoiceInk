import SwiftUI

enum AppTheme {
    /// Apple-like, minimal palette: soft layered surfaces, hairline borders, and one violet accent.
    enum Palette {
        static let background = dynamic(light: 0xF5F5F7, dark: 0x0E0E11)
        static let sidebar = dynamic(light: 0xECECF0, dark: 0x16161B)
        static let surface = dynamic(light: 0xFFFFFF, dark: 0x1C1C22)
        static let surfaceRaised = dynamic(light: 0xF0F0F4, dark: 0x26262E)
        static let surfaceHigh = dynamic(light: 0xE6E6EC, dark: 0x30303A)
        static let border = dynamic(light: 0xE3E3E8, dark: 0x2C2C35)
        static let textSecondary = dynamic(light: 0x62626B, dark: 0xA6A6B0)
        static let accent = dynamic(light: 0x6C5CE7, dark: 0x8577F2)
        /// Accent for text, icons and thin strokes, which need more contrast than fills.
        static let accentText = dynamic(light: 0x5546D6, dark: 0xB3ABFF)
        static let recorder = Color(nsColor: NSColor(srgbHex: 0x101015))
        static let teal = dynamic(light: 0x00A8A3, dark: 0x00CEC9)
        static let amber = dynamic(light: 0xC9901E, dark: 0xFDCB6E)
        static let coral = dynamic(light: 0xE5484D, dark: 0xFF6B6B)

        static func dynamic(light: Int, dark: Int) -> Color {
            Color(nsColor: NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                return NSColor(srgbHex: isDark ? dark : light)
            })
        }
    }

    enum Accent {
        static let primary = Palette.accent
        static let fillSubtle = primary.opacity(0.10)
        static let fill = primary.opacity(0.14)
        static let fillStrong = primary.opacity(0.28)
        static let border = primary.opacity(0.40)
        static let disabled = primary.opacity(0.50)
        static let foreground = primary.opacity(0.65)
        static let strong = primary.opacity(0.80)
        static let shadow = primary.opacity(0.20)
    }

    enum Surface {
        static let card = Palette.surface
        static let materialCard = Palette.surface
        static let subtle = Color.primary.opacity(0.06)
        static let controlActive = Color.secondary.opacity(0.14)
        static let control = Color(nsColor: .controlBackgroundColor)
        static let window = Palette.background
        static let sidePanelOverlay = Palette.background.opacity(0.50)
        static let clear = Color.clear
    }

    enum Border {
        static let subtle = Palette.border
        static let card = Palette.border
        static let control = Color(nsColor: .separatorColor)
        static let tint = Color.primary.opacity(0.12)
        static let sidePanelOuter = Color.white.opacity(0.12)
    }

    enum Selection {
        static let fill = Palette.accent.opacity(0.18)
        static let border = Palette.accent.opacity(0.45)
        static let foreground = Palette.accentText
    }

    enum Status {
        static let success = Color(nsColor: .alternateSelectedControlTextColor).opacity(0.85)
        static let positive = Palette.teal
        static let info = Color(nsColor: .alternateSelectedControlTextColor).opacity(0.75)
        static let infoStrong = Palette.accentText
        static let warning = Color(nsColor: .alternateSelectedControlTextColor).opacity(0.85)
        static let warningStrong = Palette.amber
        static let error = Palette.coral
    }

    enum Data {
        static let transcript = Palette.accent
        static let audio = Palette.teal
        static let enhancement = Palette.accentText
        static let purple = Palette.accentText
        static let yellow = Palette.amber
        static let orange = Color(nsColor: .systemOrange)
    }

    enum Insights {
        static let page = Palette.background
        static let card = Palette.surface
        static let elevated = Palette.surfaceRaised
        static let hover = Color.primary.opacity(0.045)
        static let border = AppTheme.Border.tint
        static let productivity = Palette.accent
        static let activity = Palette.accentText
        static let selection = productivity.opacity(0.12)
        static let selectionText = Palette.accentText
        static let grid = Color.primary.opacity(0.075)
    }

    enum Sidebar {
        // Icon tiles are deep enough for a white glyph to stay readable in both appearances.
        static let dashboard = Color(nsColor: NSColor(srgbHex: 0xD9660B))
        static let meetings = Color(nsColor: NSColor(srgbHex: 0x0E8FA3))
        static let modes = Color(nsColor: NSColor(srgbHex: 0x5E5CE6))
        static let models = Color(nsColor: NSColor(srgbHex: 0x9A6B3F))
        static let audio = Color(nsColor: NSColor(srgbHex: 0xD6336C))
        static let dictionary = Color(nsColor: NSColor(srgbHex: 0x0A72E0))
        static let transcribeAudio = Color(nsColor: NSColor(srgbHex: 0xD94F45))
        static let fallback = Color(nsColor: NSColor(srgbHex: 0x6E6E73))
        static let license = Color(nsColor: NSColor(srgbHex: 0x1F9D55))
        static let tile = Palette.surfaceRaised
        static let tileForeground = Palette.textSecondary
        static let selectedTile = Palette.accent
    }

    enum Shadow {
        /// Soft lift for cards on the light appearance; dark surfaces separate by tone instead.
        static let card = Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return isDark ? .clear : NSColor.black.withAlphaComponent(0.07)
        })
    }

    enum Waveform {
        static let hoverBubble = Color.primary.opacity(0.74)
        static let hoverMarker = Color.primary.opacity(0.68)
        static let playedLower = Color.primary
        static let playedUpper = Color.primary.opacity(0.80)
        static let unplayedLower = Color.primary.opacity(0.30)
        static let unplayedUpper = Color.primary.opacity(0.20)
    }

    enum Text {
        static let primary = Color(nsColor: .labelColor)
        static let secondary = Color(nsColor: .secondaryLabelColor)
        static let muted = secondary.opacity(0.70)
        static let disabled = Color(nsColor: .disabledControlTextColor)
        static let onAccent = Color(nsColor: .alternateSelectedControlTextColor)
    }

    enum NativeText {
        static let primary = NSColor.labelColor
    }

    enum Action {
        static let primaryFill = Accent.primary
        static let primaryForeground = Text.onAccent
        static let destructiveFill = Palette.coral
        static let destructiveForeground = Text.onAccent
        static let secondaryForeground = Text.primary
        static let disabledFill = Surface.controlActive
        static let disabledForeground = Text.disabled
    }

    enum Radius {
        static let control: CGFloat = 14
        static let card: CGFloat = 16
        static let pill: CGFloat = 22
    }
}

extension NSColor {
    convenience init(srgbHex hex: Int) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

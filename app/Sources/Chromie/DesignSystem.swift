import SwiftUI

/// Use the SwiftUI.State property wrapper directly on CommandLineTools toolchains without SwiftUIMacros.
typealias ViewState<Value> = SwiftUI.State<Value>

/// Shared chrome metrics so the header, session bar, and settings tab strip
/// keep identical heights, paddings, and icon sizes across modes.
enum Chrome {
    static let headerHeight: CGFloat = 40
    static let rowHeight: CGFloat = 32
    static let horizontalPadding: CGFloat = 12
    static let itemSpacing: CGFloat = 2
    static let iconFontSize: CGFloat = 15
    static let iconFrame: CGFloat = 24
    static let smallIconSize: CGFloat = 11
    static let chipRadius: CGFloat = 6
    static let pickerWidth: CGFloat = 200
    // Chromie = bronze dragonflight: gold/bronze chrome, arcane blue for
    // links and rare-quality affordances (WoW's item-color language).
    static let gold = Color(red: 0.95, green: 0.78, blue: 0.38)
    static let bronze = Color(red: 0.75, green: 0.54, blue: 0.24)
    static let arcane = Color(red: 0.45, green: 0.72, blue: 1.0)
    static let barBackground = Color.black.opacity(0.2)
    static let dividerTint = Color.white.opacity(0.1)
}

/// Fixed-size icon button: without the frame, SF Symbols of different shapes
/// (chat bubbles vs. gear vs. lock) shift neighbors when the icon changes.
struct ChromeIconButton: View {
    let systemName: String
    var size: CGFloat = Chrome.iconFontSize
    var tint: Color = .secondary
    var helpText: String = ""
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size, weight: .medium))
                .foregroundColor(tint)
                .frame(width: Chrome.iconFrame, height: Chrome.iconFrame)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(helpText)
    }
}


struct GoldProminentButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.caption.weight(.semibold))
            .foregroundColor(Color(red: 0.10, green: 0.07, blue: 0.02))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: Chrome.chipRadius, style: .continuous)
                    .fill(Chrome.gold.opacity(configuration.isPressed ? 0.75 : 1.0))
            )
    }
}

struct GoldTestButton: View {
    let title: String
    let isTesting: Bool
    var isDisabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Text(title)
                    .opacity(isTesting ? 0 : 1)
                if isTesting {
                    ProgressView()
                        .scaleEffect(0.5)
                        .environment(\.colorScheme, .light)
                }
            }
            .frame(minWidth: 52)
        }
        .buttonStyle(GoldProminentButtonStyle())
        .disabled(isTesting || isDisabled)
    }
}

/// Secondary action: same metrics as the gold primary so button rows line up.
struct ChromeSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.caption.weight(.medium))
            .foregroundColor(.white.opacity(0.85))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: Chrome.chipRadius, style: .continuous)
                    .fill(Color.white.opacity(configuration.isPressed ? 0.10 : 0.14))
            )
    }
}

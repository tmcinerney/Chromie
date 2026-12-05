import SwiftUI

/// A flow layout that wraps run-level inline tokens (words, pills) like text,
/// while letting coordinate pills keep a real button hit target.
struct FlowLayout: Layout {
    var itemSpacing: CGFloat = 4
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                widest = max(widest, x - itemSpacing)
                x = 0
                y += lineHeight + lineSpacing
                lineHeight = 0
            }
            x += size.width + itemSpacing
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: min(maxWidth, max(widest, x - itemSpacing)), height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let maxWidth = bounds.width
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += lineHeight + lineSpacing
                lineHeight = 0
            }
            subview.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), proposal: .unspecified)
            x += size.width + itemSpacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}

/// Renders inline markdown with coordinates as clickable pills.
struct InlineRichText: View {
    let raw: String
    var fontScale: Double = 1.0
    var onWay: ((String, String) -> Void)?

    private struct Token: Identifiable {
        let id: Int
        let text: String
        let attributed: AttributedString?
        let x: String?
        let y: String?
    }

    private var bodyFont: Font { .system(size: 13 * fontScale) }

    var body: some View {
        let tokens = Self.tokens(from: MarkdownBlocksView.inlineAttributed(raw))
        FlowLayout(itemSpacing: 0, lineSpacing: 3) {
            ForEach(tokens) { token in
                if let x = token.x, let y = token.y {
                    Button {
                        onWay?(x, y)
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "mappin.and.ellipse")
                                .font(.system(size: 9 * fontScale, weight: .semibold))
                                .foregroundColor(Chrome.gold)
                            Text(token.text.replacingOccurrences(of: ",", with: ", "))
                                .font(.system(size: 11.5 * fontScale, weight: .medium))
                                .monospacedDigit()
                        }
                        .foregroundColor(Chrome.arcane)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 0.5)
                        .background(Capsule().fill(Chrome.arcane.opacity(0.16)))
                        .overlay(Capsule().stroke(Chrome.arcane.opacity(0.45), lineWidth: 0.75))
                    }
                    .buttonStyle(.plain)
                    .help("Copy /way \(x) \(y)")
                } else {
                    Text(token.attributed ?? AttributedString(token.text))
                        .font(bodyFont)
                        .foregroundColor(.white.opacity(0.9))
                        .fixedSize()
                }
            }
        }
    }

    /// Splits attributed text into word tokens and coordinate pills.
    private static func tokens(from attr: AttributedString) -> [Token] {
        var out: [Token] = []
        var idx = 0
        for run in attr.runs {
            let text = String(attr[run.range].characters)
            if let link = run.link, link.scheme == "chromie-way" {
                let payload = link.absoluteString.replacingOccurrences(of: "chromie-way:", with: "")
                let parts = payload.split(separator: ",")
                if parts.count == 2 {
                    out.append(Token(id: idx, text: text, attributed: nil,
                                     x: String(parts[0]).trimmingCharacters(in: .whitespaces),
                                     y: String(parts[1]).trimmingCharacters(in: .whitespaces)))
                    idx += 1
                    continue
                }
            }
            // Split into word+trailing-space chunks so wrapping matches text flow.
            var piece = ""
            for ch in text {
                piece.append(ch)
                if ch == " " {
                    var a = AttributedString(piece)
                    a.inlinePresentationIntent = run.inlinePresentationIntent
                    out.append(Token(id: idx, text: piece, attributed: a, x: nil, y: nil))
                    idx += 1
                    piece = ""
                }
            }
            if !piece.isEmpty {
                var a = AttributedString(piece)
                a.inlinePresentationIntent = run.inlinePresentationIntent
                out.append(Token(id: idx, text: piece, attributed: a, x: nil, y: nil))
                idx += 1
            }
        }
        return out
    }
}

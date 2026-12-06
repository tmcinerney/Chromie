import SwiftUI

private enum MarkdownBlock: Identifiable {
    case heading(Int, String, Int)
    case bullet(String, Int)
    case numbered(String, String, Int)
    case quote(String, Int)
    case code(String, Int)
    case image(String, URL, Int)
    case paragraph(String, Int)

    var id: Int {
        switch self {
        case .heading(_, _, let i),
             .bullet(_, let i),
             .numbered(_, _, let i),
             .quote(_, let i),
             .code(_, let i),
             .image(_, _, let i),
             .paragraph(_, let i):
            return i
        }
    }
}

struct MarkdownBlocksView: View {
    let text: String
    var fontScale: Double = 1.0
    var onWay: ((String, String) -> Void)? = nil

    private var bodyFont: Font { .system(size: 13 * fontScale) }
    private var headingFont: Font { .system(size: 13.5 * fontScale, weight: .semibold) }
    private var codeFont: Font { .system(size: 11.5 * fontScale, design: .monospaced) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Self.cachedParse(text)) { block in
                switch block {
                case .heading(let level, let title, _):
                    Text(Self.cachedInlineAttributed(title))
                        .font(level <= 2 ? headingFont : .system(size: 13 * fontScale, weight: .semibold))
                        .foregroundColor(Color(red: 1.0, green: 0.84, blue: 0.35))
                        .padding(.top, 2)
                        .textSelection(.enabled)

                case .bullet(let content, _):
                    HStack(alignment: .top, spacing: 6) {
                        Text("•")
                            .font(.system(size: 13 * fontScale, weight: .bold))
                            .foregroundColor(.cyan.opacity(0.85))
                        InlineRichText(raw: content, fontScale: fontScale, onWay: onWay)
                            .textSelection(.enabled)
                    }
                    .padding(.leading, 2)

                case .numbered(let num, let content, _):
                    HStack(alignment: .top, spacing: 6) {
                        Text(num)
                            .font(.system(size: 11.5 * fontScale, weight: .semibold))
                            .foregroundColor(Color(red: 1.0, green: 0.84, blue: 0.35))
                            .frame(minWidth: 16, alignment: .trailing)
                            .padding(.top, 2)
                        InlineRichText(raw: content, fontScale: fontScale, onWay: onWay)
                            .textSelection(.enabled)
                    }

                case .quote(let content, _):
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(Color.cyan.opacity(0.65))
                            .frame(width: 3)
                        Text(Self.cachedInlineAttributed(content))
                            .font(bodyFont)
                            .foregroundColor(.white.opacity(0.85))
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    .padding(.vertical, 3)
                    .padding(.horizontal, 6)
                    .background(Color.white.opacity(0.04))
                    .cornerRadius(6)

                case .code(let codeText, _):
                    CodeBlockView(code: codeText, font: codeFont)

                case .image(let alt, let url, _):
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(maxWidth: .infinity, maxHeight: 160, alignment: .leading)
                                .cornerRadius(8)
                        case .empty:
                            ProgressView().scaleEffect(0.6)
                        case .failure:
                            if !alt.isEmpty {
                                Link(alt, destination: url)
                                    .font(.caption)
                                    .foregroundColor(Chrome.arcane)
                            }
                        @unknown default:
                            EmptyView()
                        }
                    }


                case .paragraph(let content, _):
                    InlineRichText(raw: content, fontScale: fontScale, onWay: onWay)
                        .textSelection(.enabled)
                }
            }
        }
    }

    /// Wraps bare map coordinates in a markdown link so they render as inline
    /// clickable waypoint chips (scheme is handled by the overlay's openURL).
    private static let coordRegex = try? NSRegularExpression(
        pattern: "(?<![\\d.\\-–—])(\\d{1,3}(?:\\.\\d+)?)\\s*,\\s*(\\d{1,3}(?:\\.\\d+)?)(?![\\d.\\-–—])"
    )
    private static let parenCoordRegex = try? NSRegularExpression(
        pattern: "\\(\\s*(\\d{1,3}(?:\\.\\d+)?)\\s*,\\s*(\\d{1,3}(?:\\.\\d+)?)\\s*\\)"
    )
    private static let inlineCodeRegex = try? NSRegularExpression(pattern: "`[^`]+`")

    static func linkifiedCoords(_ raw: String) -> String {
        guard let bareRegex = coordRegex else { return raw }
        var held: [String] = []
        var text = raw

        func hold(_ regex: NSRegularExpression?, transform: (NSTextCheckingResult, NSString) -> String?) {
            guard let regex else { return }
            let ns = text as NSString
            var out = ""
            var last = 0
            for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                guard let replacement = transform(m, ns) else { continue }
                out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                held.append(replacement)
                out += "\u{F8FF}\(held.count - 1)\u{F8FF}"
                last = m.range.location + m.range.length
            }
            out += ns.substring(from: last)
            text = out
        }

        // 0) Turn coordinate-only inline code spans like `(56.0, 73.9)` into waypoint pills,
        //    and protect all other inline code spans (e.g. `/rl`, `Chromie.lua`) from rewriting.
        hold(inlineCodeRegex) { m, ns in
            let span = ns.substring(with: m.range)
            let inner = span.trimmingCharacters(in: CharacterSet(charactersIn: "`"))
                .trimmingCharacters(in: .whitespaces)
            let innerNS = inner as NSString
            if let pm = parenCoordRegex?.firstMatch(in: inner, range: NSRange(location: 0, length: innerNS.length)),
               pm.range.location == 0 && pm.range.length == innerNS.length {
                let xs = innerNS.substring(with: pm.range(at: 1))
                let ys = innerNS.substring(with: pm.range(at: 2))
                if let xv = Double(xs), let yv = Double(ys), xv > 0, xv <= 100, yv > 0, yv <= 100 {
                    return "[\(xs), \(ys)](chromie-way:\(xs),\(ys))"
                }
            }
            if let bm = bareRegex.firstMatch(in: inner, range: NSRange(location: 0, length: innerNS.length)),
               bm.range.location == 0 && bm.range.length == innerNS.length {
                let xs = innerNS.substring(with: bm.range(at: 1))
                let ys = innerNS.substring(with: bm.range(at: 2))
                if let xv = Double(xs), let yv = Double(ys), xv > 0, xv <= 100, yv > 0, yv <= 100 {
                    return "[\(xs), \(ys)](chromie-way:\(xs),\(ys))"
                }
            }
            return span
        }

        // 1) "(36, 44)" → sentinel so the bare pass can't re-link it.
        hold(parenCoordRegex) { m, ns in
            let xs = ns.substring(with: m.range(at: 1))
            let ys = ns.substring(with: m.range(at: 2))
            guard let xv = Double(xs), let yv = Double(ys), xv > 0, xv <= 100, yv > 0, yv <= 100 else { return nil }
            return "[\(xs), \(ys)](chromie-way:\(xs),\(ys))"
        }

        // 2) Bare "36, 44" → link.
        let ns2 = text as NSString
        var out2 = ""
        var last2 = 0
        for m in bareRegex.matches(in: text, range: NSRange(location: 0, length: ns2.length)) {
            let xs = ns2.substring(with: m.range(at: 1))
            let ys = ns2.substring(with: m.range(at: 2))
            guard let xv = Double(xs), let yv = Double(ys), xv > 0, xv <= 100, yv > 0, yv <= 100 else { continue }
            out2 += ns2.substring(with: NSRange(location: last2, length: m.range.location - last2))
            out2 += "[\(ns2.substring(with: m.range))](chromie-way:\(xs),\(ys))"
            last2 = m.range.location + m.range.length
        }
        out2 += ns2.substring(from: last2)
        text = out2

        // 3) Restore protected/linkified sentinels.
        for (i, replacement) in held.enumerated() {
            text = text.replacingOccurrences(of: "\u{F8FF}\(i)\u{F8FF}", with: replacement)
        }
        return text
    }

    static func inlineAttributed(_ raw: String) -> AttributedString {
        guard var attr = try? AttributedString(
            markdown: linkifiedCoords(raw),
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace
            )
        ) else {
            return AttributedString(raw)
        }
        for run in attr.runs {
            if run.inlinePresentationIntent?.contains(.code) == true {
                attr[run.range].foregroundColor = Color(red: 0.65, green: 0.90, blue: 1.0)
            } else if run.link != nil {
                attr[run.range].foregroundColor = .cyan
            }
        }
        return attr
    }

    private static let cacheLock = NSLock()
    private static var parseCache: [String: [MarkdownBlock]] = [:]
    private static var attributedCache: [String: AttributedString] = [:]
    private static let cacheLimit = 256

    private static func cachedParse(_ raw: String) -> [MarkdownBlock] {
        cacheLock.lock()
        if let hit = parseCache[raw] { cacheLock.unlock(); return hit }
        cacheLock.unlock()
        let blocks = parse(raw)
        cacheLock.lock()
        if parseCache.count >= cacheLimit { parseCache.removeAll(keepingCapacity: true) }
        parseCache[raw] = blocks
        cacheLock.unlock()
        return blocks
    }

    static func cachedInlineAttributed(_ raw: String) -> AttributedString {
        cacheLock.lock()
        if let hit = attributedCache[raw] { cacheLock.unlock(); return hit }
        cacheLock.unlock()
        let attr = inlineAttributed(raw)
        cacheLock.lock()
        if attributedCache.count >= cacheLimit { attributedCache.removeAll(keepingCapacity: true) }
        attributedCache[raw] = attr
        cacheLock.unlock()
        return attr
    }

    private static func parse(_ raw: String) -> [MarkdownBlock] {
        let lines = raw.components(separatedBy: .newlines)
        var blocks: [MarkdownBlock] = []
        var idx = 0
        var i = 0
        var paragraphBuf: [String] = []

        func flushParagraph() {
            guard !paragraphBuf.isEmpty else { return }
            blocks.append(.paragraph(paragraphBuf.joined(separator: "\n"), idx))
            idx += 1
            paragraphBuf.removeAll()
        }

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                flushParagraph()
                i += 1
                var codeLines: [String] = []
                while i < lines.count && !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    codeLines.append(lines[i])
                    i += 1
                }
                blocks.append(.code(codeLines.joined(separator: "\n"), idx))
                idx += 1
                i += 1
                continue
            }

            if trimmed.isEmpty {
                flushParagraph()
                i += 1
                continue
            }

            if let imgMatch = matchImage(trimmed) {
                flushParagraph()
                blocks.append(.image(imgMatch.alt, imgMatch.url, idx))
                idx += 1
                i += 1
                continue
            }

            if trimmed.hasPrefix("### ") {
                flushParagraph()
                blocks.append(.heading(3, String(trimmed.dropFirst(4)), idx))
                idx += 1
            } else if trimmed.hasPrefix("## ") {
                flushParagraph()
                blocks.append(.heading(2, String(trimmed.dropFirst(3)), idx))
                idx += 1
            } else if trimmed.hasPrefix("# ") {
                flushParagraph()
                blocks.append(.heading(1, String(trimmed.dropFirst(2)), idx))
                idx += 1
            } else if trimmed.hasPrefix("> ") {
                flushParagraph()
                blocks.append(.quote(String(trimmed.dropFirst(2)), idx))
                idx += 1
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("• ") {
                flushParagraph()
                blocks.append(.bullet(String(trimmed.dropFirst(2)), idx))
                idx += 1
            } else if let numMatch = matchNumbered(trimmed) {
                flushParagraph()
                blocks.append(.numbered(numMatch.prefix, numMatch.body, idx))
                idx += 1
            } else {
                paragraphBuf.append(trimmed)
            }
            i += 1
        }
        flushParagraph()
        return blocks
    }

    private static func matchNumbered(_ line: String) -> (prefix: String, body: String)? {
        guard let dotRange = line.range(of: ". "),
              dotRange.lowerBound > line.startIndex else { return nil }
        let numPart = String(line[..<dotRange.lowerBound])
        guard numPart.count <= 3, numPart.allSatisfy({ $0.isNumber }) else { return nil }
        let body = String(line[dotRange.upperBound...])
        return ("\(numPart).", body)
    }

    private static func matchImage(_ line: String) -> (alt: String, url: URL)? {
        guard line.hasPrefix("!["),
              let mid = line.range(of: "]("),
              line.hasSuffix(")") else { return nil }
        let alt = String(line[line.index(line.startIndex, offsetBy: 2)..<mid.lowerBound])
        let urlStr = String(line[mid.upperBound..<line.index(before: line.endIndex)])
        guard let url = URL(string: urlStr),
              url.scheme?.lowercased() == "https" else { return nil }
        return (alt, url)
    }
}

private struct CodeBlockView: View {
    let code: String
    let font: Font
    @ViewState private var copied = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(font)
                    .foregroundColor(Color(red: 0.72, green: 0.92, blue: 1.0))
                    .textSelection(.enabled)
                    .padding(.vertical, 8)
                    .padding(.leading, 8)
                    .padding(.trailing, 34)
            }

            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(code, forType: .string)
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    copied = false
                }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.caption2)
                    .foregroundColor(copied ? .green : .white.opacity(0.65))
                    .padding(5)
                    .background(Color.black.opacity(0.55))
                    .cornerRadius(5)
            }
            .buttonStyle(.plain)
            .padding(5)
            .help("Copy code block")
        }
        .background(Color.black.opacity(0.35))
        .cornerRadius(6)
    }
}


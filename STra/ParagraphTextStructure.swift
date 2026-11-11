import AppKit
import Foundation

enum ParagraphTextBlockKind: Equatable {
    case plainLine
    case listItem(marker: String)
    case blankLine
}

struct ParagraphTextBlock: Equatable {
    let kind: ParagraphTextBlockKind
    var bodyLines: [String]

    var marker: String? {
        guard case .listItem(let marker) = kind else { return nil }
        return marker
    }

    var bodyText: String {
        bodyLines
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    var displayText: String {
        switch kind {
        case .plainLine:
            return bodyText
        case .listItem(let marker):
            let text = bodyText
            return text.isEmpty ? marker : "\(marker) \(text)"
        case .blankLine:
            return ""
        }
    }
}

struct ParagraphTextStructure: Equatable {
    let blocks: [ParagraphTextBlock]

    static func fromText(_ text: String) -> ParagraphTextStructure {
        let blocks = text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            let trimmedText = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedText.isEmpty {
                return ParagraphTextBlock(kind: .blankLine, bodyLines: [])
            }

            if let markerMatch = markerMatch(in: trimmedText) {
                return ParagraphTextBlock(
                    kind: .listItem(marker: markerMatch.marker),
                    bodyLines: [markerMatch.body]
                )
            }

            return ParagraphTextBlock(kind: .plainLine, bodyLines: [trimmedText])
        }
        return ParagraphTextStructure(blocks: blocks)
    }

    private static func markerMatch(in text: String) -> MarkerMatch? {
        for marker in bulletMarkers {
            guard text.hasPrefix(marker) else { continue }

            let remainder = text.dropFirst(marker.count)
            guard remainder.first?.isWhitespace == true else { continue }

            let body = remainder.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty else { continue }
            return MarkerMatch(marker: marker, body: body)
        }

        guard let match = orderedMarkerRegex.firstMatch(
            in: text,
            options: [],
            range: NSRange(text.startIndex..., in: text)
        ) else {
            return nil
        }

        guard let markerRange = Range(match.range(at: 1), in: text),
              let bodyRange = Range(match.range(at: 2), in: text) else {
            return nil
        }

        let marker = String(text[markerRange])
        let body = String(text[bodyRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return nil }

        return MarkerMatch(marker: marker, body: body)
    }

    private static let bulletMarkers = [
        "•",
        "·",
        "●",
        "○",
        "▪",
        "-",
        "–",
        "—",
        "*",
    ]

    private static let orderedMarkerRegex = try! NSRegularExpression(
        pattern: #"^((?:\d+|[A-Za-z])[.)])\s+(.+)$"#
    )
}

struct ParagraphTextAttributedStringBuilder {
    static func build(
        text: String,
        font: NSFont,
        textColor: NSColor,
        preferredLineHeight: CGFloat
    ) -> NSAttributedString {
        let structure = ParagraphTextStructure.fromText(text)
        let result = NSMutableAttributedString()

        if structure.blocks.isEmpty {
            return NSAttributedString(
                string: "",
                attributes: baseAttributes(
                    font: font,
                    textColor: textColor,
                    preferredLineHeight: preferredLineHeight
                )
            )
        }

        for (index, block) in structure.blocks.enumerated() {
            let attributes = attributes(
                for: block,
                font: font,
                textColor: textColor,
                preferredLineHeight: preferredLineHeight
            )
            result.append(NSAttributedString(string: block.displayText, attributes: attributes))

            if index < structure.blocks.count - 1 {
                result.append(NSAttributedString(string: "\n", attributes: attributes))
            }
        }

        return result
    }

    static func paragraphStyle(
        for block: ParagraphTextBlock,
        font: NSFont,
        preferredLineHeight: CGFloat
    ) -> NSParagraphStyle {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineBreakMode = .byWordWrapping
        paragraphStyle.minimumLineHeight = preferredLineHeight
        paragraphStyle.maximumLineHeight = preferredLineHeight

        if let marker = block.marker {
            let markerWidth = ceil((marker + " ").size(withAttributes: [.font: font]).width)
            paragraphStyle.firstLineHeadIndent = 0
            paragraphStyle.headIndent = markerWidth
        }

        return paragraphStyle
    }

    private static func attributes(
        for block: ParagraphTextBlock,
        font: NSFont,
        textColor: NSColor,
        preferredLineHeight: CGFloat
    ) -> [NSAttributedString.Key: Any] {
        [
            .font: font,
            .foregroundColor: textColor,
            .paragraphStyle: paragraphStyle(
                for: block,
                font: font,
                preferredLineHeight: preferredLineHeight
            ),
        ]
    }

    private static func baseAttributes(
        font: NSFont,
        textColor: NSColor,
        preferredLineHeight: CGFloat
    ) -> [NSAttributedString.Key: Any] {
        attributes(
            for: ParagraphTextBlock(kind: .plainLine, bodyLines: []),
            font: font,
            textColor: textColor,
            preferredLineHeight: preferredLineHeight
        )
    }
}

private struct MarkerMatch {
    let marker: String
    let body: String
}

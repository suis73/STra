import AppKit
import Foundation

nonisolated struct SystemDictionaryEntry: Equatable, Sendable {
    enum Style: Equatable, Sendable {
        case body, headword, emphasis, label, pronunciation, example
    }

    struct Run: Equatable, Sendable {
        var text: String
        let style: Style
    }

    let runs: [Run]

    static func parse(_ markup: String) -> Self? {
        let xml = markup.replacingOccurrences(
            of: #"<!DOCTYPE html(?: PUBLIC "[^"<>\[\]]*" "[^"<>\[\]]*")?>"#,
            with: "",
            options: .regularExpression
        )
        guard !xml.contains("<!DOCTYPE") else { return nil }
        let delegate = EntryParser()
        let parser = XMLParser(data: Data(xml.utf8))
        parser.delegate = delegate
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        guard parser.parse(), !delegate.runs.isEmpty else { return nil }
        return Self(runs: delegate.runs)
    }

    @MainActor
    func attributedText() -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = 18
        paragraph.paragraphSpacing = 2
        paragraph.lineBreakMode = .byWordWrapping

        let text = NSMutableAttributedString()
        for run in runs {
            let font: NSFont
            let color: NSColor
            switch run.style {
            case .body:
                (font, color) = (.systemFont(ofSize: 13), .labelColor)
            case .headword:
                (font, color) = (.systemFont(ofSize: 16, weight: .semibold), .labelColor)
            case .emphasis:
                (font, color) = (.systemFont(ofSize: 13, weight: .semibold), .labelColor)
            case .label:
                (font, color) = (.systemFont(ofSize: 12, weight: .semibold), .secondaryLabelColor)
            case .pronunciation, .example:
                (font, color) = (.systemFont(ofSize: 12), .secondaryLabelColor)
            }
            text.append(NSAttributedString(string: run.text, attributes: [
                .font: font, .foregroundColor: color, .paragraphStyle: paragraph,
            ]))
        }
        return text
    }
}

private nonisolated final class EntryParser: NSObject, XMLParserDelegate {
    private struct Element {
        let style: SystemDictionaryEntry.Style
        let isVisible: Bool
        let lineBreaks: Int
        let separatesWords: Bool
    }

    private var elements: [Element] = []
    private var pendingLineBreaks = 0
    private var pendingSpace = false
    private(set) var runs: [SystemDictionaryEntry.Run] = []

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName: String?,
        attributes: [String: String]
    ) {
        let tag = elementName.split(separator: ":").last.map(String.init) ?? elementName
        let classes = Set((attributes["class"] ?? "").split(whereSeparator: \.isWhitespace))
        let isVisible = (tag == "entry" || elements.last?.isVisible == true)
            && !["script", "style", "index", "iframe", "object"].contains(tag)
            && !classes.contains("syl_txt")
            && attributes["hidden"] == nil

        var style = elements.last?.style ?? .body
        var lineBreaks = 0
        var separatesWords = false
        if isVisible {
            if classes.contains("hw") || ["h1", "h2", "h3"].contains(tag) {
                style = .headword
            } else if !classes.isDisjoint(with: ["ph", "prx", "ty_pinyin"]) {
                style = .pronunciation
            } else if !classes.isDisjoint(with: ["pos", "ps", "sn", "ty_label"]) {
                style = .label
            } else if !classes.isDisjoint(with: ["eg", "ex", "exg"]) {
                style = .example
            } else if ["b", "strong"].contains(tag) || classes.contains("bold") {
                style = .emphasis
            }

            if !classes.isDisjoint(with: ["gramb", "se1", "se2", "etym", "subEntryBlock", "pvsec"]) {
                lineBreaks = 2
            } else if !classes.isDisjoint(with: ["msDict", "semb", "eg", "exg"])
                || ["p", "div", "li", "br", "hr", "h1", "h2", "h3"].contains(tag) {
                lineBreaks = 1
            }
            separatesWords = !classes.isDisjoint(with: ["hw", "prx", "pos", "ps", "sn", "df", "trans", "ind"])
            pendingLineBreaks = max(pendingLineBreaks, lineBreaks)
            pendingSpace = pendingSpace || separatesWords
        }
        elements.append(Element(style: style, isVisible: isVisible, lineBreaks: lineBreaks, separatesWords: separatesWords))
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        guard let element = elements.popLast(), element.isVisible else { return }
        pendingLineBreaks = max(pendingLineBreaks, element.lineBreaks)
        pendingSpace = pendingSpace || element.separatesWords
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard let element = elements.last, element.isVisible else { return }
        let text = string.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard let first = text.first else {
            pendingSpace = pendingSpace || !string.isEmpty
            return
        }

        if let previous = runs.last?.text.last {
            if pendingLineBreaks > 0 {
                append(String(repeating: "\n", count: pendingLineBreaks), style: .body)
            } else if (pendingSpace || string.first?.isWhitespace == true),
                      !",.;:!?)]}，。；：！？、）】".contains(first),
                      !"([{（【".contains(previous) {
                append(" ", style: element.style)
            }
        }
        append(text, style: element.style)
        pendingLineBreaks = 0
        pendingSpace = string.last?.isWhitespace == true
    }

    private func append(_ text: String, style: SystemDictionaryEntry.Style) {
        if let last = runs.indices.last, runs[last].style == style {
            runs[last].text += text
        } else {
            runs.append(.init(text: text, style: style))
        }
    }
}

import AppKit
import Foundation

/// Puts appcast-embedded Markdown release notes through the system Markdown parser.
///
/// Sparkle only renders Markdown when the appcast `<description>` carries
/// `sparkle:descriptionFormat="markdown"`; some.im feeds ship without that attribute,
/// so the notes reach the alert as plain text and the `###`, `-` and `**` markers are
/// shown literally. This helper re-parses such text with `AttributedString(markdown:)`
/// before Sparkle displays it.
nonisolated enum UpdateReleaseNotesMarkdown {
    /// Lightweight Markdown detection: headings, unordered or ordered lists, bold
    /// runs and inline code markers. Plain-text notes never match, and a false
    /// negative falls back to showing the original text.
    static func looksLikeMarkdown(_ text: String) -> Bool {
        let markers = ["\n#", "\n-", "\n*", "\n+", "\n1.", "\n**", "`"]
        if text.hasPrefix("#") || text.hasPrefix("**") || text.hasPrefix("`") { return true }
        if markers.contains(where: { text.contains($0) }) { return true }
        // Ordered lists may start the very first line, so also check the
        // line-start position there.
        return text.hasPrefix("1. ") || text.hasPrefix("1) ")
    }

    /// Returns nil when the system parser is unavailable or fails, so the caller
    /// can fall back to the original plain-text rendering.
    static func render(_ text: String, fontSize: CGFloat) -> NSAttributedString? {
        guard let source = try? AttributedString(markdown: text, options: .init()) else { return nil }
        let output = NSMutableAttributedString()
        let paragraphFont = NSFont.systemFont(ofSize: fontSize)
        let monoFont = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        enumerateFragments(of: source) { fragment, kind in
            append(fragment: fragment, kind: kind, to: output,
                   paragraphFont: paragraphFont, monoFont: monoFont)
        }
        return output.length > 0 ? output : nil
    }

    // MARK: - Implementation

    private static func enumerateFragments(
        of source: AttributedString,
        _ visit: (NSAttributedString, PresentationIntent.Kind) -> Void
    ) {
        // Walk the runs of the parsed AttributedString, slicing a pre-bridged
        // NSAttributedString per run so inline emphasis (bold, italic, code,
        // links) survives into the output. `enumerateSubstrings` lives on
        // `String`, and calling it through the scoped container trips a Swift
        // 6.4 type-checker assertion, so runs are walked manually.
        let bridged = NSAttributedString(source)
        var index = source.startIndex
        var offset = 0
        while index < source.endIndex {
            let next = source.index(afterRun: index)
            let fragment: AttributedSubstring = source[index..<next]
            let length = String(fragment.characters).utf16.count
            let range = NSRange(location: offset, length: length)
            let slice = bridged.attributedSubstring(from: range)
            let kind: PresentationIntent.Kind
            if let intent: PresentationIntent = fragment[dynamicMember: \.presentationIntent] {
                kind = intent.components.first?.kind ?? .paragraph
            } else {
                kind = .paragraph
            }
            visit(slice, kind)
            offset += length
            index = next
        }
    }

    private static func append(
        fragment: NSAttributedString,
        kind: PresentationIntent.Kind,
        to output: NSMutableAttributedString,
        paragraphFont: NSFont,
        monoFont: NSFont
    ) {
        if output.length > 0 {
            output.append(NSAttributedString(string: "\n"))
        }

        let style = paragraphStyle(for: kind, baseFont: paragraphFont)
        let font = headingFont(for: kind, baseFont: paragraphFont)
        let run = NSMutableAttributedString(attributedString: fragment)
        var attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.textColor,
            .paragraphStyle: style,
        ]
        if case .codeBlock = kind {
            attributes[.font] = monoFont
        }
        run.addAttributes(attributes, range: NSRange(location: 0, length: run.length))
        applyInlineEmphasis(to: run, baseFont: paragraphFont)
        output.append(run)
    }

    /// The system parser marks inline emphasis only with the marker attributes
    /// (`NSInlinePresentationIntent`), which NSTextView ignores; bold/italic/code
    /// runs would look identical to plain text. Convert the marks into real
    /// font traits: bold and italic runs get the matching system-font trait,
    /// inline code gets the monospaced font.
    private static func applyInlineEmphasis(to run: NSMutableAttributedString, baseFont: NSFont) {
        let inlineKey = NSAttributedString.Key(rawValue: "NSInlinePresentationIntent")
        var location = 0
        while location < run.length {
            var effective = NSRange()
            let attributes = run.attributes(at: location, effectiveRange: &effective)
            guard let raw = attributes[inlineKey] as? UInt else {
                location = NSMaxRange(effective)
                continue
            }
            let mark = InlinePresentationIntent(rawValue: raw)
            var font = (attributes[.font] as? NSFont) ?? baseFont
            let manager = NSFontManager.shared
            // InlinePresentationIntent raw values: 1 = emphasized (italic),
            // 2 = strong (bold), 4 = inline code (monospaced). Each mark maps
            // to a real font trait so the emphasis survives into Sparkle's
            // NSTextView. The Swift names for 2 and 4 are not stable across
            // SDKs, so match the documented raw values.
            if mark.contains(.emphasized) {
                font = manager.convert(font, toHaveTrait: .italicFontMask)
            }
            if raw & 2 != 0 {
                font = manager.convert(font, toHaveTrait: .boldFontMask)
            }
            if mark.contains(.code) {
                if let descriptor = font.fontDescriptor.withDesign(.monospaced),
                   let mono = NSFont(descriptor: descriptor, size: baseFont.pointSize) {
                    font = mono
                }
            }
            run.addAttribute(.font, value: font, range: effective)
            location = NSMaxRange(effective)
        }
    }

    private static func paragraphStyle(for kind: PresentationIntent.Kind, baseFont: NSFont) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacingBefore = 0
        style.paragraphSpacing = 0
        style.headIndent = 0
        style.firstLineHeadIndent = 0
        style.defaultTabInterval = baseFont.pointSize * 1.38

        switch kind {
        case .header:
            let spacing = headingFont(for: kind, baseFont: baseFont).pointSize * 0.8
            style.paragraphSpacingBefore = spacing
            style.paragraphSpacing = spacing
        case .listItem, .unorderedList, .orderedList:
            style.headIndent = baseFont.pointSize * 1.4
            style.firstLineHeadIndent = 0
        default:
            break
        }
        return style
    }

    private static func headingFont(for kind: PresentationIntent.Kind, baseFont: NSFont) -> NSFont {
        guard case let .header(level) = kind else { return baseFont }
        let scale: CGFloat
        switch level {
        case 1: scale = 1.5
        case 2: scale = 1.3
        case 3: scale = 1.2
        default: scale = 1.1
        }
        return NSFont.boldSystemFont(ofSize: baseFont.pointSize * scale)
    }
}
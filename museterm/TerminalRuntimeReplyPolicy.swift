import Foundation

/// SwiftTerm emits mouse input through the same delegate as emulator replies.
/// Classifying it here only selects the normal human-input path; it never
/// grants access to the protocol-reply path or bypasses the ownership lock.
nonisolated enum TerminalMouseReportPolicy {
    private static let maximumBytes = 64
    private static let expression = try? NSRegularExpression(pattern:
        "^(?:<[0-9]{1,3};[0-9]{1,8};[0-9]{1,8}[Mm]|[0-9]{1,3};[0-9]{1,8};[0-9]{1,8}M)$")

    static func isMouseReport(_ data: ArraySlice<UInt8>) -> Bool {
        guard data.count <= maximumBytes else { return false }
        let body: ArraySlice<UInt8>
        if data.starts(with: [0x1b, 0x5b]) { body = data.dropFirst(2) }
        else if data.first == 0x9b { body = data.dropFirst() }
        else { return false }
        if body.first == 0x4d {
            let coordinates = body.dropFirst()
            if coordinates.count == 3 { return coordinates.allSatisfy { $0 >= 32 } }
            guard let text = String(bytes: coordinates, encoding: .utf8) else { return false }
            return text.unicodeScalars.count == 3 && text.unicodeScalars.allSatisfy { $0.value >= 32 }
        }
        guard let text = String(bytes: body, encoding: .utf8), let expression else { return false }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return expression.firstMatch(in: text, range: range)?.range == range
    }
}

/// Emulator responses can continue during an AI lease. This path cannot carry
/// printable commands, line breaks, pasted text or arbitrary OSC payloads.
nonisolated enum TerminalRuntimeReplyPolicy {
    private static let maximumBytes = 1_024
    private static let maximumReplies = 16

    // Match complete, fixed diagnostic strings emitted by SwiftTerm's KittyGraphics.swift.
    // Accepting an error prefix followed by arbitrary text would make this an input channel.
    private static let kittyErrors = [
        "ECYCLE: parent chain creates a cycle",
        "EINVAL: bad path",
        "EINVAL: bad payload",
        "EINVAL: base frame not found",
        "EINVAL: decompression failed",
        "EINVAL: destination rectangle out of bounds",
        "EINVAL: dimensions required",
        "EINVAL: dimensions too large",
        "EINVAL: frame dimensions exceed image",
        "EINVAL: image ID required",
        "EINVAL: image data incomplete",
        "EINVAL: invalid data",
        "EINVAL: invalid source rectangle",
        "EINVAL: placement cannot be its own parent",
        "EINVAL: source and destination rectangles overlap",
        "EINVAL: source rectangle out of bounds",
        "EINVAL: temporary file not in temp dir",
        "EINVAL: unsupported action",
        "EINVAL: unsupported format",
        "EINVAL: unsupported medium",
        "EINVAL: virtual placement cannot refer to a parent",
        "ENODATA: insufficient data",
        "ENOENT: destination frame not found",
        "ENOENT: image not found",
        "ENOENT: parent chain ancestor not found",
        "ENOENT: source frame not found",
        "ENOMEM: out of memory",
        "ENOPARENT: parent image not found",
        "ENOPARENT: parent placement not found",
        "ENOSPC: animation frame storage full",
        "ENOTSUP",
        "ENOTSUP: unsupported transmission",
        "ETOODEEP: parent chain too deep"
    ]

    private static let expression: NSRegularExpression? = {
        let csi = #"\x1b\[[0-9;?><]{0,80}[Rcnt]"#
        let osc = #"\x1b\][0-9]{1,2};rgb:[0-9a-fA-F]{1,4}/[0-9a-fA-F]{1,4}/[0-9a-fA-F]{1,4}(?:\x07|\x1b\\)"#
        let id = "[1-9][0-9]{0,9}"
        let image = "i=\(id)"
        let number = "I=\(id)"
        let placement = "(?:,p=\(id))?"
        let success = "\(image)(?:,\(number))?\(placement)(?:,r=\(id))?;OK"
        let diagnostics = kittyErrors.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
        let failure = "(?:\(image)|\(number))\(placement);(?:\(diagnostics))"
        let conflict = NSRegularExpression.escapedPattern(for: "EINVAL: image ID and number are mutually exclusive")
        let body = "(?:\(success)|\(failure)|\(image),\(number)\(placement);\(conflict))"
        let kitty = #"(?:\x1b_G\#(body)\x1b\\|\x9fG\#(body)\x9c)"#
        return try? NSRegularExpression(pattern: #"\A(?:\#(csi)|\#(osc)|\#(kitty)){1,\#(maximumReplies)}\z"#)
    }()

    static func allows(_ data: Data) -> Bool {
        // Decode each byte independently so both APC/ST encodings can be matched exactly.
        guard !data.isEmpty, data.count <= maximumBytes, let text = String(data: data, encoding: .isoLatin1),
              let expression else { return false }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return expression.firstMatch(in: text, range: range)?.range == range
    }
}

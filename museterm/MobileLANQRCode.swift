import AppKit
import CoreImage
import CryptoKit

/// Renders the pairing payload as a scannable QR code. The payload contains the
/// pairing token and the gateway certificate DER, so the image is shown only in
/// the settings window and is never written to disk or logs.
nonisolated enum MobileLANQRCode {
    /// Uses low error correction to fit the certificate DER in a single QR
    /// symbol. Returns nil when the payload exceeds QR capacity or cannot be
    /// encoded; the UI then asks the user to refresh the pairing.
    static func image(for content: Data, scale: CGFloat = 8) -> NSImage? {
        guard !content.isEmpty,
              let filter = CIFilter(name: "CIQRCodeGenerator") else {
            return nil
        }
        filter.setValue(content, forKey: "inputMessage")
        filter.setValue("L", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let transformed = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let representation = NSCIImageRep(ciImage: transformed)
        let image = NSImage(size: representation.size)
        image.addRepresentation(representation)
        return image
    }

    static func image(
        for pairing: MobileLANPairingPayload,
        mode: MobileLANAccessMode = .lan,
        compatibility: Bool = false,
        scale: CGFloat = 8
    ) -> NSImage? {
        guard let content = content(for: pairing, mode: mode, compatibility: compatibility) else { return nil }
        return image(for: content, scale: scale)
    }

    static func content(
        for pairing: MobileLANPairingPayload,
        mode: MobileLANAccessMode,
        compatibility: Bool = false
    ) -> Data? {
        switch mode {
        case .lan:
            return compatibility ? pairing.qrContent() : (compactContent(for: pairing) ?? pairing.qrContent())
        case .internet:
            return internetContent(for: pairing)
        }
    }

    /// MTL2: Base45 of IPv4, big-endian port and Unix seconds, the raw
    /// 32-byte claim token, and the SHA-256 of the pinned DER certificate.
    /// The phone accepts the certificate presented by the gateway during TLS
    /// only when its digest matches.
    private static let compactPrefix = "MTL2:"
    private static let internetPrefix = "MTR1:"
    private static let roomPrefix = "mtr-"
    private static let roomSize = 16
    private static let lowercaseHex = Array("0123456789abcdef".utf8)
    private static let base45Alphabet = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:".utf8)
    private static let tokenSize = 32

    static func compactContent(for pairing: MobileLANPairingPayload) -> Data? {
        guard !pairing.hasRelayFields,
              pairing.protocolVersion == MobileLANProtocol.version,
              pairing.desktopName == MobileLANProtocol.desktopName,
              let url = URL(string: pairing.baseURL), url.scheme == "https",
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.path.isEmpty || url.path == "/",
              let host = url.host, MobileLANPrivateNetwork.isPrivateIPv4(host),
              let port = url.port, let portBytes = UInt16(exactly: port), portBytes != 0,
              let expires = pairing.expiresAtDate,
              let seconds = UInt32(exactly: expires.timeIntervalSince1970.rounded(.down)),
              let token = Data(base64Encoded: pairing.pairingToken
                  .replacingOccurrences(of: "-", with: "+")
                  .replacingOccurrences(of: "_", with: "/") + "="),
              token.count == tokenSize,
              let certificate = pairing.certificateData,
              !certificate.isEmpty else { return nil }
        let address = host.split(separator: ".").compactMap { UInt8($0) }
        guard address.count == 4 else { return nil }
        var bytes = Data(address)
        withUnsafeBytes(of: portBytes.bigEndian) { bytes.append(contentsOf: $0) }
        withUnsafeBytes(of: seconds.bigEndian) { bytes.append(contentsOf: $0) }
        bytes.append(token)
        bytes.append(contentsOf: SHA256.hash(data: certificate))
        return Data(compactPrefix.utf8) + encodeBase45(bytes)
    }

    /// MTR1 encodes the room, relay and claim tokens, DER digest and expiry.
    private static func internetContent(for pairing: MobileLANPairingPayload) -> Data? {
        guard pairing.protocolVersion == MobileLANProtocol.version,
              pairing.desktopName == MobileLANProtocol.desktopName,
              MobileLANAccessMode.internetGatewayURL(pairing.baseURL) != nil,
              let room = pairing.relayRoom.flatMap(decodeRoom),
              let relay = pairing.relayToken.flatMap(decodeRelayToken),
              let claim = decodeClaimToken(pairing.pairingToken),
              let certificate = pairing.certificateData, !certificate.isEmpty,
              let expires = pairing.expiresAtDate,
              let seconds = UInt32(exactly: expires.timeIntervalSince1970.rounded(.down)) else { return nil }

        var bytes = room + relay + claim
        bytes.append(contentsOf: SHA256.hash(data: certificate))
        withUnsafeBytes(of: seconds.bigEndian) { bytes.append(contentsOf: $0) }
        return Data(internetPrefix.utf8) + encodeBase45(bytes)
    }

    private static func decodeRoom(_ room: String) -> Data? {
        guard room.hasPrefix(roomPrefix) else { return nil }
        let digits = Array(room.utf8.dropFirst(roomPrefix.utf8.count))
        guard digits.count == roomSize * 2 else { return nil }
        var bytes = Data(capacity: roomSize)
        for offset in stride(from: 0, to: digits.count, by: 2) {
            guard let high = lowercaseHex.firstIndex(of: digits[offset]),
                  let low = lowercaseHex.firstIndex(of: digits[offset + 1]) else { return nil }
            bytes.append(UInt8(high * lowercaseHex.count + low))
        }
        return bytes
    }

    /// The relay token is the contract's strict 32-byte, unpadded Base64url.
    private static func decodeRelayToken(_ token: String) -> Data? {
        let standard = token.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        guard let decoded = Data(base64Encoded: standard + "="), decoded.count == tokenSize else { return nil }
        let canonical = decoded.base64EncodedString().dropLast()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        return token == canonical ? decoded : nil
    }

    /// The claim token's encoding is not specified beyond 32 bytes; accept the
    /// same Base64/Base64url forms as the existing LAN pairing payload.
    private static func decodeClaimToken(_ token: String) -> Data? {
        let standard = token
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
            .trimmingCharacters(in: CharacterSet(charactersIn: "="))
        guard let decoded = Data(base64Encoded: standard + "="), decoded.count == tokenSize else { return nil }
        return decoded
    }

    private static func encodeBase45(_ bytes: Data) -> Data {
        let radix = base45Alphabet.count
        var encoded = Data(capacity: (bytes.count * 3 + 1) / 2)
        for offset in stride(from: 0, to: bytes.count, by: 2) {
            let hasPair = offset + 1 < bytes.count
            let first = Int(bytes[offset])
            let value = hasPair ? first * 256 + Int(bytes[offset + 1]) : first
            encoded.append(base45Alphabet[value % radix])
            encoded.append(base45Alphabet[value / radix % radix])
            if hasPair {
                encoded.append(base45Alphabet[value / (radix * radix)])
            }
        }
        return encoded
    }
}

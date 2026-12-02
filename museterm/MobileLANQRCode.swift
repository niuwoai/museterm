import AppKit
import CoreImage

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

    static func image(for pairing: MobileLANPairingPayload, scale: CGFloat = 8) -> NSImage? {
        guard let content = pairing.qrContent() else { return nil }
        return image(for: content, scale: scale)
    }
}

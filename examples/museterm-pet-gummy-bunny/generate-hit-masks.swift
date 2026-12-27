// Run with Swift from this directory after changing a sprite. Copy the
// resulting JSON into the petHitMasks constant in web/index.html.
import Foundation
import ImageIO
import CoreGraphics

let size = 32
let url = URL(fileURLWithPath: "web/pets", isDirectory: true)
let sprites = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
var masks: [String: String] = [:]
for sprite in sprites where sprite.pathExtension == "png" {
    guard let source = CGImageSourceCreateWithURL(sprite as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
          let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                  bytesPerRow: size * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let alpha = context.data?.assumingMemoryBound(to: UInt8.self) else {
        fatalError("Cannot inspect \(sprite.lastPathComponent)")
    }
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
    var bits = Data(count: size * size / 8)
    for index in 0..<(size * size) where alpha[index * 4 + 3] >= 32 {
        bits[index / 8] |= 1 << (index % 8)
    }
    masks[sprite.deletingPathExtension().lastPathComponent] = bits.base64EncodedString()
}
let json = try JSONSerialization.data(withJSONObject: masks, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
print(String(decoding: json, as: UTF8.self))

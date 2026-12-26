import Foundation
import CoreGraphics
import ImageIO

let input = URL(fileURLWithPath: CommandLine.arguments[1])
let output = URL(fileURLWithPath: CommandLine.arguments[2])
let sizes = [16, 32, 128, 256, 512]

func load(_ url: URL, size: Int) -> CGImage {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
          image.width == size, image.height == size else {
        fatalError("Invalid icon size for \(url.lastPathComponent)")
    }
    return image
}

// Let ImageIO choose the native ICNS encoding, particularly for the small
// standard-resolution slots. The 32 px image occurs at both 1x and 2x.
guard let destination = CGImageDestinationCreateWithURL(output as CFURL, "com.apple.icns" as CFString,
                                                        sizes.count * 2, nil) else {
    fatalError("Cannot create \(output.lastPathComponent)")
}
var smallIcons: [(name: String, image: CGImage)] = []
for size in sizes {
    for scale in [1, 2] {
        let suffix = scale == 1 ? "" : "@2x"
        let url = input.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
        let dpi = 72 * scale
        let properties = [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary
        let image = load(url, size: size * scale)
        CGImageDestinationAddImage(destination, image, properties)
        if size <= 32 { smallIcons.append((url.lastPathComponent, image)) }
    }
}
guard CGImageDestinationFinalize(destination),
      let check = CGImageSourceCreateWithURL(output as CFURL, nil),
      CGImageSourceGetCount(check) == sizes.count * 2 else { fatalError("Failed to build icon family") }

// ImageIO alone accepted the old ICNS even when Finder and iconutil showed
// noise. Check the small images through the independent iconutil decoder.
func pixels(_ image: CGImage) -> [UInt8] {
    let size = image.width
    var bytes = [UInt8](repeating: 0, count: size * size * 4)
    bytes.withUnsafeMutableBytes { buffer in
        let context = CGContext(data: buffer.baseAddress, width: size, height: size,
                                bitsPerComponent: 8, bytesPerRow: size * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
    }
    return bytes
}

let decoded = input.deletingLastPathComponent().appendingPathComponent("\(UUID().uuidString).iconset")
defer { try? FileManager.default.removeItem(at: decoded) }
let decoder = Process()
decoder.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
decoder.arguments = ["-c", "iconset", "-o", decoded.path, output.path]
try decoder.run()
decoder.waitUntilExit()
guard decoder.terminationStatus == 0 else { fatalError("iconutil could not decode the icon family") }
for (name, image) in smallIcons {
    let actual = load(decoded.appendingPathComponent(name), size: image.width)
    guard zip(pixels(image), pixels(actual)).allSatisfy({ abs(Int($0) - Int($1)) <= 1 }) else {
        fatalError("Decoded Finder icon differs from source for \(name)")
    }
}
print("Verified Finder icons at 16 and 32 points, standard and Retina")

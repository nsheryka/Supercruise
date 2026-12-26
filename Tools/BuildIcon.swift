// Assemble standard PNG-backed macOS icon records without a GUI session.
import Foundation
import ImageIO

let input = URL(fileURLWithPath: CommandLine.arguments[1])
let output = URL(fileURLWithPath: CommandLine.arguments[2])
let sizes = [(16, "icp4", "ic11"), (32, "icp5", "ic12"), (128, "ic07", "ic13"),
             (256, "ic08", "ic14"), (512, "ic09", "ic10")]

func record(_ type: String, _ data: Data) -> Data {
    var length = UInt32(data.count + 8).bigEndian
    return Data(type.utf8) + withUnsafeBytes(of: &length) { Data($0) } + data
}

var icons = Data()
for (size, normal, retina) in sizes {
    for (scale, type) in [(1, normal), (2, retina)] {
        let suffix = scale == 1 ? "" : "@2x"
        let url = input.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
        let data = try Data(contentsOf: url)
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil),
              image.width == size * scale, image.height == image.width else {
            fatalError("Invalid icon size for \(url.lastPathComponent)")
        }
        icons.append(record(type, data))
    }
}
let file = record("icns", icons)
guard let check = CGImageSourceCreateWithData(file as CFData, nil),
      CGImageSourceGetCount(check) == sizes.count * 2 else { fatalError("Failed to decode icon family") }
try file.write(to: output)

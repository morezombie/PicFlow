// iOS applies its own mask. Save the opaque artwork without an alpha channel.
import CoreGraphics
import Foundation
import ImageIO

enum IconError: Error {
    case unreadable(String)
    case cannotWrite(String)
}

for filename in CommandLine.arguments.dropFirst() {
    let url = URL(fileURLWithPath: filename)
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
          let space = CGColorSpace(name: CGColorSpace.sRGB),
          let canvas = CGContext(data: nil, width: image.width, height: image.height,
                                 bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                 bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
        throw IconError.unreadable(filename)
    }

    canvas.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let png = NSMutableData()
    guard let opaque = canvas.makeImage(),
          let output = CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil) else {
        throw IconError.cannotWrite(filename)
    }
    CGImageDestinationAddImage(output, opaque, nil)
    guard CGImageDestinationFinalize(output) else {
        throw IconError.cannotWrite(filename)
    }
    try png.write(to: url, options: .atomic)
}

import Accelerate
import Flutter
import ImageIO
import libwebp

/// Limit peak memory when several covers or RSS images arrive together.
enum ImageCompression {
  private static let queue = DispatchQueue(label: "com.moyue.application.webp", qos: .utility)

  static func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let args = call.arguments as? [String: Any],
          let input = args["bytes"] as? FlutterStandardTypedData,
          let quality = args["quality"] as? Int,
          let maxDimension = args["maxDimension"] as? Int else {
      result(nil)
      return
    }
    queue.async {
      let output = autoreleasepool {
        encode(input.data, quality: quality, maxDimension: maxDimension)
      }
      DispatchQueue.main.async {
        result(output.map { FlutterStandardTypedData(bytes: $0) })
      }
    }
  }

  static func encode(_ data: Data, quality: Int, maxDimension: Int) -> Data? {
    // ImageIO applies EXIF orientation and downsamples before allocating the RGBA buffer.
    guard (1...2560).contains(maxDimension), (1...100).contains(quality),
          let source = CGImageSourceCreateWithData(data as CFData, nil),
          CGImageSourceGetCount(source) == 1 else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: maxDimension
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
          max(image.width, image.height) <= maxDimension,
          let space = CGColorSpace(name: CGColorSpace.sRGB),
          let format = vImage_CGImageFormat(
            bitsPerComponent: 8, bitsPerPixel: 32, colorSpace: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue)
              .union(.byteOrder32Big)),
          let pixels = try? vImage_Buffer(cgImage: image, format: format) else { return nil }
    defer { pixels.free() }
    // WebP takes straight alpha. Premultiplied RGB would darken translucent edges.
    var output: UnsafeMutablePointer<UInt8>?
    let count = WebPEncodeRGBA(pixels.data.assumingMemoryBound(to: UInt8.self),
                              Int32(pixels.width), Int32(pixels.height),
                              Int32(pixels.rowBytes), Float(quality), &output)
    guard let output else { return nil }
    defer { WebPFree(output) }
    guard count > 0, count < data.count else { return nil }
    return Data(bytes: output, count: count)
  }
}

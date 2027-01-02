import ImageIO
import UIKit
import XCTest
@testable import Runner

final class RunnerTests: XCTestCase {
  func testImportRejectsOversizeBeforeStaging() throws {
    for (ext, limit) in [("MD", 8), ("html", 8), ("htm", 8), ("txt", 40),
                         ("epub", 80), ("ZIP", 128), ("moyue", 128)] {
      let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        .appendingPathExtension(ext)
      try Data().write(to: url)
      defer { try? FileManager.default.removeItem(at: url) }
      let file = try FileHandle(forWritingTo: url)
      try file.truncate(atOffset: UInt64(limit * 1024 * 1024 + 1))
      try file.close()
      let staged = IncomingFiles.stage(url)
      defer {
        if let path = staged["path"] { try? FileManager.default.removeItem(atPath: path) }
      }
      XCTAssertNil(staged["path"], ext)
      let expected = limit == 128 ? "packageTooLarge" : "tooLarge:\(limit)"
      XCTAssertEqual(staged["failure"], expected, ext)
    }
  }

  func testExactSizeLimitStillStages() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      .appendingPathExtension("md")
    try Data().write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }
    let file = try FileHandle(forWritingTo: url)
    try file.truncate(atOffset: 8 * 1024 * 1024)
    try file.close()
    let stage = IncomingFiles.stage(url)
    let copy = URL(fileURLWithPath: try XCTUnwrap(stage["path"]))
    defer { try? FileManager.default.removeItem(at: copy) }
    XCTAssertEqual(try copy.resourceValues(forKeys: [.fileSizeKey]).fileSize, 8 * 1024 * 1024)
  }

  func testImportStagesIndependentCopies() throws {
    let manager = FileManager.default
    let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try manager.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? manager.removeItem(at: root) }
    for ext in ["MD", "txt", "htm", "html", "epub", "zip", "moyue"] {
      let source = root.appendingPathComponent("第一章.\(ext)")
      let bytes = Data("墨阅".utf8)
      try bytes.write(to: source)
      let stage = IncomingFiles.stage(source)
      XCTAssertEqual(stage["name"], source.lastPathComponent)
      let copy = URL(fileURLWithPath: try XCTUnwrap(stage["path"]))
      XCTAssertNotEqual(source, copy)
      XCTAssertEqual(try Data(contentsOf: copy), bytes)
      try manager.removeItem(at: copy)
      XCTAssertEqual(try Data(contentsOf: source), bytes)
    }
    XCTAssertEqual(IncomingFiles.stage(root.appendingPathComponent("book.pdf"))["failure"],
                   "unsupportedType")
    XCTAssertEqual(IncomingFiles.stage(root.appendingPathComponent("missing.md"))["failure"],
                   "unreadableFile")
  }

  func testImageCompressionPreservesTransparencyAndSizeLimit() throws {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let png = UIGraphicsImageRenderer(size: CGSize(width: 800, height: 400), format: format)
      .pngData { renderer in
        UIColor.red.withAlphaComponent(0.5).setFill()
        renderer.fill(CGRect(x: 0, y: 0, width: 800, height: 400))
      }
    let webp = try XCTUnwrap(ImageCompression.encode(png, quality: 75, maxDimension: 320))
    XCTAssertLessThan(webp.count, png.count)
    XCTAssertEqual(String(data: webp[8..<12], encoding: .ascii), "WEBP")
    let source = try XCTUnwrap(CGImageSourceCreateWithData(webp as CFData, nil))
    let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
    XCTAssertEqual(image.width, 320)
    XCTAssertEqual(image.height, 160)
    let sample = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                                        bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    sample.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    let rgba = try XCTUnwrap(sample.data).assumingMemoryBound(to: UInt8.self)
    XCTAssertEqual(Double(rgba[3]), 128, accuracy: 2)
    XCTAssertEqual(Double(rgba[0]), 128, accuracy: 5)
    XCTAssertNil(ImageCompression.encode(Data(), quality: 75, maxDimension: 320))
    XCTAssertNil(ImageCompression.encode(png, quality: 75, maxDimension: 0))
  }

  func testEmbeddedCore() throws {
    // Exercise the same lookup as Dart FFI and verify that the app supplied the symbol.
    let binary = "MoyueCore.framework/MoyueCore"
    let frameworks = try XCTUnwrap(Bundle.main.privateFrameworksURL)
    let expected = frameworks.appendingPathComponent(binary)
    let handle = try XCTUnwrap(dlopen("@executable_path/Frameworks/\(binary)", RTLD_NOW))
    defer { dlclose(handle) }
    let symbol = try XCTUnwrap(dlsym(handle, "moyue_core_abi_version"))
    var info = Dl_info()
    XCTAssertNotEqual(dladdr(symbol, &info), 0)
    let loaded = URL(fileURLWithPath: String(cString: try XCTUnwrap(info.dli_fname)))
    XCTAssertEqual(loaded.resolvingSymlinksInPath().path, expected.resolvingSymlinksInPath().path)
    let version = unsafeBitCast(symbol, to: (@convention(c) () -> UInt32).self)
    XCTAssertEqual(version(), 1)
    for name in ["ink_quantize", "epub_read_chapter", "markdown_index", "txt_read",
                 "html_parse", "rss_extract", "sha256_file", "writer_run"] {
      XCTAssertNotNil(dlsym(handle, "moyue_" + name), name)
    }
  }
}

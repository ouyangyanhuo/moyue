import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
                      options connectionOptions: UIScene.ConnectionOptions) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    receive(connectionOptions.urlContexts)
  }

  override func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
    receive(contexts)
    let other = contexts.filter { !$0.url.isFileURL }
    if !other.isEmpty { super.scene(scene, openURLContexts: other) }
  }

  private func receive(_ contexts: Set<UIOpenURLContext>) {
    let urls = contexts.map(\.url).filter(\.isFileURL)
    if !urls.isEmpty { IncomingFiles.shared.receive(urls) }
  }
}

final class IncomingFiles {
  static let shared = IncomingFiles()
  // Match DocumentImportPolicy and PackageArchiveLimits before copying a provider file.
  private static let limitMiB = [
    "md": 8, "html": 8, "htm": 8, "txt": 40, "epub": 80, "zip": 128, "moyue": 128
  ]
  private let queue = DispatchQueue(label: "com.moyue.application.import", qos: .userInitiated)
  private var pending = [[String: String]]()
  private var channel: FlutterMethodChannel?

  func connect(_ messenger: FlutterBinaryMessenger) {
    let bridge = FlutterMethodChannel(name: "com.moyue.application/incoming_files",
                                      binaryMessenger: messenger)
    channel = bridge
    bridge.setMethodCallHandler { [weak self] call, result in
      guard let self, call.method == "takePendingFiles" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let files = self.pending
      self.pending.removeAll()
      result(files)
    }
  }

  func receive(_ urls: [URL]) {
    queue.async {
      let files = urls.map(Self.stage)
      DispatchQueue.main.async {
        self.pending.append(contentsOf: files)
        self.channel?.invokeMethod("incomingFilesAvailable", arguments: nil)
      }
    }
  }

  // Dart deletes staged files after import. Never hand it the original URL.
  static func stage(_ url: URL) -> [String: String] {
    let name = url.lastPathComponent
    let ext = url.pathExtension.lowercased()
    guard url.isFileURL, let limit = limitMiB[ext] else {
      return ["name": name, "failure": "unsupportedType"]
    }
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    let manager = FileManager.default
    let copy = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      .appendingPathExtension(ext)
    var error: NSError?
    var copied = false
    var failure = "unreadableFile"
    NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { source in
      do {
        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize else { return }
        guard size <= limit * 1024 * 1024 else {
          failure = (ext == "zip" || ext == "moyue") ? "packageTooLarge" : "tooLarge:\(limit)"
          return
        }
        try manager.copyItem(at: source, to: copy)
        copied = true
      } catch {
        try? manager.removeItem(at: copy)
      }
    }
    guard copied else { return ["name": name, "failure": failure] }
    return ["name": name, "path": copy.path]
  }
}

import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MoyueEditorClipboard") else { return }
    let channel = FlutterMethodChannel(name: "com.moyue.application/system", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      guard call.method == "editorClipboard" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let board = UIPasteboard.general
      if let data = board.data(forPasteboardType: "public.html"),
         let html = String(data: data, encoding: .utf8) {
        result(["html": html])
      } else if board.hasImages, let image = board.image {
        DispatchQueue.global(qos: .userInitiated).async {
          let data = image.pngData()
          DispatchQueue.main.async {
            guard let bytes = data, bytes.count <= 25 * 1024 * 1024 else { result(nil); return }
            result(["bytes": FlutterStandardTypedData(bytes: bytes), "name": "clipboard.png"])
          }
        }
      } else {
        result(nil)
      }
    }
  }
}

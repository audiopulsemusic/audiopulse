import Flutter
import UIKit
import MediaPlayer
import UniformTypeIdentifiers

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, UIDocumentPickerDelegate {
  private var savedBrightness: CGFloat? = nil
  private var pendingPickCsvResult: FlutterResult? = nil
  private let maxCsvBytes = 2 * 1024 * 1024

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    if let controller = window?.rootViewController as? FlutterViewController {
      let appleMusicChannel = FlutterMethodChannel(name: "com.audiopulse/apple_music",
                                                binaryMessenger: controller.binaryMessenger)
      
      appleMusicChannel.setMethodCallHandler({
        [weak self] (call: FlutterMethodCall, result: @escaping FlutterResult) -> Void in
        if call.method == "getLocalReleases" {
          self?.fetchLocalMusic(result: result)
        } else {
          result(FlutterMethodNotImplemented)
        }
      })

      let scraperChannel = FlutterMethodChannel(name: "com.audiopulse/media_scraper",
                                                binaryMessenger: controller.binaryMessenger)
      scraperChannel.setMethodCallHandler({
        [weak self] (call: FlutterMethodCall, result: @escaping FlutterResult) -> Void in
        if call.method == "setMaxBrightness" {
          DispatchQueue.main.async {
            if self?.savedBrightness == nil {
              self?.savedBrightness = UIScreen.main.brightness
            }
            UIScreen.main.brightness = 1.0
            result(true)
          }
        } else if call.method == "resetBrightness" {
          DispatchQueue.main.async {
            if let prev = self?.savedBrightness {
              UIScreen.main.brightness = prev
              self?.savedBrightness = nil
            }
            result(true)
          }
        } else {
          result(FlutterMethodNotImplemented)
        }
      })

      let csvChannel = FlutterMethodChannel(name: "com.audiopulse/library_csv",
                                            binaryMessenger: controller.binaryMessenger)
      csvChannel.setMethodCallHandler({
        [weak self] (call: FlutterMethodCall, result: @escaping FlutterResult) -> Void in
        guard let self = self else { return }
        if call.method == "exportCsv" {
          let args = call.arguments as? [String: Any]
          let rawName = (args?["filename"] as? String) ?? "audiopulse_library.csv"
          let safeName = URL(fileURLWithPath: rawName).lastPathComponent
          let content = (args?["content"] as? String) ?? ""
          self.exportCsvFile(filename: safeName, content: content, controller: controller, result: result)
        } else if call.method == "pickCsv" {
          self.pickCsvFile(controller: controller, result: result)
        } else {
          result(FlutterMethodNotImplemented)
        }
      })
    }
    
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private func exportCsvFile(filename: String, content: String, controller: FlutterViewController, result: @escaping FlutterResult) {
    let tempUrl = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
    do {
      try content.write(to: tempUrl, atomically: true, encoding: .utf8)
      DispatchQueue.main.async {
        let activity = UIActivityViewController(activityItems: [tempUrl], applicationActivities: nil)
        if let popover = activity.popoverPresentationController {
          popover.sourceView = controller.view
          popover.sourceRect = CGRect(x: controller.view.bounds.midX, y: controller.view.bounds.midY, width: 1, height: 1)
          popover.permittedArrowDirections = []
        }
        activity.completionWithItemsHandler = { _, completed, _, _ in
          result(completed)
        }
        controller.present(activity, animated: true)
      }
    } catch {
      result(FlutterError(code: "CSV_EXPORT_ERROR", message: error.localizedDescription, details: nil))
    }
  }

  private func pickCsvFile(controller: FlutterViewController, result: @escaping FlutterResult) {
    if pendingPickCsvResult != nil {
      result(FlutterError(code: "BUSY", message: "Un sélecteur est déjà ouvert", details: nil))
      return
    }
    pendingPickCsvResult = result
    DispatchQueue.main.async {
      let picker: UIDocumentPickerViewController
      if #available(iOS 14.0, *) {
        picker = UIDocumentPickerViewController(forOpeningContentTypes: [.commaSeparatedText, .plainText], asCopy: true)
      } else {
        picker = UIDocumentPickerViewController(documentTypes: ["public.comma-separated-values-text", "public.plain-text"], in: .import)
      }
      picker.delegate = self
      picker.allowsMultipleSelection = false
      controller.present(picker, animated: true)
    }
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let callback = pendingPickCsvResult else { return }
    pendingPickCsvResult = nil
    guard let url = urls.first else {
      callback(nil)
      return
    }
    let hasAccess = url.startAccessingSecurityScopedResource()
    defer {
      if hasAccess { url.stopAccessingSecurityScopedResource() }
    }
    do {
      let data = try Data(contentsOf: url)
      if data.count > maxCsvBytes {
        callback(FlutterError(code: "CSV_TOO_LARGE", message: "Fichier CSV supérieur à 2 Mo.", details: nil))
        return
      }
      callback(String(data: data, encoding: .utf8))
    } catch {
      callback(FlutterError(code: "CSV_PICK_ERROR", message: error.localizedDescription, details: nil))
    }
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    pendingPickCsvResult?(nil)
    pendingPickCsvResult = nil
  }

  private func fetchLocalMusic(result: @escaping FlutterResult) {
    if #available(iOS 9.3, *) {
      MPMediaLibrary.requestAuthorization { status in
        if status == .authorized {
          let query = MPMediaQuery.songs()
          var releases = Set<String>()
          
          if let items = query.items {
            for item in items {
              let title = item.title ?? ""
              let artist = item.albumArtist ?? item.artist ?? "Unknown Artist"
              let album = item.albumTitle ?? "Single"
              let duration = Int(item.playbackDuration)
              
              if !title.isEmpty && !artist.isEmpty && duration > 0 {
                releases.insert("\(title)|||\(artist)|||\(album)|||\(duration)")
              }
            }
          }
          result(Array(releases))
        } else {
          result(FlutterError(code: "PERMISSION_DENIED",
                            message: "Accès à Apple Music refusé",
                            details: nil))
        }
      }
    } else {
      result(FlutterError(code: "UNSUPPORTED_IOS_VERSION",
                        message: "iOS 9.3 ou supérieur requis",
                        details: nil))
    }
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }
}

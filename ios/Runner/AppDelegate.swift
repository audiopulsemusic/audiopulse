import Flutter
import UIKit
import MediaPlayer
import UniformTypeIdentifiers
#if canImport(AppIntents)
import AppIntents
#endif

@MainActor
final class IosShortcutBridge {
  static let shared = IosShortcutBridge()
  private var channel: FlutterMethodChannel?
  private var pendingAction: String?

  func attach(channel: FlutterMethodChannel) {
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return }
      if call.method == "consumePendingShortcutAction" {
        let action = self.pendingAction
        self.pendingAction = nil
        result(action)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
  }

  func dispatch(action: String) {
    if let channel = channel {
      channel.invokeMethod("onShortcutAction", arguments: action)
    } else {
      pendingAction = action
    }
  }
}

#if canImport(AppIntents)
@available(iOS 16.0, *)
struct ResumeAudioPulseIntent: AppIntent {
  static var title: LocalizedStringResource = "Reprendre la lecture"
  static var description = IntentDescription("Reprend la lecture de votre musique sur AudioPulse.")
  static var openAppWhenRun: Bool = true

  @MainActor
  func perform() async throws -> some IntentResult {
    IosShortcutBridge.shared.dispatch(action: "resume")
    return .result()
  }
}

@available(iOS 16.0, *)
struct PlayFavoritesAudioPulseIntent: AppIntent {
  static var title: LocalizedStringResource = "Lire mes favoris"
  static var description = IntentDescription("Lance vos morceaux favoris en aléatoire sur AudioPulse.")
  static var openAppWhenRun: Bool = true

  @MainActor
  func perform() async throws -> some IntentResult {
    IosShortcutBridge.shared.dispatch(action: "play_favorites")
    return .result()
  }
}

@available(iOS 16.0, *)
struct ShuffleLibraryAudioPulseIntent: AppIntent {
  static var title: LocalizedStringResource = "Lecture aléatoire"
  static var description = IntentDescription("Mélange et lance toute votre bibliothèque AudioPulse.")
  static var openAppWhenRun: Bool = true

  @MainActor
  func perform() async throws -> some IntentResult {
    IosShortcutBridge.shared.dispatch(action: "shuffle_library")
    return .result()
  }
}

@available(iOS 16.0, *)
struct AudioPulseAppShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: ResumeAudioPulseIntent(),
      phrases: [
        "Reprends la musique sur \(.applicationName)",
        "Lance \(.applicationName)"
      ],
      shortTitle: "Reprendre",
      systemImageName: "play.fill"
    )
    AppShortcut(
      intent: PlayFavoritesAudioPulseIntent(),
      phrases: [
        "Joue mes favoris sur \(.applicationName)",
        "Mets mes favoris sur \(.applicationName)"
      ],
      shortTitle: "Favoris",
      systemImageName: "heart.fill"
    )
    AppShortcut(
      intent: ShuffleLibraryAudioPulseIntent(),
      phrases: [
        "Lecture aléatoire sur \(.applicationName)",
        "Mélange ma musique sur \(.applicationName)"
      ],
      shortTitle: "Aléatoire",
      systemImageName: "shuffle"
    )
  }
}
#endif

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, UIDocumentPickerDelegate {
  private var savedBrightness: CGFloat? = nil
  private var pendingPickCsvResult: FlutterResult? = nil
  private var channelsConfigured = false
  private let maxCsvBytes = 2 * 1024 * 1024

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    if let controller = window?.rootViewController as? FlutterViewController {
      configureChannels(messenger: controller.binaryMessenger)
    }

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private func activeViewController() -> UIViewController? {
    if let root = window?.rootViewController {
      return root
    }
    return UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }
      .first { $0.isKeyWindow }?
      .rootViewController
  }

  private func configureChannels(messenger: FlutterBinaryMessenger) {
    guard !channelsConfigured else { return }
    channelsConfigured = true

    let shortcutChannel = FlutterMethodChannel(
      name: "com.audiopulse/ios_shortcuts",
      binaryMessenger: messenger
    )
    Task { @MainActor in
      IosShortcutBridge.shared.attach(channel: shortcutChannel)
    }

    let appleMusicChannel = FlutterMethodChannel(
      name: "com.audiopulse/apple_music",
      binaryMessenger: messenger
    )
    appleMusicChannel.setMethodCallHandler { [weak self] (call: FlutterMethodCall, result: @escaping FlutterResult) -> Void in
      if call.method == "getLocalReleases" {
        self?.fetchLocalMusic(result: result)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }

    let scraperChannel = FlutterMethodChannel(
      name: "com.audiopulse/media_scraper",
      binaryMessenger: messenger
    )
    scraperChannel.setMethodCallHandler { [weak self] (call: FlutterMethodCall, result: @escaping FlutterResult) -> Void in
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
    }

    let csvChannel = FlutterMethodChannel(
      name: "com.audiopulse/library_csv",
      binaryMessenger: messenger
    )
    csvChannel.setMethodCallHandler { [weak self] (call: FlutterMethodCall, result: @escaping FlutterResult) -> Void in
      guard let self = self else { return }
      guard let controller = self.activeViewController() else {
        result(FlutterError(code: "NO_VIEW_CONTROLLER", message: "Interface iOS indisponible.", details: nil))
        return
      }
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
    }
  }

  private func exportCsvFile(filename: String, content: String, controller: UIViewController, result: @escaping FlutterResult) {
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

  private func pickCsvFile(controller: UIViewController, result: @escaping FlutterResult) {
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
    configureChannels(messenger: engineBridge.applicationRegistrar.messenger())
  }
}

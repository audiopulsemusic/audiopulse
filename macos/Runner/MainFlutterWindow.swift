import Cocoa
import FlutterMacOS
import iTunesLibrary
import UniformTypeIdentifiers

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    // Configuration du MethodChannel pour communiquer avec Flutter
    let channel = FlutterMethodChannel(name: "com.audiopulse/apple_music", binaryMessenger: flutterViewController.engine.binaryMessenger)
    channel.setMethodCallHandler { (call: FlutterMethodCall, result: @escaping FlutterResult) in
        if call.method == "getArtists" {
            self.fetchAppleMusicArtists(result: result)
        } else {
            result(FlutterMethodNotImplemented)
        }
    }

    let csvChannel = FlutterMethodChannel(name: "com.audiopulse/library_csv", binaryMessenger: flutterViewController.engine.binaryMessenger)
    csvChannel.setMethodCallHandler { (call: FlutterMethodCall, result: @escaping FlutterResult) in
        if call.method == "exportCsv" {
            let args = call.arguments as? [String: Any]
            let rawName = (args?["filename"] as? String) ?? "audiopulse_library.csv"
            let safeName = URL(fileURLWithPath: rawName).lastPathComponent
            let content = (args?["content"] as? String) ?? ""
            DispatchQueue.main.async {
                let panel = NSSavePanel()
                panel.nameFieldStringValue = safeName
                if #available(macOS 11.0, *) {
                    panel.allowedContentTypes = [.commaSeparatedText]
                }
                if panel.runModal() == .OK, let url = panel.url {
                    do {
                        try content.write(to: url, atomically: true, encoding: .utf8)
                        result(true)
                    } catch {
                        result(FlutterError(code: "CSV_EXPORT_ERROR", message: error.localizedDescription, details: nil))
                    }
                } else {
                    result(false)
                }
            }
        } else if call.method == "pickCsv" {
            DispatchQueue.main.async {
                let panel = NSOpenPanel()
                panel.allowsMultipleSelection = false
                panel.canChooseDirectories = false
                if #available(macOS 11.0, *) {
                    panel.allowedContentTypes = [.commaSeparatedText, .plainText]
                }
                if panel.runModal() == .OK, let url = panel.url {
                    do {
                        let data = try Data(contentsOf: url)
                        if data.count > 2 * 1024 * 1024 {
                            result(FlutterError(code: "CSV_TOO_LARGE", message: "Fichier CSV supérieur à 2 Mo.", details: nil))
                            return
                        }
                        result(String(data: data, encoding: .utf8))
                    } catch {
                        result(FlutterError(code: "CSV_PICK_ERROR", message: error.localizedDescription, details: nil))
                    }
                } else {
                    result(nil)
                }
            }
        } else {
            result(FlutterMethodNotImplemented)
        }
    }

    super.awakeFromNib()
  }

  // Fonction native pour lire la bibliothèque Apple Music / iTunes
  func fetchAppleMusicArtists(result: @escaping FlutterResult) {
      do {
          let library = try ITLibrary(apiVersion: "1.0")
          let items = library.allMediaItems
          
          var artistSet = Set<String>()
          
          for item in items {
              if item.mediaKind == .kindSong, let artistName = item.artist?.name, !artistName.isEmpty {
                  artistSet.insert(artistName)
              }
          }
          
          // Renvoie la liste des artistes uniques à Flutter
          result(Array(artistSet))
      } catch {
          result(FlutterError(code: "LIBRARY_ERROR", message: error.localizedDescription, details: nil))
      }
  }
}

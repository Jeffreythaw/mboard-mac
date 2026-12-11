import AppKit
import CoreText
import InputMethodKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var server: IMKServer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let fontURL = Bundle.main.url(forResource: "MasterpieceYayChanZin", withExtension: "ttf") {
            CTFontManagerRegisterFontsForURL(fontURL as CFURL, .process, nil)
        }
        let connectionName = Bundle.main.object(forInfoDictionaryKey: "InputMethodConnectionName") as? String
            ?? "MBoard_1_Connection"
        // Re-enable input sources macOS may have dropped while the in-app updater swapped the bundle.
        PostUpdateRegistrar.runIfPending()
        server = IMKServer(name: connectionName, bundleIdentifier: Bundle.main.bundleIdentifier)
        Task { @MainActor in
            StatusBarController.shared.start()
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()

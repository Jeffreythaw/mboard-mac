import AppKit
import CoreText
import InputMethodKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var server: IMKServer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Typing data stays readable only by this user (older builds wrote some files 0644).
        let support = PrivateFiles.supportDirectory
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: NSNumber(value: PrivateFiles.directoryMode)])
        PrivateFiles.lockDown(directory: support)
        if let fontURL = Bundle.main.url(forResource: "MasterpieceYayChanZin", withExtension: "ttf") {
            CTFontManagerRegisterFontsForURL(fontURL as CFURL, .process, nil)
        }
        let connectionName = Bundle.main.object(forInfoDictionaryKey: "InputMethodConnectionName") as? String
            ?? "MBoard_1_Connection"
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

import AppKit
import CryptoKit
import Foundation

struct ReleaseInfo: Equatable {
    let version: String
    let tagName: String
    let releaseNotes: String
    let htmlURL: URL
    let zipAssetURL: URL?
    let sha256AssetURL: URL?
    /// Ed25519 signature of the zip (`*.zip.sig`). Required once Info.plist has `MBoardUpdatePublicKey`.
    var signatureAssetURL: URL? = nil

    var canAutoInstall: Bool {
        guard zipAssetURL != nil, sha256AssetURL != nil else { return false }
        if UpdateSignature.configuredPublicKey() != nil { return signatureAssetURL != nil }
        return true
    }
}

@MainActor
final class UpdateChecker {
    static let shared = UpdateChecker()

    static let repoSlug = "Jeffreythaw/mboard-mac"
    private static let latestReleaseAPI = URL(string: "https://api.github.com/repos/\(repoSlug)/releases/latest")!
    private static let autoCheckPrefKey = "autoUpdateChecksEnabled"
    private static let lastNotifiedVersionKey = "lastNotifiedUpdateVersion"

    private(set) var availableUpdate: ReleaseInfo?
    private(set) var isChecking = false
    private(set) var isInstalling = false

    var onStateChanged: (() -> Void)?

    private var periodicTimer: Timer?
    private var initialTask: Task<Void, Never>?
    private var hasCheckedAtLaunch = false

    var autoCheckEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: Self.autoCheckPrefKey) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: Self.autoCheckPrefKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.autoCheckPrefKey)
            if newValue {
                startPeriodicChecks()
            } else {
                stopPeriodicChecks()
            }
            onStateChanged?()
        }
    }

    var currentVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.5.3"
    }

    private init() {}

    func startPeriodicChecks() {
        guard autoCheckEnabled else {
            stopPeriodicChecks()
            return
        }

        // Check at most once at launch (after a quiet 15s delay)
        if !hasCheckedAtLaunch && initialTask == nil {
            initialTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard let self, !Task.isCancelled, self.autoCheckEnabled else { return }
                self.hasCheckedAtLaunch = true
                self.checkForUpdates(userInitiated: false)
            }
        }

        // Re-check at most once every 24 hours
        if periodicTimer == nil {
            periodicTimer = Timer.scheduledTimer(withTimeInterval: 86_400, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.autoCheckEnabled else { return }
                    self.checkForUpdates(userInitiated: false)
                }
            }
            if let periodicTimer {
                RunLoop.main.add(periodicTimer, forMode: .common)
            }
        }
    }

    func stopPeriodicChecks() {
        initialTask?.cancel()
        initialTask = nil
        periodicTimer?.invalidate()
        periodicTimer = nil
    }

    func checkForUpdates(userInitiated: Bool) {
        guard !isChecking, !isInstalling else { return }
        isChecking = true
        onStateChanged?()

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.isChecking = false
                self.onStateChanged?()
            }

            let result = await Self.fetchLatestRelease()
            switch result {
            case .success(let release):
                if Self.isVersion(release.version, newerThan: self.currentVersion) {
                    self.availableUpdate = release
                    self.onStateChanged?()
                    if userInitiated {
                        self.promptAndInstall(release)
                    } else {
                        self.notifyUpdateAvailableIfNeeded(release)
                    }
                } else {
                    self.availableUpdate = nil
                    self.onStateChanged?()
                    if userInitiated {
                        self.showInfoAlert(
                            title: "MBoard is Up to Date",
                            message: "You are already running the latest version (v\(self.currentVersion))."
                        )
                    }
                }
            case .failure(let message):
                if userInitiated {
                    self.showInfoAlert(
                        title: "Update Check Failed",
                        message: message
                    )
                }
            }
        }
    }

    func promptAndInstall(_ release: ReleaseInfo? = nil) {
        guard let target = release ?? availableUpdate else {
            checkForUpdates(userInitiated: true)
            return
        }
        guard !isInstalling else { return }

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "MBoard v\(target.version) is Available"
        let notesPreview = target.releaseNotes
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix(500)
        var body = "Current version: v\(currentVersion)\nNew version: v\(target.version)"
        if !target.canAutoInstall {
            body += "\n\nNote: This release does not include a verified SHA-256 checksum asset, so automatic installation is disabled."
        }
        if !notesPreview.isEmpty {
            body += "\n\nWhat's new:\n\(notesPreview)"
        }
        alert.informativeText = body

        if target.canAutoInstall {
            alert.addButton(withTitle: "Download & Install")
            alert.addButton(withTitle: "Open on GitHub")
            alert.addButton(withTitle: "Later")
        } else {
            alert.addButton(withTitle: "Open on GitHub")
            alert.addButton(withTitle: "Later")
        }

        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()

        if target.canAutoInstall {
            if response == .alertFirstButtonReturn {
                downloadAndInstall(target)
            } else if response == .alertSecondButtonReturn {
                NSWorkspace.shared.open(target.htmlURL)
            }
        } else {
            if response == .alertFirstButtonReturn {
                NSWorkspace.shared.open(target.htmlURL)
            }
        }
    }

    private func downloadAndInstall(_ release: ReleaseInfo) {
        guard release.canAutoInstall,
              let zipURL = release.zipAssetURL, let shaURL = release.sha256AssetURL else {
            NSWorkspace.shared.open(release.htmlURL)
            return
        }
        isInstalling = true
        onStateChanged?()

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await Self.performVerifiedDownloadAndInstall(
                    version: release.version,
                    zipURL: zipURL,
                    sha256URL: shaURL,
                    signatureURL: release.signatureAssetURL
                )
            } catch {
                self.isInstalling = false
                self.onStateChanged?()
                self.showInfoAlert(
                    title: "Update Installation Failed",
                    message: "\(error.localizedDescription)\n\nYour current MBoard installation was not modified."
                )
            }
        }
    }

    // MARK: - SemVer & URL Validation

    static func isVersion(_ candidate: String, newerThan current: String) -> Bool {
        let a = parseVersion(candidate)
        let b = parseVersion(current)
        let count = max(a.count, b.count)
        for i in 0..<count {
            let va = i < a.count ? a[i] : 0
            let vb = i < b.count ? b[i] : 0
            if va != vb { return va > vb }
        }
        return false
    }

    private static func parseVersion(_ raw: String) -> [Int] {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^[vV]", with: "", options: .regularExpression)
            .split(separator: "-").first.map(String.init) ?? raw
        return cleaned.split(separator: ".").map { Int($0) ?? 0 }
    }

    /// Only allow HTTPS downloads from this repository's GitHub Releases.
    static func isAllowedReleaseDownloadURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased() else { return false }
        if host == "github.com" {
            return url.path.lowercased().hasPrefix("/\(repoSlug.lowercased())/releases/download/")
        }
        return false
    }

    static func parseExpectedSHA256(from text: String) -> String? {
        let token = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
            .first
            .map(String.init)?
            .lowercased()
        guard let hex = token, hex.count == 64,
              hex.allSatisfy({ ("0"..."9").contains($0) || ("a"..."f").contains($0) }) else {
            return nil
        }
        return hex
    }

    static func sha256Hex(of fileURL: URL) throws -> String {
        let data = try Data(contentsOf: fileURL, options: .mappedIfSafe)
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - GitHub Releases API (Read-Only, No User Text Sent)

    private enum FetchResult {
        case success(ReleaseInfo)
        case failure(String)
    }

    private static func fetchLatestRelease() async -> FetchResult {
        var req = URLRequest(url: latestReleaseAPI, timeoutInterval: 10)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("MBoard-macOS", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            if let http = response as? HTTPURLResponse, http.statusCode == 404 {
                return .failure("No GitHub Releases published yet on \(repoSlug).")
            }
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return .failure("GitHub API returned HTTP \(http.statusCode).")
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tagName = json["tag_name"] as? String,
                  let htmlStr = json["html_url"] as? String,
                  let htmlURL = URL(string: htmlStr),
                  htmlURL.scheme?.lowercased() == "https" else {
                return .failure("Unexpected response format from GitHub Releases API.")
            }

            let version = tagName
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "^[vV]", with: "", options: .regularExpression)
            let notes = (json["body"] as? String) ?? ""

            var zipAssetURL: URL?
            var sha256AssetURL: URL?
            var signatureAssetURL: URL?
            if let assets = json["assets"] as? [[String: Any]] {
                for asset in assets {
                    guard let name = asset["name"] as? String,
                          let dl = asset["browser_download_url"] as? String,
                          let url = URL(string: dl),
                          isAllowedReleaseDownloadURL(url) else { continue }
                    let lower = name.lowercased()
                    if lower.hasSuffix(".zip.sig") && signatureAssetURL == nil {
                        signatureAssetURL = url
                    } else if lower.hasSuffix(".zip") && zipAssetURL == nil {
                        zipAssetURL = url
                    } else if (lower.hasSuffix(".sha256") || lower.hasSuffix(".sha256.txt")) && sha256AssetURL == nil {
                        sha256AssetURL = url
                    }
                }
            }

            return .success(ReleaseInfo(
                version: version,
                tagName: tagName,
                releaseNotes: notes,
                htmlURL: htmlURL,
                zipAssetURL: zipAssetURL,
                sha256AssetURL: sha256AssetURL,
                signatureAssetURL: signatureAssetURL
            ))
        } catch {
            return .failure("Could not reach GitHub: \(error.localizedDescription)")
        }
    }

    // MARK: - Verified Download, Backup, Install & Rollback

    private static func performVerifiedDownloadAndInstall(
        version: String,
        zipURL: URL,
        sha256URL: URL,
        signatureURL: URL?
    ) async throws {
        guard isAllowedReleaseDownloadURL(zipURL), isAllowedReleaseDownloadURL(sha256URL) else {
            throw NSError(domain: "MBoardUpdater", code: 10, userInfo: [
                NSLocalizedDescriptionKey: "Blocked download: URL is not an HTTPS release asset from \(repoSlug)."
            ])
        }

        // 1. Fetch published SHA-256 checksum
        var shaReq = URLRequest(url: sha256URL, timeoutInterval: 15)
        shaReq.setValue("MBoard-macOS", forHTTPHeaderField: "User-Agent")
        let (shaData, shaResp) = try await URLSession.shared.data(for: shaReq)
        if let http = shaResp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw NSError(domain: "MBoardUpdater", code: http.statusCode, userInfo: [
                NSLocalizedDescriptionKey: "Failed to fetch SHA-256 checksum (HTTP \(http.statusCode))."
            ])
        }
        guard let shaText = String(data: shaData, encoding: .utf8),
              let expectedSHA = parseExpectedSHA256(from: shaText) else {
            throw NSError(domain: "MBoardUpdater", code: 11, userInfo: [
                NSLocalizedDescriptionKey: "Published SHA-256 checksum file is invalid."
            ])
        }

        // 2. Download zip over HTTPS
        var zipReq = URLRequest(url: zipURL, timeoutInterval: 60)
        zipReq.setValue("MBoard-macOS", forHTTPHeaderField: "User-Agent")
        let (tempDownloadURL, zipResp) = try await URLSession.shared.download(for: zipReq)
        if let http = zipResp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw NSError(domain: "MBoardUpdater", code: http.statusCode, userInfo: [
                NSLocalizedDescriptionKey: "Download failed with HTTP \(http.statusCode)."
            ])
        }

        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mboard-update-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        let localZip = workDir.appendingPathComponent("MBoard.zip")
        try FileManager.default.moveItem(at: tempDownloadURL, to: localZip)

        // 3. Verify SHA-256 before touching anything
        let actualSHA = try sha256Hex(of: localZip)
        guard actualSHA == expectedSHA else {
            try? FileManager.default.removeItem(at: workDir)
            throw NSError(domain: "MBoardUpdater", code: 12, userInfo: [
                NSLocalizedDescriptionKey: "SHA-256 checksum mismatch! Expected \(expectedSHA.prefix(12))… but got \(actualSHA.prefix(12))…. Installation aborted."
            ])
        }

        // 3b. Verify the owner's Ed25519 signature (when a public key ships in Info.plist).
        //     The checksum above lives in the same release, so it cannot prove who built the zip.
        if let publicKey = UpdateSignature.configuredPublicKey() {
            guard let signatureURL, isAllowedReleaseDownloadURL(signatureURL) else {
                try? FileManager.default.removeItem(at: workDir)
                throw NSError(domain: "MBoardUpdater", code: 14, userInfo: [
                    NSLocalizedDescriptionKey: "This release has no update signature (.sig), so it was not installed."
                ])
            }
            var sigReq = URLRequest(url: signatureURL, timeoutInterval: 15)
            sigReq.setValue("MBoard-macOS", forHTTPHeaderField: "User-Agent")
            let (sigData, sigResp) = try await URLSession.shared.data(for: sigReq)
            if let http = sigResp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                try? FileManager.default.removeItem(at: workDir)
                throw NSError(domain: "MBoardUpdater", code: http.statusCode, userInfo: [
                    NSLocalizedDescriptionKey: "Failed to fetch the update signature (HTTP \(http.statusCode))."
                ])
            }
            let zipData = try Data(contentsOf: localZip, options: .mappedIfSafe)
            guard let sigText = String(data: sigData, encoding: .utf8),
                  let signature = UpdateSignature.parseSignature(from: sigText),
                  UpdateSignature.isValid(signature: signature, for: zipData, publicKey: publicKey) else {
                try? FileManager.default.removeItem(at: workDir)
                throw NSError(domain: "MBoardUpdater", code: 15, userInfo: [
                    NSLocalizedDescriptionKey: "Update signature is invalid. Installation aborted."
                ])
            }
        }

        // 4. Extract verified archive
        let extractDir = workDir.appendingPathComponent("extracted", isDirectory: true)
        try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)

        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-xk", localZip.path, extractDir.path]
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else {
            try? FileManager.default.removeItem(at: workDir)
            throw NSError(domain: "MBoardUpdater", code: Int(ditto.terminationStatus), userInfo: [
                NSLocalizedDescriptionKey: "Failed to unzip the verified update archive."
            ])
        }

        guard let newAppURL = findMBoardApp(in: extractDir) else {
            try? FileManager.default.removeItem(at: workDir)
            throw NSError(domain: "MBoardUpdater", code: 13, userInfo: [
                NSLocalizedDescriptionKey: "MBoard.app was not found inside the downloaded archive."
            ])
        }

        // 5. Detached installer: backup current app -> replace -> restart -> verify running -> rollback on failure
        let destApp = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Input Methods/MBoard.app")
        let backupApp = workDir.appendingPathComponent("MBoard.app.backup")
        let oldPID = ProcessInfo.processInfo.processIdentifier
        let safeVersion = version.replacingOccurrences(of: "\"", with: "")

        let script = """
        set -u
        DEST="\(destApp.path)"
        NEW_APP="\(newAppURL.path)"
        BACKUP="\(backupApp.path)"
        WORKDIR="\(workDir.path)"
        OLD_PID=\(oldPID)

        sleep 0.4
        mkdir -p "$(dirname "$DEST")"

        # Backup current working MBoard.app
        if [ -d "$DEST" ]; then
            cp -R "$DEST" "$BACKUP" || exit 1
        fi

        restore_backup() {
            if [ -d "$BACKUP" ]; then
                rm -rf "$DEST"
                cp -R "$BACKUP" "$DEST"
                codesign --force --deep --sign - "$DEST" 2>/dev/null || true
                open -g "$DEST" 2>/dev/null || true
            fi
            rm -rf "$WORKDIR"
            osascript -e 'display dialog "MBoard v\(safeVersion) failed to launch, so your previous version was restored automatically." with title "MBoard Update Rolled Back" buttons {"OK"} default button 1' 2>/dev/null || true
        }

        # Replace with verified new version
        rm -rf "$DEST"
        if ! cp -R "$NEW_APP" "$DEST"; then
            restore_backup
            exit 1
        fi
        xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true
        codesign --force --deep --sign - "$DEST" 2>/dev/null || true

        # Terminate old process and start new version
        kill -TERM "$OLD_PID" 2>/dev/null || true
        sleep 0.6
        open -g "$DEST" 2>/dev/null || true

        # Verify new process is actually running (up to 5 seconds)
        STARTED=0
        for i in 1 2 3 4 5 6 7 8 9 10; do
            NEW_PID=$(pgrep -f "$DEST/Contents/MacOS/MBoard" | grep -v "^${OLD_PID}$" | head -n 1 || true)
            if [ -n "$NEW_PID" ]; then
                STARTED=1
                break
            fi
            sleep 0.5
        done

        if [ "$STARTED" -eq 1 ]; then
            rm -rf "$WORKDIR"
            osascript -e 'display notification "MBoard v\(safeVersion) is now installed and running." with title "MBoard Updated"' 2>/dev/null || true
        else
            restore_backup
            exit 1
        fi
        """

        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/zsh")
        helper.arguments = ["-c", script]
        try helper.run()
    }

    private static func findMBoardApp(in dir: URL) -> URL? {
        let direct = dir.appendingPathComponent("MBoard.app")
        if FileManager.default.fileExists(atPath: direct.appendingPathComponent("Contents/MacOS/MBoard").path) {
            return direct
        }
        if let enumerator = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) {
            for case let url as URL in enumerator {
                if url.lastPathComponent == "MBoard.app",
                   FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/MacOS/MBoard").path) {
                    return url
                }
            }
        }
        return nil
    }

    private func notifyUpdateAvailableIfNeeded(_ release: ReleaseInfo) {
        let lastNotified = UserDefaults.standard.string(forKey: Self.lastNotifiedVersionKey)
        guard lastNotified != release.version else { return }
        UserDefaults.standard.set(release.version, forKey: Self.lastNotifiedVersionKey)

        let safeVersion = release.version.replacingOccurrences(of: "\"", with: "")
        let script = "display notification \"MBoard v\(safeVersion) is available. Open the MBoard menu to Download & Install.\" with title \"MBoard Update Available\""
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", script]
        try? proc.run()
    }

    private func showInfoAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}

import AppKit
import SwiftUI

@MainActor
final class KeyboardSettings {
    static let shared = KeyboardSettings()
    private var window: NSWindow?

    func show(ai: Bool = false) {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 740, height: 490),
                             styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "MBoard Settings"
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        guard let window else { return }
        if !window.isVisible || ai {
            window.contentViewController = NSHostingController(rootView: SettingsView(page: ai ? 4 : 0))
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}

@MainActor
private struct SettingsView: View {
    @State var page: Int
    @AppStorage("wordSuggestionsEnabled") private var suggestions = true
    @AppStorage("mixedTyping") private var mixed = true
    @AppStorage("myCorrections") private var corrections = false
    @AppStorage("englishAutocorrectEnabled") private var english = true
    @AppStorage("engineeringDictionary") private var engineering = true
    @AppStorage("myDictionary") private var dictionary = TypingOptions.engineering
    @AppStorage("myShortcuts") private var shortcuts = ""
    @AppStorage("writingCommands") private var commands = false
    @AppStorage("appStyles") private var styles = false
    @AppStorage("excludedEditors") private var excluded = TypingOptions.terminals
    @AppStorage("noCorrection") private var noCorrection = "com.microsoft.VSCode"
    @AppStorage("mboardAnimationEnabled") private var animation = true
    @AppStorage("mboardIconColorEnabled") private var color = true
    @AppStorage("popupLayout") private var layout = "Horizontal"
    @AppStorage("popupSize") private var popupSize = "Compact"
    @AppStorage("popupPosition") private var position = "Auto"
    @AppStorage("popupHints") private var hints = true
    @AppStorage("popupSmart") private var smart = true
    @AppStorage("popupFade") private var fade = true
    @AppStorage("popupTheme") private var theme = "System"
    @State private var grammar = AutoGrammarController.shared.isEnabled
    @State private var learning = AIUserLearner.shared.isEnabled
    @State private var autoUpdate = UpdateChecker.shared.autoCheckEnabled
    private let pages = ["Typing", "Dictionary", "Text Shortcuts", "Writing", "AI Provider", "Privacy", "Appearance", "Diagnostics"]
    private let icons = ["keyboard", "book", "text.badge.plus", "pencil", "sparkles", "hand.raised", "paintpalette", "stethoscope"]

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                Text("MBoard").font(.title2.bold()).padding(.bottom, 12)
                ForEach(pages.indices, id: \.self) { i in
                    Button { page = i } label: {
                        Label(pages[i], systemImage: icons[i])
                            .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                            .background(page == i ? Color.accentColor.opacity(0.18) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 7))
                    }.buttonStyle(.plain)
                }
                Spacer()
                Text("v" + UpdateChecker.shared.currentVersion).foregroundStyle(.secondary)
            }.padding(18).frame(width: 188).background(.quaternary.opacity(0.5))
            Divider()
            VStack(alignment: .leading, spacing: 14) {
                Text(pages[page]).font(.title2.bold())
                Divider()
                details
                Spacer(minLength: 0)
            }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }.frame(width: 740, height: 490)
        .onDisappear { StatusBarController.shared.refreshMenu() }
    }

    private func editor(_ value: Binding<String>) -> some View {
        TextEditor(text: value).font(.system(.body, design: .monospaced))
            .padding(6).background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(.quaternary))
    }

    @ViewBuilder private var details: some View {
        switch page {
        case 0:
            Toggle("Word suggestions", isOn: $suggestions)
            Toggle("English autocorrect", isOn: $english)
            Toggle("Myanmar spelling suggestions", isOn: $corrections)
            Text("Choose a correction to apply it. Press Backspace immediately to restore the original.").foregroundStyle(.secondary)
            Toggle("Temporary English in Myanmar mode", isOn: $mixed)
            Text("Press ⌥⇧Space before an English term. Space or Return takes you back to Myanmar. ⇧Space still switches languages.").foregroundStyle(.secondary)
        case 1:
            Toggle("Engineering and personal dictionary", isOn: $engineering)
            Text("One trigger=term per line. Use English letters for triggers. Repeat a trigger to offer more terms. Changes save locally as you type.")
            editor($dictionary)
            Button("Add missing engineering terms") {
                let missing = TypingOptions.engineering.components(separatedBy: .newlines).filter { !dictionary.components(separatedBy: .newlines).contains($0) }
                if !missing.isEmpty { dictionary += "\n" + missing.joined(separator: "\n") }
            }
        case 2:
            Text("Type an English trigger of at least two letters, then choose its expansion. One entry per line, for example srpt=Service Report. Saved locally. Do not enter secrets.")
            editor($shortcuts)
        case 3:
            Toggle("Writing shortcuts", isOn: $commands)
            Text("⌃⌥T    Translate Myanmar ↔ English\n⌃⌥P    Professional English\n⌃⌥W    WhatsApp message\n⌃⌥E    English email body\n⌃⌥S    Shorten").lineSpacing(6)
            Text("Uses your AI provider and Rewrite permissions. Review the result before inserting. Host Probe moves from ⌃⌥P to ⌃⌥H while enabled.").foregroundStyle(.secondary)
            Toggle("Adapt Rewrite to the current app", isOn: $styles)
            Text("WhatsApp uses chat style, Thunderbird and Mail use English email, Word uses professional English. Excel offers engineering terms.").foregroundStyle(.secondary)
            Toggle("Auto Grammar in allowed apps", isOn: $grammar)
                .onChange(of: grammar) { _, value in AutoGrammarController.shared.setEnabled(value) }
        case 4:
            ProviderSettings()
        case 5:
            Text("No suggestions, learning or AI in these apps. Enter one bundle ID per line.")
            editor($excluded)
            Text("Disable English autocorrect in these apps")
            editor($noCorrection)
            Toggle("AI Personal Learning", isOn: $learning)
                .onChange(of: learning) { _, value in AIUserLearner.shared.isEnabled = value }
            Text("When enabled, frequent words may be sent to your AI provider. Secure Input always bypasses MBoard.").foregroundStyle(.secondary)
        case 6:
            Picker("Layout", selection: $layout) {
                ForEach(["Horizontal", "Vertical"], id: \.self) { Text($0) }
            }.pickerStyle(.segmented)
            Picker("Size", selection: $popupSize) {
                ForEach(["Compact", "Regular"], id: \.self) { Text($0) }
            }.pickerStyle(.segmented)
            Picker("Position", selection: $position) {
                ForEach(["Auto", "Above", "Below"], id: \.self) { Text($0) }
            }.pickerStyle(.segmented)
            Picker("Theme", selection: $theme) {
                ForEach(["System", "Light", "Dark"], id: \.self) { Text($0) }
            }.pickerStyle(.segmented)
            Toggle("Show shortcut hints", isOn: $hints)
            Toggle("Engineering suggestions", isOn: $engineering)
            Toggle("Smart positioning", isOn: $smart)
            Toggle("Smooth animation", isOn: $fade)
            Divider()
            Toggle("Animated menu icon", isOn: $animation)
            Toggle("Colour menu icon", isOn: $color)
        default:
            Text("Version " + UpdateChecker.shared.currentVersion + " · Build " + (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "–"))
            Text("Last input app").font(.headline)
            Text(AutoGrammarController.shared.lastBundleID).textSelection(.enabled)
            Text("Dictionary entries: \(TypingOptions.entries(dictionary).count)   ·   Shortcuts: \(TypingOptions.entries(shortcuts).count)")
            Toggle("Automatically check for updates", isOn: $autoUpdate)
                .onChange(of: autoUpdate) { _, value in UpdateChecker.shared.autoCheckEnabled = value }
            Button("Check for Updates…") { UpdateChecker.shared.checkForUpdates(userInitiated: true) }
        }
    }
}

@MainActor
private struct ProviderSettings: View {
    @State private var config = AISuggester.shared.loadConfig()
    @State private var newKey = ""
    @State private var status = ""

    var body: some View {
        Toggle("Enable cloud AI", isOn: $config.enabled)
        Picker("Provider", selection: $config.provider) {
            Text("Gemini").tag("gemini")
            Text("OpenAI compatible").tag("openai-compatible")
        }
        TextField("Model", text: $config.model)
        if config.provider == "openai-compatible" {
            TextField("Full HTTPS chat completions URL", text: $config.baseURL)
        }
        SecureField("New API key (leave blank to keep existing keys)", text: $newKey)
        Text("Enabling AI may send text to your provider. A new key replaces the current key set. Changing providers or endpoints requires a new key.").foregroundStyle(.secondary)
        Button("Save AI Settings") { save() }
        Text(status).foregroundStyle(.secondary)
    }

    private func save() {
        let service = AISuggester.shared
        let previous = service.loadConfig()
        var next = config
        let key = newKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if next.provider == "openai-compatible" {
            guard let url = URL(string: next.baseURL), url.host != nil, url.user == nil, url.password == nil,
                  url.scheme == "https" || (url.scheme == "http" && ["localhost","127.0.0.1","::1"].contains(url.host ?? "")) else {
                status = "Use HTTPS or a local loopback URL."
                return
            }
        }
        if next.provider != previous.provider || next.baseURL != previous.baseURL {
            guard !key.isEmpty else { status = "Enter a new key for this destination."; return }
        }
        if !key.isEmpty { next.apiKey = key; next.apiKeys = [] }
        guard !next.enabled || (next.hasAPIKey && !next.model.isEmpty) else {
            status = "Enter a model and API key first."
            return
        }
        service.cancelPending()
        service.saveConfig(next)
        guard let data = try? Data(contentsOf: service.configURL),
              let saved = try? JSONDecoder().decode(AIConfig.self, from: data),
              saved.enabled == next.enabled, saved.provider == next.provider, saved.model == next.model,
              saved.baseURL == next.baseURL, saved.resolvedAPIKeys == next.resolvedAPIKeys else {
            status = "Could not verify the saved settings."
            return
        }
        UserDefaults.standard.set(!next.enabled, forKey: "aiExplicitlyDisabled")
        config = next
        newKey = ""
        status = "Saved locally."
        StatusBarController.shared.refreshMenu()
    }
}

# MBoard for macOS

<img src="docs/images/mboard-icon.png" alt="MBoard icon" width="80" height="80">

A native macOS Burmese (Myanmar Unicode) and English input method (`InputMethodKit`). It uses the **Pyidaungsu MM** layout on a US QWERTY keyboard and offers live word suggestions and next-word predictions. Two offline tools need no API key:
- **Local Translate** (English ↔ Myanmar, ⌃⌥L) uses a 424 MB model.
- The **AI Writing panel** (⌃⌥R: Improve, Translate, Adjust Tone, Reply) runs Qwen 4B through a bundled llama.cpp helper, or a running Ollama.

<p>
  <a href="docs/images/01-burmese-suggestions.png"><img src="docs/images/01-burmese-suggestions.png" width="32%" alt="Burmese suggestion bar in TextEdit"></a> <a href="docs/images/02-english-suggestions.png"><img src="docs/images/02-english-suggestions.png" width="32%" alt="English suggestion bar in TextEdit"></a> <a href="docs/images/03-menu.png"><img src="docs/images/03-menu.png" width="32%" alt="MBoard menu with version and Local Models"></a>
  <br>
  <a href="docs/images/04-ai-writing-improve.png"><img src="docs/images/04-ai-writing-improve.png" width="32%" alt="AI Writing panel, Improve tab"></a> <a href="docs/images/05-ai-writing-result.png"><img src="docs/images/05-ai-writing-result.png" width="32%" alt="AI Writing result preview"></a> <a href="docs/images/06-local-translate.png"><img src="docs/images/06-local-translate.png" width="32%" alt="Local Translate preview"></a>
</p>

## Credits & Attribution

- **Original MBoard Core**: Built on top of the Burmese composition engine, completion engine, and dictionary infrastructure from **[MBoard](https://github.com/eimg/mboard)** by **Ei Maung ([@eimg](https://github.com/eimg))**, licensed under the MIT License.
- **Burmese Word List**: Derived from the ICU Burmese word-break dictionary (see `MBoard/Resources/BurmeseWords-LICENSE.txt`).
- **Burmese Word Frequencies**: `MBoard/Resources/BurmeseWordFreq.txt` derived from [myWord](https://github.com/ye-kyaw-thu/myWord) by Ye Kyaw Thu (MIT; see `BurmeseWordFreq-LICENSE.txt`).
- **Candidate Popup Font**: Masterpiece Yay Chan Zin (`MBoard/Resources/MasterpieceYayChanZin.ttf`).
- Translation and writing models, llama.cpp, SentencePiece and other components: see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## Install

1. Download the latest **MBoard-vX.Y.Z.zip** (or `.pkg`) from [Releases](https://github.com/Jeffreythaw/mboard-mac/releases/latest).
2. **Zip:** open it in Finder (or `ditto -x -k MBoard-vX.Y.Z.zip .`). Do not use the `unzip` command: it breaks the app's code signature.
3. **Pkg:** builds are ad-hoc signed and not notarized, so Gatekeeper blocks a normal double-click. Right-click the file → **Open** the first time.
4. Enable **MBoard** in **System Settings → Keyboard → Input Sources → Edit…** if it is not already active.

The first line of the MBoard menu shows the installed version, e.g. **MBoard 0.7.2 (29)**. Settings → Diagnostics shows it too. MBoard checks the latest GitHub release 15 seconds after launch and then once a day. You can turn this off with **Automatic Update Checks**. An update installs only when its `.sha256` checksum matches. If the new version fails to launch, the previous one is restored.

Requirements: macOS 14 or later. Local Translate runs on Apple silicon and Intel Macs. The bundled AI Writing engine (Qwen 4B) needs Apple silicon; Intel Macs can use Ollama instead.

## Features

### Typing
- **Pyidaungsu MM layout** on US QWERTY, with full Myanmar Unicode reordering and stacking (`BurmeseComposition`).
- **MM / EN modes**: switch with **⇧Space** or from the menu bar.
- **Suggestions**:
  - Burmese: conversational phrases, learned words and bigrams, and a 41k-word dictionary ranking (the ICU list with reviewed spelling corrections).
  - English: completions from macOS `NSSpellChecker`, typo and contraction fixes, built-in everyday and engineering vocabulary, and next-word continuations.
- **Arithmetic** (offline): type `12+7=` or `၁၂+၇=`. Pick the answer to replace the expression, or the full equation to append the result.
- **Suggestion bar**: a compact horizontal bar (or vertical, in Settings → Appearance). It stays below the line you are typing and moves above it only when there is no room.

### Local Translate (offline)
Select text (or place the caret in a line) and press **⌃⌥L**. Myanmar or mixed text becomes English; English becomes Myanmar.
- The model is MyanmarTranslator-210M-Pro, 424 MB, downloaded from **MBoard → Local Models** and checked by SHA-256 before use.
- It runs in a bundled universal helper process.
- Names, numbers and codes are checked, and a result that changes them is not offered.
- **Tab** inserts the preview and **Esc** cancels it.

### AI Writing panel (offline)
Select text and press **⌃⌥R**. A panel appears near the caret:

| Tab | Options |
|---|---|
| Improve | Check Grammar, Quick Improvement, Elevate, Expand, More Clarity, More Concise |
| Translate | Auto (English ↔ Myanmar), To English, To Myanmar (uses the Local Translate model) |
| Adjust Tone | Professional, Friendly, Casual, Polite, Confident |
| Reply | Positive, Neutral, Decline: a short reply to the selected message |

**Panel keys:** ←/→ switch tabs, **1–6** or ↑/↓ + Return choose, **Esc** closes. Clicks work too.

**Result preview:** **Tab** inserts the result, **Esc** cancels, and **←** goes back to the panel to try another option. The tag shows the engine, e.g. "Polite · Qwen".

**Engines** (in order; nothing is sent to a cloud service):
1. **Qwen 4B**: Qwen3-4B-Instruct-2507, Q4_K_M, 2.5 GB, Apple silicon only. Download it from the panel or from MBoard → Local Models. It is verified by SHA-256 and run by the bundled `mboard-local-rewriter` helper (llama.cpp) in a separate process, with a 120 s limit.
2. **Ollama**: used only if it is already running on `127.0.0.1:11434` with `qwen3:4b-instruct-2507-q4_K_M`.

**Checks:**
- Every option blocks a result that changes a number, amount, time, reference code or weekday.
- Check Grammar also blocks changed qualifiers (not, may, only…) and large length changes.
- Quick Improvement, More Clarity and More Concise list any word the writer never used ("⚠ Check: added …").
- Elevate, Expand and the tones may add wording; a changed negation is flagged.
- Replies may not invent numbers, times or days. Missing details appear as `[ ]` for you to fill in.

**Language:** Improve, Adjust Tone and Reply work on English text. For Myanmar text, use Translate.

**Local Grammar Check…** in the menu runs Check Grammar directly.

### Optional cloud AI (off until you add a key)
These features send text to a provider **only after you enter an API key** in Settings → AI Provider (Gemini, or an OpenAI-compatible endpoint). The key is stored in `~/Library/Application Support/MBoard/ai-config.json` (mode `0600`).
- **AI Smart Suggestions (✦)**: sends the current word prefix and the previous word to get completions. Text containing digits, `@`, `:`, `/` or `\` is never sent. Several Gemini keys can be listed in `apiKeys`; MBoard rotates to the next one on HTTP 429 / `RESOURCE_EXHAUSTED`.
- **Writing commands** (Settings → Writing, off by default): ⌃⌥T translate, ⌃⌥P professional English, ⌃⌥W WhatsApp, ⌃⌥E English email, ⌃⌥S shorten.
  - Before sending, digits, times and custom terms are masked.
  - Text is refused when it contains `@`, URLs, file paths, card numbers or secret-looking tokens, or when Secure Input is on.
  - Browsers ask for confirmation every session; other apps ask once.
- **Auto Grammar (opt-in, per app)**: after about 2 s without typing, MBoard sends the sentence at the caret (masked as above) for correction. **⌃⌥Z** undoes a fix.
  - On a free Gemini key, Google may use submitted text to improve its products. Check the provider's terms before allowing apps with confidential text.
- **AI Personal Learning (opt-in)**: periodically sends privacy-filtered frequent words to distil offline personal phrases.

### Settings (MBoard → MBoard Settings…)

| Page | What it controls |
|---|---|
| Typing | Myanmar spelling-slip suggestions (Backspace right after a pick undoes it). In MM mode, **⌥⇧Space** types one English term; Space or Return ends it. |
| Dictionary | Engineering terms (e.g. `chw` → CHWP, CHWS, CHWR); edit or remove entries. |
| Text Shortcuts | One `trigger=expansion` per line; shown as a suggestion after two letters, never expanded automatically. |
| Writing | The cloud writing commands above. Host Probe uses ⌃⌥H when they are on. |
| AI Provider | Provider, model and key for the optional cloud features. |
| Privacy | Bundle IDs for private typing (no suggestions or learning; terminals by default) and spelling exclusions. |
| Appearance | Horizontal / vertical bar, size, position (Auto / Above / Below), theme, hints. |
| Diagnostics | Version, last input app, dictionary counts, update checks. |

### Keyboard shortcuts

| Keys | Action |
|---|---|
| ⇧Space | Switch MM / EN |
| ⌥⇧Space | One English term while in MM mode (Settings → Typing) |
| Tab / ↑ ↓ + Return / Esc | Accept / choose / dismiss a suggestion |
| ⌃⌥R | AI Writing panel (the shortcut can be changed in `rewrite-config.json`) |
| ⌃⌥L | Local Translate |
| ⌃⌥Z | Undo an Auto Grammar fix |
| ⌃⌥T / P / W / E / S | Cloud writing commands (only when enabled) |

### Menu bar icon
The animated keyboard icon uses Myanmar-flag colours in MM mode and blue / cyan / violet in EN mode. A monochrome version is available via **Colorful Keyboard Icon**. The icon is dimmed when another input source is active. Animation stops after about 10 s idle and follows Reduce Motion. A ✦ badge shows while an AI request is running.

## Privacy

- **Stays on this Mac:** typing, suggestions, learned words, Local Translate and the AI Writing panel.
- **Uses the network only for:**
  - the update check to GitHub (can be turned off);
  - model downloads from Hugging Face, which start only when you choose Download;
  - the optional cloud AI features, and only after you add an API key.
- **Never reads drafts when:** Secure Input is on (password fields), or the app is a password manager / Keychain on the built-in deny list.

See [PRIVACY.md](PRIVACY.md) for the details and file locations, and [SECURITY.md](SECURITY.md) to report a vulnerability.

## Build from source

```zsh
./run_tests.sh
zsh ./install.sh && killall TextInputMenuAgent 2>/dev/null || true
```

`install.sh` builds Release and builds the bundled helpers once (`scripts/bundle-helpers.sh`; cmake is installed into `build/cmake-venv` if missing). It then:
- copies the app into `~/Library/Input Methods/`,
- registers and selects the Burmese input source,
- prints `Installed MBoard X.Y.Z (N)`.

`zsh ./release.sh vX.Y.Z` builds, signs (ad-hoc), creates the `.zip`, `.sha256` and `.pkg`, and publishes the GitHub release. Tags with a hyphen (e.g. `v0.8.0-rc.1`) publish as prereleases, which the updater ignores.

For an isolated offline settings check, run `zsh scripts/check-settings.zsh`.

## License

MIT License — see [LICENSE](LICENSE). Third-party components: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

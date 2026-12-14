# MBoard for macOS

<img src="docs/images/mboard-icon.png" alt="MBoard icon" width="80" height="80">

A native macOS Burmese (Myanmar Unicode) & English Input Method (`InputMethodKit`) using the **Pyidaungsu MM** layout on US QWERTY, with live word suggestions, next-word predictions, optional AI completions, and a menu bar status indicator.

<p>
  <a href="docs/images/01-burmese-popup.png"><img src="docs/images/01-burmese-popup.png" width="32%" alt="MBoard macOS Burmese candidate popup with Masterpiece Yay Chan Zin font"></a> <a href="docs/images/02-english-popup.png"><img src="docs/images/02-english-popup.png" width="32%" alt="MBoard macOS English smart suggestions"></a> <a href="docs/images/03-menubar-modes.png"><img src="docs/images/03-menubar-modes.png" width="32%" alt="MBoard macOS animated menu bar icon and mode switcher"></a>
  <br>
  <a href="docs/images/04-ai-rewrite.png"><img src="docs/images/04-ai-rewrite.png" width="32%" alt="MBoard macOS AI Rewrite 3 tones in one shot"></a> <a href="docs/images/05-privacy-guard.png"><img src="docs/images/05-privacy-guard.png" width="32%" alt="MBoard macOS Privacy Masking and Secret Guard"></a> <a href="docs/images/06-personal-learning-multikey.png"><img src="docs/images/06-personal-learning-multikey.png" width="32%" alt="MBoard macOS Offline Personal Learning and 3-Key Gemini Auto-Rotation"></a>
</p>

## Credits & Attribution

- **Original MBoard Core**: Built on top of the Burmese composition engine, completion engine, and dictionary infrastructure from **[MBoard](https://github.com/eimg/mboard)** by **Ei Maung ([@eimg](https://github.com/eimg))**, licensed under the MIT License.
- **Burmese Word List**: Derived from the ICU Burmese word-break dictionary (see `MBoard/Resources/BurmeseWords-LICENSE.txt`).
- **Burmese Word Frequencies**: `MBoard/Resources/BurmeseWordFreq.txt` derived from [myWord](https://github.com/ye-kyaw-thu/myWord) by Ye Kyaw Thu (MIT; see `BurmeseWordFreq-LICENSE.txt`).
- **Candidate Popup Font**: Masterpiece Yay Chan Zin (`MBoard/Resources/MasterpieceYayChanZin.ttf`).

## Features

- **Pyidaungsu MM Layout** on US QWERTY with full Myanmar Unicode reordering and stacking (`BurmeseComposition`).
- **Dual Language Mode (`MM` / `EN`)**: Toggle instantly between Burmese and English with **`Shift + Space`** (`⇧Space`) or from the menu bar.
- **Smart Suggestions**:
  - Burmese conversational phrases, learned words, bigrams, and 41k-word dictionary ranking (ICU list with reviewed spelling corrections).
  - English completions via macOS `NSSpellChecker`, typo/contraction fixes, built-in everyday & engineering vocabulary, and next-word phrase continuations.
  - **Arithmetic** (offline): type `12+7=` or `၁၂+၇=` then pick the answer to replace the expression, or the full equation to append the result.
  - Candidate navigation: `Tab` accepts first/highlighted suggestion, `↑` / `↓` + `Enter` selects, `Esc` dismisses.
- **Optional AI Smart Suggestions (`✦`)**: Supports Gemini (`x-goog-api-key` header, plus optional `apiKeys` array for 3-key automatic quota rotation on HTTP `429` / `RESOURCE_EXHAUSTED`) or OpenAI-compatible endpoints via `~/Library/Application Support/MBoard/ai-config.json` (with privacy guard skipping digits, `@`, and URLs). Keep your API keys only in that local file (mode `0600`); never commit them.
- **AI Rewrite (MVP-0)**: Configurable hotkey (default **`⌃⌥R`**) or **AI Rewrite…** menu → one API call returns Friendly / Professional / Brief candidates in the popup. Tone hints share the colourful keyboard **AccentPalette** (Friendly / Professional / Brief = row colours; ✦ = top row; error / confirm use system red / orange; selected rows keep a 6pt accent pill). **Works in all apps** by default (`allowedBundleIDs` empty = allow-all). Restrict via optional non-empty `allowedBundleIDs`, or hard-block hosts with `deniedBundleIDs` (shipped defaults cover Keychain Access, Passwords, and major password managers; deny always wins). Optional `customMaskTerms` in `~/Library/Application Support/MBoard/rewrite-config.json` (default `[]`) masks listed whole words/phrases to reversible `{C#}` (case-insensitive, Unicode boundaries, longest first; Myanmar OK) alongside digit/time `{N#}`/`{T#}`. Safety: refuses when **Secure Input** is on (no draft read/send); masks digits & times (+ custom terms); blocks `@` / URLs / paths; refuses Luhn card runs, common API-key prefixes, and password/OTP/PIN near secret tokens (error row, never a modal); 500-scalar cap; browsers confirm every session; other apps confirm once (persisted; **Reset Rewrite App Permissions** clears); WhatsApp / Messages / Notes prefer Tier A replace; other hosts try Tier A then Tier B guided Copy → preview → Paste with clipboard restore. API key stays local — never git.
- **Auto Grammar (opt-in, off by default, per app)**: Turn on **Auto Grammar (opt-in)** in the menu bar, then **Allow Auto Grammar in <app>** for each app you want. When you stop typing for about 2 seconds, MBoard sends **the sentence at the caret** (finished or not; digits, times and `customMaskTerms` masked; `@`/URL/path/secret-looking text and Secure Input fields skipped) to your configured AI provider. With **Fix Automatically** on (default) the corrected, polite version replaces your text right away and a notice shows **⌃⌥Z to undo**; with it off, one suggestion row appears and **Tab** applies it. A replacement only happens if the sentence is still unchanged in the app with the caret at its end. Unfinished text is not completed and gets no added full stop. Nothing else in the document, the clipboard, or the app name is sent. Romanized Burmese is left alone. **Privacy:** this sends what you type in allowed apps automatically, each time you pause. On a free/unpaid Gemini API key, Google's terms allow it to use submitted text to improve its products and human reviewers may read it; a key on a billing-enabled Google Cloud project is not used that way. Check Google's current Gemini API terms before allowing apps with confidential text.
- **Optional AI Personal Learning (opt-in, off by default)**: When enabled from the menu bar, MBoard may periodically send privacy-filtered frequent words to your configured AI provider to distill offline personal phrases. Letter-only names can still be included by design; disable the toggle or use **Clear Learned Words** to stop.
- **Menu Bar Status Indicator**: Colourful animated typing keyboard icon (MM = Myanmar-flag colours, EN = blue/cyan/violet; classic monochrome via the **Colorful Keyboard Icon** toggle), dimmed when macOS is on another input source. Animation is pulse-driven (rate-limited ~14 Hz) and stops after ~10s idle for battery; Reduce Motion / animation toggle freeze on frame 0. MM vs EN also differ by space-bar shape (three dots vs one). While **AI Rewrite** is in flight a ✦ badge overlays the keyboard (AccentPalette AI / error tones; static under Reduce Motion or with animation off; still drawn under Differentiate Without Colour; hidden when MBoard is inactive). Slow **AI Smart Suggestions** (>300ms after debounce) reuse the same ✦ without overriding Rewrite.

## Local upgrade 0.6.1 (build 16)

Open **MBoard Settings…** from the keyboard status icon. Existing Shift+Space switching and the Rewrite command remain available. Additional writing hotkeys, Myanmar spelling suggestions, temporary English, app styles and the engineering dictionary start off. To try them, use the following settings.

| Page | Behaviour |
|---|---|
| Typing | Turn on Myanmar suggestions for common spelling slips and duplicate marks. Pick a correction, then immediately press Backspace to undo. In Myanmar mode, Option+Shift+Space starts one English term. Space or Return ends it. |
| Dictionary | Enable engineering terms. Try `chw` and pick CHWP, CHWS or CHWR. Edit or remove entries directly. |
| Text Shortcuts | Use one `trigger=expansion` per line. Type at least two English letters and select the expansion. No automatic expansion. |
| Writing | Enable Control+Option with T for translation, P for professional English, W for WhatsApp, E for English email or S to shorten. Host Probe moves to Control+Option+H. Existing custom Rewrite bindings take priority. |
| AI Provider | Choose the provider, model and key. Switching destination requires a new key. A new key replaces the previous key pool. Leave it blank to keep the existing pool on the same endpoint. |
| Privacy | List bundle IDs for private typing and for spelling exclusions. Terminals default to private typing and VS Code skips English autocorrect. AI Personal Learning remains optional. |
| Appearance | Choose Horizontal (default) or Vertical, Compact or Regular, Auto / Above / Below and System / Light / Dark. Toggle hints, smart positioning, fade and the same engineering dictionary as on the Dictionary page. |
| Diagnostics | Inspect version, last input app and local dictionary counts. Manage update checks. |

The compact horizontal bar is 36 pt high. Three suggestions fit at a time. Use ↑ or ↓ to reach all five, Tab to accept, or Esc to dismiss. Enter works normally unless you deliberately select an item with the arrows. Rewrite and Grammar stay vertical. Ordinary prefix suggestions start at two characters (two Unicode scalars for Myanmar). Next-word predictions still work after Space.

Auto prefers below the typing line with 12 pt clearance. Above and Below fall back to the other side when space runs out. Smart positioning reduces sideways movement and reserves extra room for the Excel editing range when Excel reports it. If the app supplies no usable caret location, MBoard falls back to the mouse position. Excel handles detected formulas starting with `=`.

When app styles are enabled, Rewrite selects chat for WhatsApp, English email for Thunderbird, Outlook and Mail, and professional English for Word. Excel prioritises engineering terms. Explicit AI commands use the existing masking, app permissions and preview. Translation uses English for Myanmar or mixed drafts and Myanmar for English drafts. If a response fails the existing placeholder or key-term checks, the keyboard may decline to show it. Check the translation before insertion.

Local dictionary and shortcut entries use macOS preferences. Do not store secrets in them. Session-only Myanmar trigram counts are discarded at exit. The dictionary now considers the full prefix range, keeping only the highest ranked matches. The word list does not supply corpus frequencies.

For an isolated offline settings check on macOS, run `zsh scripts/check-settings.zsh` from this repository. This builds a separate test process with a temporary home directory.

## Build & Install

```zsh
./run_tests.sh
zsh ./install.sh && killall TextInputMenuAgent 2>/dev/null || true
```

`install.sh` builds Release, copies into `~/Library/Input Methods/`, opens the app once, polls until TIS sees the Burmese mode (≤~10s), then runs the compiled `build/mboard-register` helper (`TISRegister` + one-time Enable of parent / `.Burmese` / `.English` if needed + `TISSelect` Burmese).

### `.pkg` installer

```zsh
# After a Release build of MBoard.app:
zsh ./scripts/build-pkg.sh v0.6.0
# → build/MBoard-v0.6.0.pkg  (embeds build/mboard-register; postinstall logs to /tmp/mboard-install.log)
```

**Signing caveat:** release scripts ad-hoc sign with `codesign --sign -`; the `.pkg` is **not** notarized. On another Mac, Gatekeeper will block a normal double-click — right-click → **Open** the first time. Shipping to end users needs an Apple Developer ID, `productsign`, and `notarytool`.

**Prerelease tags:** tags that contain a hyphen (e.g. `v0.3.0-rc.1`) publish as GitHub **prereleases**, so in-app UpdateChecker (`/releases/latest`) keeps pointing at final releases only.

Install does **not** force `ModeNameVisible` off. Use the menu bar item → **Show System Input Source Name** if you want the system Input menu label visible or hidden.

Then enable **MBoard** in **System Settings → Keyboard → Input Sources → Edit…** (or select it from the menu bar) if it is not already active.

## License

MIT License — see [LICENSE](LICENSE).

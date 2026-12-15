# MBoard for macOS privacy

MBoard is an input method. It sees what you type in the apps where you use it. This page describes what MBoard keeps, what leaves the Mac, and how to remove it. It covers MBoard 0.7.3.

MBoard has no account, analytics or server of its own.

## Typing and suggestions

Burmese composition, dictionary suggestions, English completions (macOS `NSSpellChecker`), arithmetic and text shortcuts run on the Mac.

To rank suggestions, MBoard keeps the words you pick and type, and pairs of consecutive words:
- `~/Library/Application Support/MBoard/learned-words.json`
- `~/Library/Application Support/MBoard/learned-bigrams.json`

Since 0.7.3 these files, and the whole `MBoard` folder, are readable only by your macOS user (files 0600, folder 0700). Files written by older versions are fixed when MBoard starts.

Session-only Myanmar trigram counts are discarded when MBoard quits. Engineering dictionary entries and text shortcuts are stored in MBoard's macOS preferences. Do not put secrets in them.

To clear learned words, choose **Clear Learned Words** in the MBoard menu.

## Where MBoard does not read your text

- **Secure Input:** when a password field or another app turns it on, MBoard shows no suggestions, learns nothing and refuses AI features.
- **Private typing apps** (Settings → Privacy; terminals by default) are treated the same way.
- **Deny list:** AI features never run in Keychain Access, Passwords and the password managers in `rewrite-config.json` (`deniedBundleIDs`).

## Local Translate (⌃⌥L)

The selected text or current line is translated by the bundled `mboard-local-translator` helper and the MyanmarTranslator-210M-Pro model. Both run on the Mac. The text and preview stay in memory and are not saved.

## AI Writing panel (⌃⌥R) and Local Grammar Check

The selected text goes to one of these:
- **Qwen 4B** via the bundled `mboard-local-rewriter` (llama.cpp). It runs in a separate process with no network access and an empty environment. Its input goes through a pipe and is not written to disk.
- **Ollama**, only if it is already running on `127.0.0.1:11434` on this Mac.

Nothing is sent to a cloud service, and results are not saved. Translate in this panel uses the Local Translate route above.

## Model downloads

Download starts only when you choose it, in MBoard → Local Models or the AI Writing panel:
- the Myanmar translator, 424 MB;
- Qwen 4B, 2.5 GB.

Files come from Hugging Face at pinned revisions. Hugging Face and its file delivery service receive normal download information, such as your IP address. No text is sent.

Each file is checked against a pinned SHA-256 before use. Models are stored in `~/Library/Application Support/MBoard/LocalModels/`. Remove them from MBoard → Local Models, or delete that folder.

## Update checks

About 15 seconds after launch and then once a day, MBoard asks GitHub for this repository's latest release (`api.github.com`). GitHub receives normal request information. No text is sent.

You can turn this off with **Automatic Update Checks** in the MBoard menu. Updates install only after you accept them and only when the `.sha256` checksum matches.

## Optional cloud AI (only after you add an API key)

These features are off until you enter a key in Settings → AI Provider. The provider is Gemini or an OpenAI-compatible endpoint you choose. The key and provider settings are kept in `~/Library/Application Support/MBoard/ai-config.json` (readable only by your user).

| Feature | What is sent | When |
|---|---|---|
| AI Smart Suggestions (✦) | The word prefix you are typing and the previous word | While typing, when enabled. Never text with digits, `@`, `:`, `/`, `\` or secret-looking tokens. |
| Writing commands (⌃⌥T / P / W / E / S) | The selected text or line, with digits, times and custom terms masked | Only when you press the command. Refused with Secure Input, `@`, URLs, paths, card numbers or secret-looking tokens. |
| Auto Grammar | The sentence at the caret, masked the same way | After a pause in apps you allowed one by one. |
| AI Personal Learning | Privacy-filtered frequent words, to distil personal phrases | Periodically, only when switched on. The distilled phrases are stored in `ai-learned-phrases.json`. |

The provider's own terms apply to anything sent. On a free Gemini key, Google may use submitted text to improve its products, and reviewers may read it.

AI Writing and Local Translate never use this provider.

## Files

All under `~/Library/Application Support/MBoard/`:

| File | Contents |
|---|---|
| `learned-words.json`, `learned-bigrams.json` | Learned words and word pairs |
| `ai-config.json` | Cloud provider, model and API key(s), if configured |
| `ai-learned-phrases.json` | Phrases from AI Personal Learning, if used |
| `rewrite-config.json` | App permissions, deny list and custom mask terms |
| `LocalModels/` | Downloaded translation and writing models |

To remove everything:
1. Quit MBoard or switch to another input source.
2. Delete this folder.
3. Remove MBoard from `~/Library/Input Methods/`.

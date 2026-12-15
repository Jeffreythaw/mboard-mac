# Changelog

## Unreleased

## 0.7.4 (31) · 15 Dec 2026

- **Auto Grammar no longer finishes the word you are typing.** With Auto Grammar on, pausing after the first syllable "ကျေး" replaced it with "ကျေးဇူးတင်ပါတယ်" and showed "Grammar fixed". The pause timer committed the unfinished Burmese composition, sent the half-typed text, and accepted the AI's completion. Now:
  - Auto Grammar waits while a word is still being typed (Burmese composition, an English word, or word suggestions on screen); it never commits text for you.
  - With no space before the caret, the last word is left out of what is read, sent and replaced.
  - A result that continues the text, completes the last word, or adds words you did not write (English content words, or extra Myanmar text) is not applied. The menu status says "not applied (the AI added words)".
- Real fixes still apply: spelling, word forms, articles, punctuation and Myanmar particles.

## 0.7.3 (30) · 15 Dec 2026

- **Suggestion bar no longer covers large text.** TextEdit and other standard Mac text views give MBoard the caret position one line too high (they use the top of the line as its origin). At 12 pt the error hid inside the gap under the line, but at 30 pt and larger the bar sat on top of the words being typed. MBoard now checks that position against the line-height rectangle the app also reports and corrects it, so the bar sits fully below the line at any font size. The correction applies only when the caret position is exactly one line above that rectangle, so hosts that report the right position (checked with a WebKit text box) are not moved.
- **Typing data is private to your Mac user.** `learned-words.json` and `learned-bigrams.json` were readable by other users on the same Mac (mode 0644). They are now written owner-only (0600), and at launch MBoard sets the `~/Library/Application Support/MBoard` folder to 0700 and any older file in it to 0600. API keys and settings were already 0600.
- **SentencePiece 0.2.1** in the local translator (was 0.2.0). 0.2.1 fixes a heap overflow when a model contains an invalid normalization rule. MBoard already checks the model's SHA-256, so this is defence in depth. Translations are unchanged on the test sentences. Builds now rebuild a cached helper when its pinned version changes.
- **Menu says "AI Writing…"** instead of "AI Rewrite · Local…" (⌃⌥R), matching the panel. "Reset Rewrite App Permissions" is now "Reset AI Writing App Permissions", and the first-use question says "Allow AI Writing in …?".

## 0.7.2 (29) · 15 Dec 2026

- **AI Writing panel, like the iOS keyboards.** The AI Rewrite hotkey (⌃⌥R) on selected text now opens a small panel near the caret with four tabs: **Improve** (Check Grammar, Quick Improvement, Elevate, Expand, More Clarity, More Concise), **Translate** (Auto, To English, To Myanmar, using the 424 MB local translator), **Adjust Tone** (Professional, Friendly, Casual, Polite, Confident) and **Reply** (Positive, Neutral, Decline: a short reply to the selected or copied message). ←/→ switch tabs, 1–6 or ↑/↓ + Return choose, Esc closes; clicks work too. The result preview works as before (Tab inserts, Esc cancels, "· Qwen" / "· Ollama" tag) and has a "← More options" row to try another option on the same text.
- **Apple Intelligence removed.** Its results were not reliable enough (it completed unfinished sentences and invented details). AI Writing now runs on the downloaded Qwen 4B model, with a running Ollama as fallback. MBoard no longer links Apple's FoundationModels framework. If Qwen 4B is not downloaded, the panel offers "Download Qwen 4B (2.5 GB)" or Skip.
- **Checks per option.** Check Grammar keeps its strict checks. Quick Improvement, More Clarity and More Concise must not add content: invented words and changed qualifiers are listed under the result. Elevate, Expand and the tones may add wording; a changed negation is flagged. Every option still blocks a changed number, amount, time, reference code or weekday, and a reply may not invent one ([ ] marks a detail you fill in).
- Improve, Adjust Tone and Reply work on English text; Myanmar text is pointed to Translate (Qwen 4B answered in English when asked to edit Myanmar text).

## 0.7.1 (28) · 15 Dec 2026

- **Local Rewrite no longer refuses short selections.** "What the hell is" was rejected with "may have changed a fact or qualifier" because any rewrite of a 16-character text failed the length check. Rewrites now show the result; only a changed number, reference code or weekday still blocks it. Local Grammar keeps its strict checks but skips the length check under 40 characters.
- **Invented words are flagged.** Apple Intelligence turned "what the are you donut slike think," into "Do you think donuts are tasty?". The rewrite prompt now forbids adding ideas or details and asks for spelling and grammar only on garbled drafts, and the preview lists words the writer never used ("⚠ Check: added “tasty”") or changed qualifiers ("⚠ Check: changed “not”") under the result. Tab still inserts only the result.
- The preview tag names the engine: "Local Rewrite · Apple", "· Qwen" or "· Ollama".

## 0.7.0 (27) · 15 Dec 2026

From this release every update raises the visible version (0.7.1, 0.7.2, …), not only the build number.

- **Version you can see.** The MBoard menu now starts with "MBoard 0.7.0 (27)", Settings shows the same, and `install.sh` ends with "Installed MBoard 0.7.0 (27)".
- **Suggestion bar no longer covers the line you are typing.** Chromium-based apps (Claude, Slack, Chrome and other Electron apps) answer MBoard's caret question one keystroke late, so right after a line wrapped the bar was placed under the previous line, on top of the new one. MBoard now anchors the bar to the text being composed as well as the caret, re-checks the caret shortly after showing, and only places the bar fully below or fully above the line. The Excel protection from build 19 is unchanged.
- **AI Rewrite and Local Grammar without Ollama.** MBoard uses Apple Intelligence when macOS offers it, otherwise a downloadable Qwen 4B model (2.5 GB, checked before use) run by a bundled llama.cpp helper in its own process. A running Ollama is only a last fallback. No cloud service is used.
- **Set Up Local Rewrite.** The first Rewrite with no engine opens a panel listing Apple Intelligence, Qwen 4B and Ollama with their state, offering Download (2.5 GB) or Apple Intelligence settings, or Skip (with "Don't show this again"). It is also in MBoard → Local Models, which shows the active engine and can download or remove the model. Qwen 4B requires a Mac with Apple silicon; Intel Macs are told so.
- **English ↔ Myanmar Local Translate** (424 MB model, ⌃⌥L, full scrollable preview) now ships its engine inside MBoard.app as a universal binary, so Download works on any Mac. Licence notices are under Local Model Licences….
- Local Grammar Check (English), Rewrite through the local model by default, and the Writing Helper link in Settings from the 0.6.2–0.6.7 local builds are included.

### Local 0.6.1 (19) · 14 Dec 2026

- Fix the suggestion bar jumping between two places in Excel. Excel gives MBoard no usable caret position: it alternates an empty rectangle at the screen's corner with one far off screen, so the bar showed at the bottom-left corner on one key and at the mouse on the next. MBoard now ignores rectangles without a real line height and stays at one position.

### Local 0.6.1 (18) · 14 Dec 2026

- Fix the suggestion bar never appearing: some hosts report the caret far off every screen, and the bar was placed there (seen at y = −393090). MBoard now falls back to the line rectangle or the mouse position when the caret is off screen, and always keeps the bar inside the visible screen.

### Local 0.6.1 (17) · 14 Dec 2026

- Turn on Temporary English (Option+Shift+Space) and the engineering dictionary by default, so `chw` shows CHWP / CHWS / CHWR in the suggestion bar without visiting Settings. A choice made in Settings still wins.
- Keep learned words ahead of engineering terms in the suggestion bar, and skip a term that only re-capitalises a word already offered (`quo` keeps `quotation` and adds `Quotation Reference`).

### Local 0.6.1 (16) · 14 Dec 2026

- Default to a 36 pt horizontal bar with three visible choices and arrow navigation through five. Keep Vertical available in Appearance and preserve multi-line Rewrite and Grammar panels.
- Add size, position, hints, smart positioning and motion controls. Respect Reduce Motion and leave a 12 pt gap around the reported typing line.
- Suppress single-scalar Myanmar prefixes, dismiss stale results on Escape and let Excel handle formula input.

### Local 0.6.1 (15) · 14 Dec 2026

- Use Option+Shift+Space for temporary English in Myanmar mode. Use the input client ID to keep an English term marked in Excel until completion or a separator.
- Show three compact rows at a time for ordinary completions. Arrow navigation still reaches all five. Leave 10 points of clearance and prefer the active selection over the first line of the document.
- Recognise Thunderbird for the optional email writing style.

### Local 0.6.0 (10) · 14 Dec 2026

- Recheck host text before replacement, reconcile Myanmar deletions, and cancel pending work for Secure Input and excluded editors.
- Rank the full Myanmar prefix range, add conversational completions and learn repeated Myanmar trigrams in memory.
- Add optional Myanmar correction previews and undo, temporary English, engineering terms and local shortcuts.
- Add MBoard Settings, per-app styles, popup themes and explicit writing commands through the existing AI permission flow.
- Validate both architectures and add regression coverage for ranking, deletion, shortcuts, masking prompts and Settings.

- **Burmese suggestions ranked by real-world frequency.** New `BurmeseWordFreq.txt` (15k word counts from the MIT-licensed [myWord](https://github.com/ye-kyaw-thu/myWord) unigram dictionary, limited to words already in `BurmeseWords.txt`). Dictionary matches now score length penalty − log2(count) (capped), over the first 400 prefix matches instead of 96, so `ကျေး` → ကျေးဇူး, `မြန်` → မြန်မာ, `စာ` → စား / စာပေ / စာအုပ် instead of rare glosses. Learned words and conversational phrases still come first.
- **Tap-to-correct like upstream MBoard.** When the word you are typing is misspelled (and is not the start of a real word), the popup now shows the fix first (typo list, contraction, missed space such as `thankyou` → `thank you`, spelling guess) and then your exact spelling in quotes. Tab takes the fix; picking the quoted word keeps it, stops autocorrect from changing it and learns it.
- **Auto Grammar tells you why it is quiet.** A new menu line under Auto Grammar shows its status in the current app: off, not allowed here, needs an AI key, paused because the app won't share its text, or the last check result (fixed, no change, skipped for email/link, rate limit, AI request failed). Allowing the app again clears a pause.
- **Suggestion popup no longer sticks.** It now closes when you click anywhere (in the text field, in another window or app, or on a browser's email autofill list) or switch apps, and late results (ranking refresh, AI completions, Auto Grammar) can no longer pop it back until you type again. A click also commits composing Burmese. An AI Rewrite session stays open, since its clipboard path needs the mouse.
- **No word suggestions, autocorrect or learning inside email addresses, URLs and paths** (`jeff@gmail.com`, `site.com/docs`, `my_name`). The popup used to cover the email autofill list, and autocorrect could change `gmial` inside an address.
- **English autocorrect as you type.** When you finish a word (Space, Return or `. , ! ? ; : ) "`), MBoard fixes it on the spot, offline: the curated office/engineering typo list (`teh` → the, `recieve` → receive), unambiguous contractions (`dont` → don't, `im` → I'm), `i` → I, and the macOS spelling dictionary's autocorrection (max 1 edit for ≤4-letter words, 2 otherwise; single words only). Acronyms (HVAC), inner capitals (iPhone) and your learned words are left alone. **Backspace right after** restores what you typed and MBoard stops correcting that word for the session. Secure Input fields are skipped. Menu: **Auto-correct Spelling (English)** (on by default). Works together with Auto Grammar, which then gets already-corrected words for its sentence-level fix.
- Auto Grammar: two new numeric counters, `skipMidText` and `skipShort`, so silent non-sends can be told apart.

## 0.5.3

- README describes Auto Grammar 0.5.2 behaviour; Gemini free-key privacy note finalised.
- **Rewrite / Auto Grammar keep key words.** A variant is rejected when it drops a time/date word the draft used (yesterday, today, tomorrow/tmrw, tonight, weekdays, months, asap, and Myanmar မနေ့က, ဒီနေ့, မနက်ဖြန်, ညနေ …) or drops an English negation (not, can't/cant, never …). Synonyms count (tmrw → tomorrow, asap → as soon as possible). Fixes Professional rewrites like "i has send the file yesterday" → "I have sent the file".

## 0.5.2

- **Auto Grammar fixes as you type (opt-in).** No sentence-ending punctuation needed: after you stop typing for `autoGrammarIdleMs` (now 2000 ms) in an allowed app, the sentence at the caret is checked. New `autoGrammarApply` (default `auto`): the correction replaces your text automatically and a short notice shows **⌃⌥Z to undo** (uses `undoRewriteHotkey`); `suggest` keeps the previous one-row + Tab behaviour. Menu: **Fix Automatically (⌃⌥Z to undo)**.
- Unfinished text is never completed: the prompt is told the text may be unfinished, an added final `.`/`?`/`။` is removed, and auto-apply refuses results that drop more than 40% of the text. Composing Burmese is committed and word suggestions are closed just before the read. Text right after the caret on the same line (mid-text edit) is left alone. A sentence already checked (or produced by a correction / an undo) is not re-sent this session (hashes only).
- Undo only when the corrected text is still untouched; otherwise nothing changes. New counters: `applied`, `undone`, `skipRecent`.
- Menu shows "Claude", "Slack", "Word", "Thunderbird" instead of bundle-id fragments.
## 0.5.1

- Version 0.5.0 was tagged from the previous `main` by mistake and contains no Auto Grammar code; 0.5.1 is the first release with Auto Grammar.
- **Auto Grammar (opt-in, per app, off by default)** — after a sentence terminator (`။ . ? ! …`) and an idle pause (`autoGrammarIdleMs`, default 1200 ms), MBoard reads only the last sentence before the caret, applies the Rewrite guards (Secure Input before any read, deny list, `@`/URL/path/secret block, 500-scalar cap, digit/time/`customMaskTerms` masking), sends it with a single-value prompt (`RewritePrompt.buildAuto`, schema `{corrected, changed, source_lang}`), validates placeholders exactly / Zawgyi / runaway length, restores the user's own digit and time spellings, and shows **one** row. **Tab** replaces only after re-reading the host range and confirming it still equals the original sentence with the caret at its end — otherwise nothing is inserted (no blind insert). Any other key, focus change or mode switch dismisses or drops the response; Enter is never an accept key. New `rewrite-config.json` keys (all optional): `autoGrammarEnabled` (false), `autoGrammarAllowedBundleIDs` (`[]` = no app), `autoGrammarIdleMs` (1200, clamped 400–10000), `autoGrammarMaxPerMinute` (6, clamped 0–30). Menu: **Auto Grammar (opt-in)** and **Allow Auto Grammar in <app>**. Romanized Burmese is skipped locally. Per-app auto-suppression after 3 consecutive host read/replace aborts (session only). Numeric counters only (`autoGrammarCounter.*`), never text. New Linux-runnable `Tests/AutoGrammarTests.swift` in `./run_tests.sh`. Design: `docs/auto-grammar-design.md`.
- **Upstream sync (upstream mboard → `dc23bf7` / 0.2.1):** Ported reviewed Burmese dictionary corrections (`BurmeseWords.txt`), Foundation-only `ArithmeticSuggestion` (ASCII + Myanmar digits, `12+7=` / `၁၂+၇=`), Completion `.equation` / `.arithmeticResult` actions, light IMK host-text probe after `=` (no TIS), Burmese UTF-8 prefix early-reject in Completions, and a few upstream Burmese next-word phrases (`ဟုတ်ကဲ့`, `မင်္ဂလာပါ`→`နေကောင်းလား`, `မနက်ဖြန်`→`ပြန်တွေ့မယ်`, `နောက်မှ` phone/meet continuations). Arithmetic accept now verifies the host still shows the expression (empty caret + exact UTF-16 suffix) before replace/append — stale picks are no-ops. Skipped MSpeech/themes/emoji/opt-in `correctAA`/`NextWords` TSV wholesale — see Project `docs/upstream-mboard-delta.md`.
## 0.4.0

- **AI Rewrite prompt v2** — all three variants now fix grammar/spelling of casual drafts; Professional is corrected, polite, send-ready prose (Burmese: polite written-chat register; configurable via `professionalRegister`). Romanized Burmese is returned in Myanmar Unicode script. Draft wrapped in `<draft>` (untrusted). Validators: `{N#}`/`{T#}` exact placeholder counts, Zawgyi-looking reject, runaway length. Rollback via `rewritePromptVersion: 1`. No change to what is sent or when (Secure Input / deny / secrets / `customMaskTerms` unchanged).
- **Bundle ID renamed to `com.jeffreythaw.inputmethod.MBoard`** (`.Burmese`, `.English`, `.pkg`, and queue `com.jeffreythaw.mboard.learned-words`). Learned words and `ai-config` in `~/Library/Application Support/MBoard/` are kept automatically. Existing users should run this one-time migration and cleanup in order:
  1. Quit MBoard: `killall MBoard`
  2. Migrate preferences first: `defaults export com.eimg.inputmethod.MBoard - | defaults import com.jeffreythaw.inputmethod.MBoard -`
  3. Only after step 2 succeeds, remove the old preferences domain: `defaults delete com.eimg.inputmethod.MBoard`
  4. If previously installed via `.pkg`: `sudo pkgutil --forget com.eimg.inputmethod.MBoard.pkg`
  5. Remove the old MBoard entry in **System Settings → Keyboard → Input Sources**, then re-add the new MBoard (or run `install.sh` / the new `.pkg`)
  6. Refresh the menu agent: `killall TextInputMenuAgent`
  7. If **System Settings → Keyboard → Input Sources** shows greyed-out `MBoard` rows or hides MBoard under **+**, **log out and log back in** to clear macOS's Input Method cache, then add **both** the **Burmese** and **English** MBoard modes via **+** (so `Shift+Space` flips the `M` ↔ `E` menu bar icon).
- **In-app updater note:** Users who update via the in-app updater must re-enable MBoard in **System Settings > Keyboard > Input Sources**, because the updater does not run `mboard-register`.
- **Gemini `x-goog-api-key` header & multi-key quota rotation:** Moved Gemini API key authentication from the URL query string (`?key=...`) to the `x-goog-api-key` HTTP header, and added optional `apiKeys` array support in `ai-config.json` (e.g. 3 keys, backward-compatible with single `apiKey`) with automatic rotation on HTTP `429` / `RESOURCE_EXHAUSTED` or rejected keys.
- **GitHub Actions CI:** Added `.github/workflows/ci.yml` to run `./run_tests.sh` and a Release `xcodebuild` on every push to `main` and pull request.

## 0.3.0

- **Pkg postinstall chown (zsh)** — `chown -R "$CONSOLE_USER:staff"` aborted with `bad substitution` under `#!/bin/zsh` (`:staff` parsed as a modifier). Use `"${CONSOLE_USER}:staff"` so root installs finish register/enable instead of leaving a root-owned partial app.
- **LearningTests threshold drift** — early EN gated-typed checks still expected `ductwork` at 3 uses after B2 made work-vocab preferred (threshold 2). Retargeted those asserts to non-preferred `quokka` (with an `isPreferredEnglish` guard); product behavior unchanged. SuggestionTests EN next-word / trigram checks now clear dogfood `learned-bigrams` via `withBigramsForTesting` so a full `"you"` bucket cannot crowd out builtins.
- **Menu-bar icon polish (Prompt 7)** — idle power: after ~10s without typing the animation timer stops and the icon freezes on frame 0; `pulseTyping` restarts (honors Reduce Motion + Animated Keyboard Icon toggle). Typing-speed: phase advances one step per rate-limited pulse (~14 Hz) instead of a fixed 0.14s tick; pressed-key glow alpha scales with recent typing rate (clamped). MM vs EN space-bar shape cue (three tiny dots vs one centered dot — not colour-only). `KeyboardIconRenderer` preconditions phase tables. Re-exported `MBoardMY` / `MBoardEN` / `MBoardMenu` as 16×16 + 32×32 black+alpha template TIFFs (look unchanged).
- **Rewrite `customMaskTerms`** — optional `[String]` in `rewrite-config.json` (default `[]`; missing key → empty). Case-insensitive whole-term masking to reversible `{C1}` / `{C2}`… with Unicode letter/digit boundaries (no `\b`), longest-first; restores source casing in variants. Same bidirectional / leftover validation as `{N#}` / `{T#}`. Myanmar terms supported; URL / `@` / path gates still win before mask.
- **Rewrite menu-bar ✦ activity badge** — `RewriteActivity` (`idle` / `sending` / `success` / `failure`) drives a ✦ overlay on the keyboard status icon via `StatusBarController.setRewriteActivity` + `KeyboardIconRenderer` / `AccentPalette`. RewriteController hooks pending → sending, variants → success flash, errors → failure flash (1.2s clear, no leaked timers). Inactive = no badge; Reduce Motion / animation off keep a **static** ✦ while sending; Differentiate Without Colour still draws ✦ (black on template). Icon-only length unchanged. Foundation-only badge helpers covered in rewrite tests. Optional: AI Smart Suggestions show the same ✦ only when the post-debounce fetch exceeds 300ms (never overrides an active Rewrite).
- **Shared AccentPalette** — one AppKit palette for the colourful menu-bar keyboard and CandidatesPanel tone hints (MM flag yellow/green/red, EN blue/cyan/violet; light-bar ×0.82). Friendly / Professional / Brief map to rows 0 / 1 / 2; AI ✦ uses row 0; error `!` is systemRed; confirm `?` is systemOrange. Unselected hint ✦/tone use the accent; selected rows keep `selectedMenuItemTextColor` and show a 6pt accent pill. Foundation-only `AccentRole` / `ToneAccent` stay in Core for Linux tests.
- **Pkg/install registration helper** — `tools/mboard-register.swift` compiles to `build/mboard-register` (Carbon / Core Foundation). `scripts/build-pkg.sh` ships the binary in the pkg; `postinstall` runs it as the console user, logs to `/tmp/mboard-install.log`, and no longer uses `swift -e` on end-user machines. Enable is still one-shot per id (never re-Enable already-enabled sources) then `TISSelect` Burmese.
- **Install waits for Burmese mode** — after `open` of the installed app, `install.sh` / `install-latest.sh` poll ≤~10s until `TISCreateInputSourceList` finds `com.jeffreythaw.inputmethod.MBoard.Burmese` (clear timeout message if still missing).
- **ModeNameVisible left to the user** — install scripts no longer force `ModeNameVisible=false`. Restored menu item **Show System Input Source Name** to toggle it (relaunches `TextInputMenuAgent`).
- **Rewrite beginRewrite guards** — Secure Input (`IsSecureEventInputEnabled`) refuses before any host/clipboard snapshot with a non-insertable error row (“Secure input is on — Rewrite disabled”). Extra Foundation-only secret refusal (`RewriteSecretGuard`): Luhn 13–19 digit runs (Arabic + Myanmar), API prefixes (`sk-` / `AIza` / `ghp_` / `xox[bp]-` / `AKIA`), and `password` / `passcode` / `otp` / `pin` within 20 chars of a digit or mixed alnum token — same error-row path, never a modal. Digit/time masking unchanged.
- **Rewrite allow-all compensating controls** — shipped `deniedBundleIDs` for Keychain Access, Passwords, and major password managers (deny always beats allow/allow-all; missing JSON key → defaults). Legacy allowlist migration clears **only** the exact 9 pre-allow-all ids (custom restrict lists preserved). Browsers still confirm every session; other apps persist confirmations (`Reset Rewrite App Permissions` clears). Confirm rows use a short app name (bundle-id fallback).
- **Stop duplicate “English (MBoard)”** — `TISEnableInputSource` on an already-enabled mode creates extra enabled Input Mode instances (Input menu shows two English rows). ⇧Space / menu now only `TISSelect`s (never Enable). Install enables each id at most once, gated on the enabled-only list (not `list.first` IsEnabled), and drops the build staging bundle so LaunchServices does not track a second `MBoard.app`.
- **System Input menu M ↔ E after select-only** — TIS CURRENT could already be `.English` / `.Burmese` while TextInputMenuAgent kept the previous glyph. Intentional ⇧Space / menu now always `TISSelect`s the mode (with a parent-stuck bounce via the other mode when needed), posts `AppleSelectedInputSourcesChangedNotification` to refresh the menu icon (no Settings Enable, no `killall`), resolves language from HIToolbox when CURRENT is the parent, and ships regenerated `MBoardMY` / `MBoardEN` / `MBoardMenu` template icons.
- **AI Rewrite in all apps** — empty `allowedBundleIDs` means allow-all (ship default + one-shot migration of the legacy WhatsApp/Notes list). Optional non-empty list still restricts. Safety defaults unchanged: digit/time masking, `@`/URL/path blocks, 500-scalar cap, browser confirm-every-session, first-use confirm for other apps, Tier A preferred hosts with Tier B clipboard fallback elsewhere.
- **MM↔EN toggle no longer opens Keyboard Settings** — ⇧Space / status-menu was calling `TISEnableInputSource` on every switch even when modes were already enabled. From inside the IM that opens System Settings → Keyboard (“Allow MBoard to enable MBoard?”) and often leaves CURRENT on U.S. ABC. Hot path now `TISSelect`s the `.Burmese` / `.English` mode only; Enable runs only if a source is actually disabled (`CFBooleanGetValue` on `IsEnabled`, not a fragile `as? Bool`).
- **Restore Myanmar mode switch** — PR #17’s `activateServer` → `TISSelectInputSource(activeLanguage)` fought the system-selected mode: once StatusBar held EN, choosing Burmese snapped CURRENT back to English (parent IM is non-selectable). Activate now syncs language *from* TIS; intentional ⇧Space / menu still TISSelects the mode for M↔E icons.
- **Colourful animated keyboard icon** — menu bar keyboard now animates in colour: MM uses the Myanmar-flag stripes (yellow / green / red), EN uses blue / cyan / violet. Pressed keys glow, the previous key leaves a fading trail spark, 8-phase cycle. Light/dark menu bar aware. Inactive state, **Colorful Keyboard Icon** menu toggle off, and *Differentiate Without Colour* fall back to the classic monochrome template; *Reduce Motion* stops the animation.
- **System Input menu M ↔ E fix** — ⇧Space / Activate now `TISSelectInputSource` the `.Burmese` / `.English` *mode* (not the parent IM). `selectMode` alone left CURRENT on the parent, so TextInputMenuAgent stayed stuck on the M fallback icon.

### Known issues / distribution

- **Ad-hoc signed only** — release builds use `codesign --sign -` (and the `.pkg` is not notarized). Other Macs must Gatekeeper right-click → **Open** the first time. Real distribution needs an Apple Developer ID + `productsign` + `notarytool`.

### Internal

- **Hyphen tags → GitHub prereleases** — `release.yml` sets `prerelease: true` when the tag contains `-` (e.g. `v0.3.0-rc.1`), so UpdateChecker’s `/releases/latest` stays on final releases.

## 0.2.2

- **AI Rewrite MVP** — hotkey (default ⌃⌥R), three tones (Friendly / Professional / Brief), masking, host allowlist, Tier A + Tier B paths
- **Gemini model fix** — migrate off retired `flash-lite`; clearer failure toasts
- **Tier A oneshot fix** — keep WhatsApp / Messages / Notes on Tier A after first accept (no clipboard degrade)
- **Menu bar icon-only** — status item shows icon only (language / Off remain in tooltip + menu)
- **System Input menu M ↔ E** — `ComponentInputModeDict` modes with `tsInputModeMenuIconFileKey` (MBoardMY / MBoardEN); ⇧Space / menu calls `selectMode` so the system icon flips; `ModeNameVisible` stays off (no “MBoard” text); removed the useless name toggle
- **AI personal learning** — privacy-hardened personal learning (already on main from 0.2.1 window)

## 0.2.1

- Packaging / installer path (`.pkg` + verified `.zip`); release notes auto-generated from earlier Myanmar/English suggestion PRs. **Note:** 0.2.1 builds shipped without AI Rewrite.

## 0.2.0

- Baseline marketing version for installed builds before the 0.2.2 release cut.

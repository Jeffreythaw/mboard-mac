# MBoard macOS IME: handoff (1 Dec 2026, 20:45 SGT)

## Goal
Ko Jeffrey wants a macOS Burmese input method (InputMethodKit) to replace KeyMagic. Layout: Pyidaungsu MM on US QWERTY. Plus a candidates popup, English word suggestions, better Burmese suggestions, optional AI, and the font Masterpiece Yay Chan Zin as the popup font.

## Paths
- Project: ~/100x-lab/mboard-mac (MBoard.xcodeproj, install.sh builds Release and installs to ~/Library/Input Methods/MBoard.app and enables sources)
- Upstream clone (read-only reference): ~/100x-lab/mboard (https://github.com/eimg/mboard.git). Core/*.swift is copied into mboard-mac/MBoard/Core and modified there.
- Old throwaway prototype: ~/100x-lab/mockup-mboard-candidates (leave alone)
- User data: ~/Library/Application Support/MBoard/ (ai-config.json [0600], learned-words.json, learned-bigrams.json, ai-learned-phrases.json [0600])
- AI Personal Learning is **opt-in (default OFF)**. When enabled, privacy-filtered frequent words may be sent to the configured cloud AI for offline phrase distillation.

## Done and verified
- Build succeeds (v0.2.0), app installed, process runs, learned-words.json exists (the user has typed with it).
- Pyidaungsu MM mapping: 24 headless typing tests passed (ကျောင်း, သင်္ဘော, လိမ္မော်, မင်္ဂလာပါ, ပါ/ပေါ etc.). Test source was in the scratch dir, not saved in the repo.
- KeyMagic user files removed and KeyMagic input source disabled.

## Done but NOT verified at runtime
- Dual modes "MBoard English" (EN) and "MBoard မြန်မာ" (မြ) declared in Info.plist ComponentInputModeDict. Last check showed only com.jeffreythaw.inputmethod.MBoard as enabled, NOT the .English / .Burmese modes, even though TISEnableInputSource returned 0. Check System Settings > Keyboard > Input Sources, and fix Info.plist/registration if the modes do not appear.
- Shift+Space switch (client.selectMode) and setValue(forTag:) language detection: untested.
- English suggestions (SmartSuggester.englishSuggestions via NSSpellChecker + MBoardCore): untested in a real app. English mode only observes keys (returns false) and never inserts text itself.
- Masterpiece font bundled in Resources and registered at launch (CTFontManagerRegisterFontsForURL .process), used in CandidatesPanel. Popup rendering untested. Font default for typed text in other apps is NOT possible from an IME (the host app picks the font). Tell the user.
- Burmese ranking (rankScore in Completions.swift BurmeseWordList.matches), bigram next-word, expanded conversational list: untested for quality.
- AI suggestions (AISuggester.swift, Gemini or OpenAI-compatible): code only. Disabled by default. There is no API key. The user must paste one into ai-config.json or use menu "Configure AI Key…". Local Ollama qwen3:8b timed out (>5 s), so do not use it for live typing. Privacy guard skips text with digits/@/URLs. Confirm with the user before any text is sent to a cloud API.

## Known risks / TODO
1. Confirm both modes appear and switch. If TIS refuses nested modes, fall back to a single mode with an in-app EN/မြ toggle (Shift+Space already coded).
2. Test in Chrome, Word, Excel, Thunderbird, Notes: marked text, Tab/Enter/arrow handling, popup position (caretScreenRect).
3. Add a small saved test target for PyidaungsuKeyMap + BurmeseComposition (the earlier tests are not in the repo).
4. KeyMagic.app still in /Library/Input Methods/ (needs the user's sudo): `sudo rm -rf "/Library/Input Methods/KeyMagic.app" && sudo pkgutil --forget org.keymagic.pkg.app && sudo pkgutil --forget org.keymagic.resources`
5. Candidate rules: Tab accepts the first suggestion, Up/Down + Enter selects, Esc dismisses. Plain Enter must not be hijacked.

## Rules to respect
- Do not touch the Obsidian vault or WE Engineering files. Do not delete anything outside ~/100x-lab/mboard-mac without asking.
- The user writes Burmese: reply in Burmese with English technical terms.

## Updates
- **2 Dec 2026**: Option (b) chosen — dead multi-mode code (`englishModeID`, `burmeseModeID`, `setValue(forTag:)`) removed; single-mode (`com.jeffreythaw.inputmethod.MBoard`) + in-app `Shift+Space` toggle kept.
- **2 Dec 2026 (later)**: Restored real TSM modes for **system Input menu icons only** — `ComponentInputModeDict` + `MBoardMY.tiff` (M) / `MBoardEN.tiff` (E); in-app language still toggled via ⇧Space, which now also `selectMode`s so the menu icon flips. `ModeNameVisible` forced off on install.

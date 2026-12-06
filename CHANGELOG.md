# Changelog

## Unreleased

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

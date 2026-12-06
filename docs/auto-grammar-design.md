# Auto Grammar — design (as built)

**Ask:** while typing everyday messages casually, get a professional, grammar-corrected version automatically — not next-word suggestions.
**Owner decision:** sending finished sentences from allowed apps to Gemini is accepted.
**Status:** implemented on `feature/auto-grammar`; needs a macOS build and per-app manual checks before merge.

## 1. Behaviour

1. User finishes a sentence with `။ . ? ! …` in an app that is on the Auto Grammar allowlist.
2. After `autoGrammarIdleMs` (default 1200 ms) with no keystroke, MBoard reads the text just before the caret and extracts **only the last sentence**.
3. Guards run (below). If any fails, nothing is sent and nothing is shown.
4. One masked request → `{"corrected","changed","source_lang"}`.
5. If the result is a real, validated change, **one** candidate row appears (`✦ Grammar ⇥`).
6. **Tab** replaces the sentence; **Esc** dismisses; **any other key** dismisses and is typed normally. **Enter is never an accept key** (it sends chat messages).

## 2. Decisions and why

| Decision | Why | Code |
|---|---|---|
| Read the sentence from the host (`attributedSubstring` window before the caret); no IME-only sentence buffer | Replacement needs the host range anyway. If the host cannot expose its text, we cannot verify a replace, so sending would be pointless | `AutoGrammarController.fire` |
| Unreadable host → no send; 3 consecutive read/replace aborts in one app → suppressed for the session | Opaque hosts (some Electron/web fields) fail silently instead of burning quota | `AutoGrammarAppHealth` |
| Replace only via `AutoGrammarReplace.verifiedRange`: no selection, caret exactly at the sentence end, host text at the range == original sentence. Otherwise insert **nothing** | The sentence is already committed; Rewrite's blind caret-insert fallback would duplicate it | `AutoGrammarReplace`, `AutoGrammarController.accept` |
| Tab is consumed only when `canAcceptNow` is true; otherwise the row is dismissed and Tab passes to the host | Tab must keep working for indentation / field navigation | `MBoardInputController.handle` |
| Every keyDown bumps a generation token; responses carrying an old token are dropped; caret position is re-checked before showing | Keystrokes, focus change, mode switch, and mouse clicks must win over a late response | `AutoGrammarGeneration` |
| Allowlist empty = no app (stricter than Rewrite's allow-all); deny list always wins | Automatic sending needs explicit per-app consent | `RewriteConfig.isAutoGrammarAllowed` |
| Secure Input checked before any host read; then `@`/URL/path/secret/length via `RewriteMasking.blockReason`; then local Romanized skip; then rate limit | Same guards as Rewrite, in privacy order | `AutoGrammarGate.preRead/evaluate` |
| Romanized Burmese skipped locally and the prompt returns `changed:false` for it | Auto mode never converts script under the user's fingers | `AutoGrammarSentence.looksRomanizedBurmese` |
| Validators: `{N#}/{T#}` exact counts, `{C#}` ≥, no invented ids, no Zawgyi-range scalars, ≤ 3× length; whitespace-only differences hidden | Reuses Rewrite's checks; punctuation/particle fixes still count as changes | `AutoGrammarDecision` |
| Placeholders restored to the user's exact surface text (e.g. `09-123-4567`, `5 pm`, Myanmar digits) | Rewrite's re-rendering would normalise numbers inside the user's own sentence | `AutoGrammarSurface` |
| Separate `Task` from `AISuggester`'s live-completion task | Live ✦ completions cancel their own task on every key; the two must not cancel each other | `AutoGrammarController` |
| No pause hotkey in this pass | The menu toggle already pauses; one less global shortcut to collide with | — |

## 3. What leaves the machine (per request)

- The prompt (fixed text) and **one masked sentence** (≤ `maxSourceScalars`, default 500 Unicode scalars).
- Not sent: the rest of the document, the clipboard, the app name or bundle id, learned words, style profile.
- Provider terms apply. On Gemini's free/unpaid quota, Google's terms allow submitted text to be used to improve its products and reviewed by humans; billing-enabled keys are not used that way. *(README sentence marked "pending owner confirmation".)*

## 4. Config (`rewrite-config.json`, all optional)

| Key | Default | Notes |
|---|---|---|
| `autoGrammarEnabled` | `false` | Menu: **Auto Grammar (opt-in)** |
| `autoGrammarAllowedBundleIDs` | `[]` | Empty = no app. Menu: **Allow Auto Grammar in <app>** |
| `autoGrammarIdleMs` | `1200` | Clamped 400–10000 |
| `autoGrammarMaxPerMinute` | `6` | Clamped 0–30 (0 = never) |

Existing keys reused: `deniedBundleIDs`, `maxSourceScalars`, `customMaskTerms`, `professionalRegister`, `maxTokens`, `requestTimeoutSeconds`.

## 5. Counters (numbers only, `UserDefaults`, prefix `autoGrammarCounter.`)

`sent`, `accepted`, `dismissed`, `skippedGuard`, `badResponse`, `noChange`, `abortedRead`, `abortedReplace`, `requestFailed`.
Read them with `defaults read com.jeffreythaw.inputmethod.MBoard | grep autoGrammar`. A high `abortedRead`/`abortedReplace` for an app means that host does not expose its text reliably.

## 6. Tests

`Tests/AutoGrammarTests.swift` (Foundation-only, runs on Linux and in `./run_tests.sh`): shipped defaults send nothing; legacy JSON decodes safely; allow/deny policy; clamps; sentence extraction (EN/MM, decimals, newlines, quotes, terminator runs); Romanized detection; gate order; rate limiter; stale-generation guard; parser; decision; surface restore; verified replace refuses every unsafe case; app health; prompt content; prompt wraps every golden-set draft.

Not covered by unit tests: IMK host behaviour, the candidate panel, timing. Those need the manual checklist.

## 7. Manual checklist (after installing on a Mac)

Turn on **Auto Grammar (opt-in)**, then in each app **Allow Auto Grammar in <app>**.

| # | App | Do | Expect |
|---|---|---|---|
| 1 | TextEdit | `can u send me the report asap.` then wait | One `✦ Grammar ⇥` row; Tab replaces the sentence only |
| 2 | Notes | Burmese: `ဖိုင်ပို့ပေးပါဦး မရောက်သေးဘူး။` then wait | One row; Tab replaces; no `ကျွန်တော်/ရှင်` added |
| 3 | Any | Type a sentence, click elsewhere before the row appears | No row |
| 4 | Any | Row showing → type a letter | Row gone, letter typed |
| 5 | Any | Row showing → click into the middle of the text → Tab | Row dismissed, Tab goes to the app, text unchanged |
| 6 | Any | Row showing → Enter | Row dismissed, Enter goes to the app |
| 7 | Any | Sentence already correct | No row |
| 8 | Any | `call me at 09-123-4567 by 5 pm pls.` | Row keeps `09-123-4567` and `5 pm` exactly |
| 9 | Any | Sentence with an email / URL | No row (not sent) |
| 10 | Password field | Type `.` | No row (Secure Input) |
| 11 | App not allowed | Type a sentence | No row |
| 12 | WhatsApp, Telegram, Chrome, Safari, Word, Slack, Thunderbird | 1 and 5 in each | Record per app: row appears? Tab replaces correctly? |
| 13 | Any | 7 sentences inside one minute | At most 6 requests (`autoGrammarCounter.sent`) |

## 8. Known risks

- Hosts that report wrong UTF-16 ranges could make the verify step fail (safe: nothing inserted) — or, in theory, pass on a matching but different span. The check requires the caret to sit exactly at the end of the recorded range, which makes that unlikely.
- English sentence boundaries use simple rules; `Mr. Tan came.` may be read as `Tan came.`. The correction then only covers that part.
- Myanmar text costs more tokens per character; long sentences hit `maxSourceScalars` sooner and are skipped.
- Quota: up to `autoGrammarMaxPerMinute` extra requests per minute on top of Rewrite / ✦ completions.

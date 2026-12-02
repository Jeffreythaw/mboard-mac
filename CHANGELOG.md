# Changelog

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

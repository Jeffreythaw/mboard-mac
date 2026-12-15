# Reporting a security issue

Please report security problems privately. On GitHub, open this repository's **Security** tab and choose **Report a vulnerability**. If that option is not shown, open an issue that says only that you have a security report, and the maintainer will arrange a private channel. Do not post details publicly.

## In scope

- Typed text, learned words or clipboard contents leaking to a file, log, another app or the network.
- Text sent off the Mac when the feature in use should stay local. Examples: Local Translate, the AI Writing panel, or cloud features with no API key configured.
- Text read or sent while Secure Input is on, or in an app on the deny list (Keychain Access, Passwords, password managers).
- MBoard replacing or inserting text outside the selection or line it previewed.
- Model, helper or update integrity: a download or update that installs without matching its pinned SHA-256, or a way to make MBoard run a different helper binary.
- API keys exposed outside `ai-config.json`.

## What to include

- MBoard version (the first line of the MBoard menu, e.g. **MBoard 0.7.2 (29)**), macOS version, and Mac model (Apple silicon or Intel).
- The host app and its version.
- Steps that reproduce the problem, using invented text.

Do not include real messages, passwords, API keys, or signing files.

Ordinary typing, suggestion or translation-quality problems can go in a normal issue.

# Update signing (Ed25519)

The in-app updater already checks a SHA-256 file, but that file is published in the same
GitHub Release as the zip. Anyone who can publish a release (a stolen GitHub token, a
compromised account) can publish a matching checksum. Because MBoard is an input method
that sees every keystroke, updates are also signed with an Ed25519 key that only the owner
holds. This works without a paid Apple Developer account.

## One-time setup

1. On your Mac, generate a key pair:
   ```zsh
   swift scripts/update-signing.swift generate
   ```
2. Save the **PRIVATE** value somewhere safe (password manager) and add it as a GitHub
   Actions secret named `MBOARD_UPDATE_PRIVATE_KEY`
   (repo → Settings → Secrets and variables → Actions). Never commit it.
3. Paste the **PUBLIC** value into `MBoard/Info.plist` → `MBoardUpdatePublicKey` and commit.
4. Release as usual. `release.yml` (and `release.sh` with `MBOARD_UPDATE_PRIVATE_KEY`
   exported) writes `MBoard-vX.Y.Z.zip.sig` and uploads it with the zip.

## Behaviour

- `MBoardUpdatePublicKey` empty: updater behaves as before (HTTPS + SHA-256 only).
- `MBoardUpdatePublicKey` set: the updater downloads `*.zip.sig` and verifies it over the
  zip bytes before unzipping. A missing or invalid signature aborts the install and leaves
  the current app untouched. Releases without a `.sig` open the release page instead.
- The first build that ships the key is still installed by the previous (unsigned) updater.
  Every update after it must be signed.
- Release scripts refuse to publish when the app ships a public key but the private key
  is missing, so a release can never lock users out of updates.

## Lost key

Generate a new pair, ship the new public key in a release, and ask users to install that
release once by hand (`.pkg` or `install.sh`); the in-app updater cannot accept it.

import CryptoKit
import Foundation

/// Ed25519 signature check for in-app updates.
///
/// The SHA-256 file sits in the same GitHub Release as the zip, so it only proves the
/// download was not corrupted: anyone who can publish a release can publish a matching
/// checksum. An Ed25519 signature made with a private key that never leaves the owner's
/// machine / CI secret proves the zip was built by the owner. The public key ships in
/// Info.plist (`MBoardUpdatePublicKey`, base64 of the 32 raw bytes). When that key is set
/// the updater refuses any release without a valid `.sig` asset (fail closed).
enum UpdateSignature {
    static let infoPlistKey = "MBoardUpdatePublicKey"

    /// Public key from a bundle's Info.plist, or nil when signing is not set up yet.
    static func configuredPublicKey(in bundle: Bundle = .main) -> Curve25519.Signing.PublicKey? {
        guard let raw = bundle.object(forInfoDictionaryKey: infoPlistKey) as? String else { return nil }
        return publicKey(fromBase64: raw)
    }

    static func publicKey(fromBase64 raw: String) -> Curve25519.Signing.PublicKey? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = Data(base64Encoded: trimmed), data.count == 32 else { return nil }
        return try? Curve25519.Signing.PublicKey(rawRepresentation: data)
    }

    /// Parses a `.sig` asset: base64 signature, optionally followed by whitespace / a file name.
    static func parseSignature(from text: String) -> Data? {
        guard let token = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
            .first,
              let data = Data(base64Encoded: String(token)),
              data.count == 64 else { return nil }
        return data
    }

    static func isValid(signature: Data, for payload: Data, publicKey: Curve25519.Signing.PublicKey) -> Bool {
        publicKey.isValidSignature(signature, for: payload)
    }
}

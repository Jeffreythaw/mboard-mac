import CryptoKit
import Foundation

@main struct UpdateSignatureTests {
    static func main() {
        var fails = 0
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            print(ok ? "PASS" : "FAIL", name, detail.isEmpty ? "" : "-> \(detail)")
            if !ok { fails += 1 }
        }

        let priv = Curve25519.Signing.PrivateKey()
        let pubB64 = priv.publicKey.rawRepresentation.base64EncodedString()
        let payload = Data("MBoard.zip bytes".utf8)
        let sig = try! priv.signature(for: payload)
        let sigText = sig.base64EncodedString() + "  MBoard-v9.9.9.zip\n"

        let pub = UpdateSignature.publicKey(fromBase64: " \(pubB64)\n")
        check("public key parses (trimmed)", pub != nil)
        check("empty key = not configured", UpdateSignature.publicKey(fromBase64: "  ") == nil)
        check("short key rejected", UpdateSignature.publicKey(fromBase64: Data(repeating: 1, count: 16).base64EncodedString()) == nil)
        check("garbage key rejected", UpdateSignature.publicKey(fromBase64: "not-base64!") == nil)

        let parsed = UpdateSignature.parseSignature(from: sigText)
        check("signature parses with trailing file name", parsed == sig)
        check("bad signature text rejected", UpdateSignature.parseSignature(from: "abc") == nil)
        check("empty signature text rejected", UpdateSignature.parseSignature(from: "\n") == nil)

        if let pub, let parsed {
            check("valid signature verifies", UpdateSignature.isValid(signature: parsed, for: payload, publicKey: pub))
            var tampered = payload
            tampered.append(0)
            check("tampered payload fails", !UpdateSignature.isValid(signature: parsed, for: tampered, publicKey: pub))
            let other = Curve25519.Signing.PrivateKey().publicKey
            check("other key fails", !UpdateSignature.isValid(signature: parsed, for: payload, publicKey: other))
        }

        precondition(fails == 0, "\(fails) update signature test(s) failed")
        print("All update signature tests passed")
    }
}

// Ed25519 keys and signatures for MBoard in-app updates (CryptoKit; macOS only).
//
//   swift scripts/update-signing.swift generate
//       Prints a new private key (keep secret: GitHub secret MBOARD_UPDATE_PRIVATE_KEY / password
//       manager) and the public key (paste into MBoard/Info.plist → MBoardUpdatePublicKey).
//   MBOARD_UPDATE_PRIVATE_KEY=... swift scripts/update-signing.swift sign <file>
//       Writes <file>.sig (base64 signature + file name).
//   swift scripts/update-signing.swift verify <file> <public-key-base64>
import CryptoKit
import Foundation

func fail(_ msg: String) -> Never {
    FileHandle.standardError.write(Data((msg + "\n").utf8))
    exit(1)
}

let args = CommandLine.arguments
guard args.count >= 2 else { fail("usage: update-signing.swift generate | sign <file> | verify <file> <pubkey>") }

switch args[1] {
case "generate":
    let key = Curve25519.Signing.PrivateKey()
    print("PRIVATE (secret, never commit): \(key.rawRepresentation.base64EncodedString())")
    print("PUBLIC  (Info.plist MBoardUpdatePublicKey): \(key.publicKey.rawRepresentation.base64EncodedString())")
case "sign":
    guard args.count >= 3 else { fail("usage: sign <file>") }
    guard let b64 = ProcessInfo.processInfo.environment["MBOARD_UPDATE_PRIVATE_KEY"],
          let raw = Data(base64Encoded: b64.trimmingCharacters(in: .whitespacesAndNewlines)),
          let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else {
        fail("MBOARD_UPDATE_PRIVATE_KEY is missing or invalid")
    }
    let url = URL(fileURLWithPath: args[2])
    guard let data = try? Data(contentsOf: url) else { fail("cannot read \(args[2])") }
    guard let sig = try? key.signature(for: data) else { fail("signing failed") }
    let out = sig.base64EncodedString() + "  " + url.lastPathComponent + "\n"
    do { try out.write(toFile: args[2] + ".sig", atomically: true, encoding: .utf8) } catch { fail("cannot write .sig: \(error)") }
    print("Wrote \(args[2]).sig")
case "verify":
    guard args.count >= 4 else { fail("usage: verify <file> <pubkey>") }
    guard let pubRaw = Data(base64Encoded: args[3]),
          let pub = try? Curve25519.Signing.PublicKey(rawRepresentation: pubRaw) else { fail("bad public key") }
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: args[2])),
          let sigText = try? String(contentsOfFile: args[2] + ".sig", encoding: .utf8),
          let token = sigText.split(whereSeparator: { $0.isWhitespace }).first,
          let sig = Data(base64Encoded: String(token)) else { fail("cannot read file or .sig") }
    if pub.isValidSignature(sig, for: data) { print("OK: signature valid") } else { fail("INVALID signature") }
default:
    fail("unknown command \(args[1])")
}

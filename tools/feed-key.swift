// The engine feed's Ed25519 signing key, kept in the login Keychain of the publisher's Mac.
//
//   swift tools/feed-key.swift generate          creates the key (once) and prints the public key
//   swift tools/feed-key.swift public            prints the public key
//   swift tools/feed-key.swift sign <file>       writes <file>.sig (base64 signature)
//
// The private key never leaves the Keychain except into this process's memory, and is never
// printed or passed on a command line.
import CryptoKit
import Foundation
import Security

let service = "carafe-engine-feed"
let account = "signing"

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

func storedKey() -> Curve25519.Signing.PrivateKey? {
    let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
        kSecAttrAccount as String: account, kSecReturnData as String: true
    ]
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let data = item as? Data else { fail("Keychain read failed (\(status))") }
    guard let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: data) else { fail("stored key is invalid") }
    return key
}

let arguments = CommandLine.arguments.dropFirst()
switch arguments.first {
case "generate":
    if storedKey() != nil { fail("a key already exists in the Keychain; not replacing it") }
    let key = Curve25519.Signing.PrivateKey()
    let item: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
        kSecAttrAccount as String: account, kSecValueData as String: key.rawRepresentation,
        kSecAttrLabel as String: "Carafe engine feed signing key"
    ]
    let status = SecItemAdd(item as CFDictionary, nil)
    guard status == errSecSuccess else { fail("Keychain write failed (\(status))") }
    print(key.publicKey.rawRepresentation.base64EncodedString())
case "public":
    guard let key = storedKey() else { fail("no key in the Keychain; run generate first") }
    print(key.publicKey.rawRepresentation.base64EncodedString())
case "sign":
    guard let path = arguments.dropFirst().first else { fail("usage: sign <file>") }
    guard let key = storedKey() else { fail("no key in the Keychain; run generate first") }
    let url = URL(fileURLWithPath: path)
    guard let data = try? Data(contentsOf: url) else { fail("can't read \(path)") }
    guard let signature = try? key.signature(for: data) else { fail("signing failed") }
    guard key.publicKey.isValidSignature(signature, for: data) else { fail("signature didn't verify") }
    try! Data((signature.base64EncodedString() + "\n").utf8).write(to: url.appendingPathExtension("sig"))
    print("wrote \(path).sig")
default:
    fail("usage: feed-key.swift generate | public | sign <file>")
}

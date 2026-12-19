// Prepare the update key in a private runner directory. Only the public key
// goes to stdout. Rehearsals get a fresh key that cannot sign public updates.
import CryptoKit
import Foundation

let key: Curve25519.Signing.PrivateKey
if CommandLine.arguments[1] == "rehearsal" {
    key = Curve25519.Signing.PrivateKey()
} else {
    guard CommandLine.arguments[1] == "release",
          let secret = ProcessInfo.processInfo.environment["SPARKLE_PRIVATE_KEY"],
          let seed = Data(base64Encoded: secret), seed.count == 32 else {
        FileHandle.standardError.write(Data("::error::Expected a Sparkle 2 signing seed in SPARKLE_PRIVATE_KEY\n".utf8))
        exit(1)
    }
    key = try Curve25519.Signing.PrivateKey(rawRepresentation: seed)
}
try key.rawRepresentation.base64EncodedData().write(
    to: URL(fileURLWithPath: CommandLine.arguments[2]), options: .withoutOverwriting)
print(key.publicKey.rawRepresentation.base64EncodedString())

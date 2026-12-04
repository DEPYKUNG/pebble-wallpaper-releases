import CryptoKit
import Foundation

let arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.count >= 3, arguments.count % 2 == 1,
      let publicKey = Data(base64Encoded: arguments[0]),
      let verifier = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey) else {
    exit(2)
}

for position in stride(from: 1, to: arguments.count, by: 2) {
    let url = URL(fileURLWithPath: arguments[position])
    guard let data = try? Data(contentsOf: url),
          let signature = Data(base64Encoded: arguments[position + 1]),
          verifier.isValidSignature(signature, for: data) else {
        FileHandle.standardError.write(Data("Invalid Ed25519 signature for \(url.lastPathComponent)\n".utf8))
        exit(1)
    }
}

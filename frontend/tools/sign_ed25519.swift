// Makes an Ed25519 key pair, or signs a file, with macOS's own CryptoKit. Used by tools/custom_engine.py. verify_ed25519.swift checks a signature.
//   swift sign_ed25519.swift keygen         prints the private and the public half, one line each: base64 of the 32 raw bytes
//   swift sign_ed25519.swift sign <file>    reads the private half from standard input, prints the detached signature: base64 of its 64 bytes
// Exit 2: wrong arguments, an unreadable file or a malformed key. The private half is never an argument: other processes can read those.
import CryptoKit
import Foundation

let args = CommandLine.arguments
if args.count == 2, args[1] == "keygen" {
    let key = Curve25519.Signing.PrivateKey()
    print(key.rawRepresentation.base64EncodedString())
    print(key.publicKey.rawRepresentation.base64EncodedString())
} else if args.count == 3, args[1] == "sign", let line = readLine(), let raw = Data(base64Encoded: line),
          let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw),
          let file = FileManager.default.contents(atPath: args[2]), let signature = try? key.signature(for: file) {
    print(signature.base64EncodedString())
} else {
    FileHandle.standardError.write(Data("usage: sign_ed25519.swift keygen | sign <file> (the private key on standard input)\n".utf8))
    exit(2)
}

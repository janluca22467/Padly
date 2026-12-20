import CryptoKit
import Foundation
import Security

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func run(_ tool: String, _ arguments: [String]) throws {
    let process = Process()
    process.executableURL = URL(filePath: tool)
    process.arguments = arguments
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { fail("\(tool) ist fehlgeschlagen.") }
}

func signingKey() -> Curve25519.Signing.PrivateKey {
    let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "de.janluca.padly.signing", kSecAttrAccount as String: "publisher", kSecReturnData as String: true]
    var result: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data,
          let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: data) else { fail("Der Signierschlüssel fehlt im Schlüsselbund.") }
    return key
}

let manager = FileManager.default
let root = URL(filePath: manager.currentDirectoryPath, directoryHint: .isDirectory)
let work = URL.temporaryDirectory.appending(path: "padly-release-\(UUID().uuidString)", directoryHint: .isDirectory)
defer { try? manager.removeItem(at: work) }

try run("/usr/bin/xcodebuild", ["-quiet", "-project", root.appending(path: "Padly.xcodeproj").path, "-scheme", "Padly", "-configuration", "Release", "-derivedDataPath", work.path, "OTHER_SWIFT_FLAGS=$(inherited) -file-prefix-map \"\(root.path)=Padly\"", "DEPLOYMENT_POSTPROCESSING=YES", "STRIP_INSTALLED_PRODUCT=YES", "STRIP_STYLE=all", "clean", "build"])
let app = work.appending(path: "Build/Products/Release/Padly.app")
guard let info = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist")), let version = info["CFBundleShortVersionString"] as? String else { fail("Die Version ließ sich nicht lesen.") }

let target = root.appending(path: "dist/release", directoryHint: .isDirectory)
try manager.createDirectory(at: target, withIntermediateDirectories: true)
let archive = target.appending(path: "Padly-\(version).zip")
try? manager.removeItem(at: archive)
try run("/usr/bin/ditto", ["-c", "-k", "--norsrc", "--noextattr", "--keepParent", app.path, archive.path])

let digest = SHA256.hash(data: try Data(contentsOf: archive)).map { String(format: "%02x", $0) }.joined()
let signature = try signingKey().signature(for: Data("padly-app\n\(version)\n\(digest)".utf8)).base64EncodedString()
var release = ["version": version, "file": archive.lastPathComponent, "sha256": digest, "signature": signature]
if let notes = CommandLine.arguments.dropFirst().first { release["notes"] = notes }
try JSONSerialization.data(withJSONObject: release, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]).write(to: target.appending(path: "update.json"))
print("Fertig: dist/release/\(archive.lastPathComponent) und dist/release/update.json")

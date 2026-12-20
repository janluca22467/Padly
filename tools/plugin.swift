import CryptoKit
import Foundation
import Security

let service = "de.janluca.padly.signing"
let account = "publisher"

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func signingKey() -> Curve25519.Signing.PrivateKey {
    let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    var request = query
    request[kSecReturnData as String] = true
    var result: CFTypeRef?
    let status = SecItemCopyMatching(request as CFDictionary, &result)
    if status == errSecSuccess, let data = result as? Data, let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: data) {
        return key
    }
    guard status == errSecItemNotFound else { fail("Schlüsselbund nicht lesbar: \(status)") }
    let key = Curve25519.Signing.PrivateKey()
    var item = query
    item[kSecValueData as String] = key.rawRepresentation
    item[kSecAttrLabel as String] = "Padly Plugin-Signierschlüssel"
    let added = SecItemAdd(item as CFDictionary, nil)
    guard added == errSecSuccess else { fail("Schlüssel nicht speicherbar: \(added)") }
    return key
}

func hex(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

func build(_ source: URL, _ target: URL) throws -> ([String: Any], Data) {
    let manager = FileManager.default
    let staging = URL.temporaryDirectory.appending(path: "padplug-\(UUID().uuidString)")
    try manager.createDirectory(at: staging, withIntermediateDirectories: true)
    defer { try? manager.removeItem(at: staging) }
    var hashes: [String: String] = [:]
    for path in manager.enumerator(atPath: source.path)?.compactMap({ $0 as? String }).sorted() ?? [] {
        let url = source.appending(path: path)
        var isFolder: ObjCBool = false
        manager.fileExists(atPath: url.path, isDirectory: &isFolder)
        if isFolder.boolValue || ["manifest.json", "signature.json", ".DS_Store"].contains(url.lastPathComponent) { continue }
        let data = try Data(contentsOf: url)
        hashes[path] = hex(data)
        let copy = staging.appending(path: path)
        try manager.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: copy)
    }
    guard var manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: source.appending(path: "manifest.json"))) as? [String: Any] else { fail("manifest.json ist ungültig.") }
    manifest["files"] = hashes
    let encoded = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    try encoded.write(to: staging.appending(path: "manifest.json"))
    let key = signingKey()
    let signature = [
        "publicKey": key.publicKey.rawRepresentation.base64EncodedString(),
        "signature": try key.signature(for: encoded).base64EncodedString()
    ]
    try JSONSerialization.data(withJSONObject: signature, options: [.sortedKeys, .withoutEscapingSlashes]).write(to: staging.appending(path: "signature.json"))
    try? manager.removeItem(at: target)
    let zip = Process()
    zip.executableURL = URL(filePath: "/usr/bin/zip")
    zip.currentDirectoryURL = staging
    zip.arguments = ["-q", "-X", "-r", target.path, "."]
    try zip.run()
    zip.waitUntilExit()
    guard zip.terminationStatus == 0 else { fail("Packen fehlgeschlagen.") }
    return (manifest, try Data(contentsOf: target))
}

let arguments = Array(CommandLine.arguments.dropFirst())
let base = URL(filePath: FileManager.default.currentDirectoryPath, directoryHint: .isDirectory)

switch arguments.first {
case "public-key":
    print(signingKey().publicKey.rawRepresentation.base64EncodedString())
case "build" where arguments.count == 3:
    let target = URL(filePath: arguments[2], relativeTo: base).absoluteURL
    _ = try build(URL(filePath: arguments[1], relativeTo: base).absoluteURL, target)
    print(target.path)
case "library" where arguments.count == 2:
    let root = URL(filePath: arguments[1], relativeTo: base).absoluteURL
    var entries: [[String: Any]] = []
    for name in try FileManager.default.contentsOfDirectory(atPath: root.appending(path: "plugins").path).sorted() where !name.hasPrefix(".") {
        let (manifest, data) = try build(root.appending(path: "plugins/\(name)"), root.appending(path: "packages/\(name).padplug"))
        var entry: [String: Any] = [
            "id": manifest["id"] ?? "",
            "name": manifest["name"] ?? "",
            "version": manifest["version"] ?? "",
            "description": manifest["description"] ?? "",
            "package": "packages/\(name).padplug",
            "sha256": hex(data)
        ]
        if FileManager.default.fileExists(atPath: root.appending(path: "images/\(name).png").path) {
            entry["image"] = "images/\(name).png"
        }
        entries.append(entry)
    }
    try JSONSerialization.data(withJSONObject: ["plugins": entries], options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]).write(to: root.appending(path: "index.json"))
    print("\(entries.count) Plugins")
default:
    fail("Aufruf: swift tools/plugin.swift public-key | build <ordner> <ziel.padplug> | library <ordner>")
}

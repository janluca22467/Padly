import Foundation

@main
enum Launcher {
    static func main() {
        if CommandLine.arguments.contains(PluginWorker.argument) {
            PluginWorker.run()
        } else if let index = CommandLine.arguments.firstIndex(of: "--check-plugin"), CommandLine.arguments.count > index + 1 {
            check(URL(filePath: CommandLine.arguments[index + 1]))
        } else {
            PadlyApp.main()
        }
    }

    private static func check(_ url: URL) -> Never {
        do {
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
            let package = try PluginPackage.open(url, appVersion: version)
            let signature = switch package.signature {
            case .trusted: "Schlüssel der Bibliothek"
            case .unknown(let fingerprint): "eigener Schlüssel \(fingerprint)"
            case .unsigned: "ohne Signatur"
            }
            print("Padly akzeptiert \(package.manifest.name) \(package.manifest.version), Signatur: \(signature)")
            exit(0)
        } catch {
            print("Padly lehnt das Paket ab: \(error.localizedDescription)")
            exit(1)
        }
    }
}

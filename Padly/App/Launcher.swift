import Foundation

@main
enum Launcher {
    static func main() {
        if CommandLine.arguments.contains(PluginWorker.argument) {
            PluginWorker.run()
        } else {
            PadlyApp.main()
        }
    }
}

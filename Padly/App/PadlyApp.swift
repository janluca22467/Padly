import SwiftUI

struct PadlyApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra("Padly", systemImage: "square.grid.3x2.fill") {
            MenuView(model: delegate.model, windows: delegate.windows)
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static var isTesting: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    lazy var model = AppModel()
    lazy var windows = WindowPresenter(model: model)

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !Self.isTesting else { return }
        model.start()
        if !model.hasFinishedOnboarding { windows.showOnboarding() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard !Self.isTesting else { return }
        model.plugins.stopAll()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first(where: { $0.pathExtension == "padplug" }) else { return }
        model.selectedTab = "plugins"
        model.pendingPluginURL = url
        windows.showMain()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        windows.showMain()
        return false
    }
}

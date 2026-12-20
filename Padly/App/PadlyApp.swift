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
        model.updates.confirm = { [weak self] release in self?.askToUpdate(release) ?? false }
        model.updates.finishInstall = { app in
            try? AppUpdater.relaunch(app)
            NSApp.terminate(nil)
        }
        model.start()
        if !model.hasFinishedOnboarding { windows.showOnboarding() }
    }

    private func askToUpdate(_ release: AppRelease) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Padly \(release.version) ist verfügbar"
        let notes = release.notes.map { "\n\n" + String($0.prefix(600)) } ?? ""
        alert.informativeText = "Du hast Version \(model.updates.appVersion). Jetzt aktualisieren? Padly sichert die bisherige App und startet neu.\(notes)"
        alert.addButton(withTitle: "Aktualisieren")
        alert.addButton(withTitle: "Später")
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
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

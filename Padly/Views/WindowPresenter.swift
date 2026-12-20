import AppKit
import SwiftUI

@MainActor
final class WindowPresenter {
    private let model: AppModel
    private var main: NSWindow?
    private var onboarding: NSWindow?

    init(model: AppModel) {
        self.model = model
    }

    func showMain() {
        let window = main ?? makeWindow("Padly", size: NSSize(width: 980, height: 640), resizable: true, content: MainView(model: model))
        main = window
        present(window)
    }

    func showOnboarding() {
        let view = OnboardingView(model: model) { [weak self] in
            self?.model.hasFinishedOnboarding = true
            self?.onboarding?.close()
        }
        let window = onboarding ?? makeWindow("Willkommen bei Padly", size: NSSize(width: 520, height: 460), resizable: false, content: view)
        onboarding = window
        present(window)
    }

    private func makeWindow(_ title: String, size: NSSize, resizable: Bool, content: some View) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: content))
        window.title = title
        window.styleMask = resizable ? [.titled, .closable, .miniaturizable, .resizable] : [.titled, .closable]
        window.setContentSize(size)
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }

    private func present(_ window: NSWindow) {
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}

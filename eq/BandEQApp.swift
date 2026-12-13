import SwiftUI
import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = EQModel()
    let onboarding = OnboardingWindowController()

    override init() {
        super.init()
        model.onOpenSetup = { [weak self] in
            guard let self else { return }
            self.onboarding.show(model: self.model, startAtStep: 0)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if !model.hasCompletedOnboarding {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.onboarding.show(model: self.model, startAtStep: 0)
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            onboarding.show(model: model, startAtStep: model.hasCompletedOnboarding ? 2 : 0)
        }
        return true
    }
}

@main
struct BandEQApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("BandEQ", systemImage: "slider.vertical.3") {
            ContentView()
                .environmentObject(appDelegate.model)
                .frame(width: 380)
        }
        .menuBarExtraStyle(.window)
    }
}

import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: MainViewModel?
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        model?.writingFirmware == true ? .terminateCancel : .terminateNow
    }
}

@main
struct Flow84UtilityApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = MainViewModel()

    var body: some Scene {
        Window("Flow84 Utility", id: "main") {
            ContentView(model: model)
                .background(MainWindowLifecycle(locked: model.writingFirmware))
                .frame(minWidth: 516, minHeight: 540)
                .disabled(model.running)
                .onAppear {
                    delegate.model = model
                    model.monitor()
                }
        }
        .defaultSize(width: 570, height: 690)
        .commands {
            CommandGroup(replacing: .appTermination) {
                Button("Flow84 Utility 종료") { NSApp.terminate(nil) }.keyboardShortcut("q").disabled(
                    model.writingFirmware)
            }
        }
        .windowResizability(.contentMinSize)

        Window("진단", id: "diagnostics") {
            DiagnosticsView(model: model)
                .frame(minWidth: 480, minHeight: 360)
        }
        .defaultSize(width: 640, height: 520)
        .defaultLaunchBehavior(.suppressed)
    }
}

// Observe only the window hosting ContentView. SwiftUI retains its own window delegate.
private struct MainWindowLifecycle: NSViewRepresentable {
    let locked: Bool

    func makeNSView(context: Context) -> Observer { Observer() }

    func updateNSView(_ view: Observer, context: Context) {
        view.locked = locked
    }

    final class Observer: NSView {
        var locked = false {
            didSet { if oldValue != locked { updateCloseButton() } }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self, name: NSWindow.willCloseNotification, object: nil)
            guard let window else { return }
            center.addObserver(self, selector: #selector(mainWindowClosing),
                               name: NSWindow.willCloseNotification, object: window)
            updateCloseButton()
        }

        private func updateCloseButton() {
            window?.standardWindowButton(.closeButton)?.isEnabled = !locked
        }

        @objc private func mainWindowClosing(_ note: Notification) {
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}

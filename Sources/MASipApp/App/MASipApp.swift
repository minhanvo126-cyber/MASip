import AppKit
import SwiftUI

@main
struct MASipApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup("MASip", id: "main") {
            MainWindowView(container: appDelegate.container)
                .frame(width: 330, height: 540)
                .background(
                    MainWindowAccessor { window in
                        appDelegate.registerMainWindow(window)
                    }
                )
                .onChange(of: appDelegate.container.settings.alwaysOnTop) { alwaysOnTop in
                    appDelegate.applyAlwaysOnTop(alwaysOnTop)
                }
        }
        .windowResizability(.contentSize)
        .defaultSize(width: 330, height: 540)
        .commands {
            CommandGroup(replacing: .appVisibility) {
                EmptyView()
            }

            CommandMenu(appDelegate.container.t("Call", vi: "Cuộc gọi")) {
                Button(appDelegate.container.t("Mute / Unmute Mic", vi: "Tắt / Bật Mic")) {
                    appDelegate.container.toggleMuteForActiveCall()
                }
                .keyboardShortcut("m", modifiers: .command)

                Button(appDelegate.container.t("Hold / Resume Call", vi: "Giữ / Tiếp tục cuộc gọi")) {
                    appDelegate.container.toggleHoldForActiveCall()
                }
                .keyboardShortcut("h", modifiers: .command)

                Button(appDelegate.container.t("Do Not Disturb (DND)", vi: "Không làm phiền (DND)")) {
                    appDelegate.container.toggleDND()
                }
                .keyboardShortcut("d", modifiers: .command)

                Button(appDelegate.container.t("Start / Stop Recording", vi: "Bật / Tắt Ghi âm")) {
                    appDelegate.container.toggleRecordingForActiveCall()
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            }

            CommandGroup(after: .sidebar) {
                Divider()
                ForEach(AppTab.allCases, id: \.self) { tab in
                    Button(tab.title(language: appDelegate.container.appLanguage)) {
                        appDelegate.container.selectedTab = tab
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(tab.rawValue)")), modifiers: .command)
                }
            }
        }
    }
}

private struct MainWindowAccessor: NSViewRepresentable {
    let onWindowAvailable: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { [weak view] in
            if let window = view?.window {
                onWindowAvailable(window)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { [weak nsView] in
            if let window = nsView?.window {
                onWindowAvailable(window)
            }
        }
    }
}

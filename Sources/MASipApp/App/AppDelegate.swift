import AppKit
import Foundation
import MASipCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, ObservableObject {
    let container = MASipContainer()

    private var menuBarController: MenuBarController?
    private weak var mainWindow: NSWindow?
    private var lastHandledURL: (value: String, timestamp: Date)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        container.onOpenMainWindow = { [weak self] in
            self?.showMainWindow()
        }
        container.onAlwaysOnTopChanged = { [weak self] enabled in
            self?.applyAlwaysOnTop(enabled)
        }

        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleGetURLEvent(_:withReplyEvent:)),
            forEventClass: AEEventClass(kInternetEventClass),
            andEventID: AEEventID(kAEGetURL)
        )

        menuBarController = MenuBarController(
            container: container,
            onToggleMainWindow: { [weak self] in
                self?.toggleMainWindow()
            },
            onShowMainWindow: { [weak self] in
                self?.showMainWindow()
            }
        )

        stripConflictingSystemMenuShortcuts()

        Task { @MainActor [weak self] in
            await self?.container.bootstrap()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            showMainWindow()
        }
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            dispatchIncomingURL(url)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        NSAppleEventManager.shared().removeEventHandler(
            forEventClass: AEEventClass(kInternetEventClass),
            andEventID: AEEventID(kAEGetURL)
        )
        container.shutdown()
    }

    func registerMainWindow(_ window: NSWindow) {
        if mainWindow !== window {
            mainWindow = window
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 330, height: 540))
            applyAlwaysOnTop(container.settings.alwaysOnTop)
            stripConflictingSystemMenuShortcuts()
        }
    }

    func applyAlwaysOnTop(_ enabled: Bool) {
        resolvedMainWindow()?.level = enabled ? .floating : .normal
    }

    func showMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let window = resolvedMainWindow() {
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            window.level = container.settings.alwaysOnTop ? .floating : .normal
            window.makeKeyAndOrderFront(nil)
        }
    }

    func toggleMainWindow() {
        if let window = resolvedMainWindow(), window.isVisible && !window.isMiniaturized {
            window.orderOut(nil)
        } else {
            showMainWindow()
        }
    }

    // MARK: - URL & Menu Helpers

    @objc private func handleGetURLEvent(_ event: NSAppleEventDescriptor, withReplyEvent replyEvent: NSAppleEventDescriptor) {
        guard let urlString = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
              let url = URL(string: urlString) else {
            return
        }
        dispatchIncomingURL(url)
    }

    private func dispatchIncomingURL(_ url: URL) {
        let now = Date()
        let raw = url.absoluteString
        if let last = lastHandledURL,
           last.value == raw,
           now.timeIntervalSince(last.timestamp) < 1.0 {
            return
        }
        lastHandledURL = (raw, now)
        container.handleIncomingURL(url)
    }

    private func resolvedMainWindow() -> NSWindow? {
        if let mainWindow {
            return mainWindow
        }
        let candidate = NSApp.windows.first { window in
            !(window is NSPanel) && window.canBecomeMain
        }
        if let candidate {
            registerMainWindow(candidate)
        }
        return candidate
    }

    private func stripConflictingSystemMenuShortcuts() {
        guard let mainMenu = NSApp.mainMenu else { return }
        for topItem in mainMenu.items {
            guard let submenu = topItem.submenu else { continue }
            for item in submenu.items {
                if item.action == #selector(NSWindow.performMiniaturize(_:))
                    && item.keyEquivalent.lowercased() == "m" {
                    item.keyEquivalent = ""
                }
                if item.action == #selector(NSApplication.hide(_:))
                    && item.keyEquivalent.lowercased() == "h" {
                    item.keyEquivalent = ""
                }
            }
        }
    }
}

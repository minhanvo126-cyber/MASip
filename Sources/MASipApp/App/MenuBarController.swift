import AppKit
import Combine
import Foundation
import MASipCore

@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private let container: MASipContainer
    private let statusItem: NSStatusItem
    private let onToggleMainWindow: () -> Void
    private let onShowMainWindow: () -> Void

    private var cancellables: Set<AnyCancellable> = []

    init(
        container: MASipContainer,
        onToggleMainWindow: @escaping () -> Void,
        onShowMainWindow: @escaping () -> Void
    ) {
        self.container = container
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.onToggleMainWindow = onToggleMainWindow
        self.onShowMainWindow = onShowMainWindow
        super.init()

        configureStatusItem()
        observeState()
        refreshAppearance()
    }

    deinit {
        cancellables.removeAll()
    }

    private func configureStatusItem() {
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(handleStatusBarClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.imagePosition = .imageLeft
        button.toolTip = "MASip"
    }

    private func observeState() {
        container.$accounts
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshAppearance() }
            .store(in: &cancellables)

        container.callManager.$registrationStates
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshAppearance() }
            .store(in: &cancellables)

        container.callManager.$isDNDEnabled
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshAppearance() }
            .store(in: &cancellables)

        container.callManager.$missedCallCount
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshAppearance() }
            .store(in: &cancellables)

        container.callManager.$activeAccountId
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshAppearance() }
            .store(in: &cancellables)

        container.callManager.$isGlobalMicMuted
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshAppearance() }
            .store(in: &cancellables)

        container.$settings
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshAppearance() }
            .store(in: &cancellables)
    }

    func refreshAppearance() {
        guard let button = statusItem.button else { return }
        let dotColor = resolvedStatusColor()
        let missedCount = container.callManager.missedCallCount

        button.image = makeStatusImage(dotColor: dotColor)
        if missedCount > 0 {
            button.title = " \(missedCount)"
            button.toolTip = container.t("MASip • \(missedCount) missed", vi: "MASip • \(missedCount) cuộc gọi nhỡ")
        } else {
            button.title = ""
            button.toolTip = "MASip"
        }
    }

    private func resolvedStatusColor() -> NSColor {
        let callManager = container.callManager
        if callManager.isDNDEnabled {
            return .systemPurple
        }

        let enabledAccounts = container.accounts.filter(\.isEnabled)
        guard !enabledAccounts.isEmpty else {
            return .systemRed
        }

        let states = enabledAccounts.map { callManager.registrationStates[$0.id] ?? .idle }
        if states.contains(where: { $0.isRegistered }) {
            return .systemGreen
        }
        if states.contains(where: {
            if case .registering = $0 { return true }
            return false
        }) {
            return .systemYellow
        }
        if states.contains(where: {
            if case .failed = $0 { return true }
            return false
        }) {
            return .systemRed
        }
        return .systemYellow
    }

    private func makeStatusImage(dotColor: NSColor) -> NSImage {
        let size = NSSize(width: 22, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            if let symbol = NSImage(
                systemSymbolName: "phone.fill",
                accessibilityDescription: "MASip"
            ) {
                let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
                    .applying(NSImage.SymbolConfiguration(hierarchicalColor: .labelColor))
                let configured = symbol.withSymbolConfiguration(config) ?? symbol
                let symbolSize = configured.size
                let drawRect = NSRect(
                    x: 1,
                    y: (size.height - symbolSize.height) / 2.0,
                    width: symbolSize.width,
                    height: symbolSize.height
                )
                configured.draw(in: drawRect)
            }

            let dotDiameter: CGFloat = 6.5
            let dotRect = NSRect(
                x: size.width - dotDiameter - 1,
                y: 2,
                width: dotDiameter,
                height: dotDiameter
            )
            let dotPath = NSBezierPath(ovalIn: dotRect)
            dotColor.setFill()
            dotPath.fill()

            NSColor.windowBackgroundColor.withAlphaComponent(0.7).setStroke()
            dotPath.lineWidth = 0.8
            dotPath.stroke()

            return true
        }
        image.isTemplate = false
        return image
    }

    @objc private func handleStatusBarClick(_ sender: Any?) {
        guard let event = NSApp.currentEvent else {
            onToggleMainWindow()
            return
        }

        let isRightClick = event.type == .rightMouseUp
            || (event.type == .leftMouseUp && event.modifierFlags.contains(.control))

        if isRightClick {
            presentContextMenu()
        } else {
            onToggleMainWindow()
        }
    }

    private func presentContextMenu() {
        guard let button = statusItem.button else { return }
        let menu = buildContextMenu()
        menu.delegate = self
        statusItem.menu = menu
        button.performClick(nil)
    }

    func menuDidClose(_ menu: NSMenu) {
        statusItem.menu = nil
    }

    private func buildContextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let headerItem = NSMenuItem(title: container.t("SIP Accounts", vi: "Tài khoản SIP"), action: nil, keyEquivalent: "")
        headerItem.isEnabled = false
        menu.addItem(headerItem)

        if container.accounts.isEmpty {
            let emptyItem = NSMenuItem(title: container.t("  No accounts", vi: "  Chưa có tài khoản"), action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            menu.addItem(emptyItem)
        } else {
            let activeId = container.activeAccount?.id
            for account in container.accounts {
                let state = container.callManager.registrationStates[account.id] ?? .idle
                let stateLabel = account.isEnabled ? state.displayText : container.t("Disabled", vi: "Đã tắt")
                let title = "  \(account.name) (\(stateLabel))"
                let item = NSMenuItem(
                    title: title,
                    action: #selector(selectAccountAction(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = account.id
                item.isEnabled = account.isEnabled
                item.state = (account.id == activeId) ? .on : .off
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())

        let dndItem = NSMenuItem(
            title: container.t("Do Not Disturb (DND)", vi: "Không làm phiền (DND)"),
            action: #selector(toggleDNDAction),
            keyEquivalent: ""
        )
        dndItem.target = self
        dndItem.state = container.callManager.isDNDEnabled ? .on : .off
        menu.addItem(dndItem)

        let autoAnswerOn = container.activeAccount?.autoAnswer ?? false
        let autoAnswerItem = NSMenuItem(
            title: "Auto-Answer",
            action: #selector(toggleAutoAnswerAction),
            keyEquivalent: ""
        )
        autoAnswerItem.target = self
        autoAnswerItem.isEnabled = container.activeAccount != nil
        autoAnswerItem.state = autoAnswerOn ? .on : .off
        menu.addItem(autoAnswerItem)

        let globalMuteItem = NSMenuItem(
            title: container.t("Proactive Mic Mute", vi: "Tắt Mic chủ động (Mute)"),
            action: #selector(toggleGlobalMuteAction),
            keyEquivalent: ""
        )
        globalMuteItem.target = self
        globalMuteItem.state = container.callManager.isGlobalMicMuted ? .on : .off
        menu.addItem(globalMuteItem)

        menu.addItem(.separator())

        let recordingsItem = NSMenuItem(
            title: container.t("Open Recordings Folder", vi: "Mở thư mục Ghi âm"),
            action: #selector(openRecordingsFolderAction),
            keyEquivalent: ""
        )
        recordingsItem.target = self
        menu.addItem(recordingsItem)

        let showWindowItem = NSMenuItem(
            title: container.t("Show Main Window", vi: "Hiện cửa sổ chính"),
            action: #selector(showMainWindowAction),
            keyEquivalent: ""
        )
        showWindowItem.target = self
        menu.addItem(showWindowItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: container.t("Quit MASip", vi: "Thoát MASip"),
            action: #selector(quitAppAction),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    @objc private func selectAccountAction(_ sender: NSMenuItem) {
        guard let accountId = sender.representedObject as? UUID else { return }
        Task { @MainActor [weak self] in
            await self?.container.selectDefaultAccount(id: accountId)
        }
    }

    @objc private func toggleDNDAction() {
        container.toggleDND()
    }

    @objc private func toggleAutoAnswerAction() {
        Task { @MainActor [weak self] in
            await self?.container.toggleAutoAnswerForActiveAccount()
        }
    }

    @objc private func toggleGlobalMuteAction() {
        container.toggleProactiveMicMute()
    }

    @objc private func openRecordingsFolderAction() {
        container.openRecordingsFolder()
    }

    @objc private func showMainWindowAction() {
        onShowMainWindow()
    }

    @objc private func quitAppAction() {
        NSApp.terminate(nil)
    }
}

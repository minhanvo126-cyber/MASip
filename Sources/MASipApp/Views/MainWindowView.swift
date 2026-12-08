import MASipCore
import SwiftUI

@MainActor
struct MainWindowView: View {
    @ObservedObject var container: MASipContainer
    @State private var dismissedCallErrorMessage: String?

    private var activeBannerMessage: String? {
        if let trimmedBanner = container.statusBannerMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmedBanner.isEmpty {
            return trimmedBanner
        }
        if let callError = container.callManager.lastCallErrorMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
           !callError.isEmpty,
           callError != dismissedCallErrorMessage {
            return callError
        }
        return nil
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar

            if let bannerMessage = activeBannerMessage {
                statusBanner(message: bannerMessage)
            }

            tabBar

            Divider()

            tabContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()
            bottomSection
        }
        .frame(minWidth: 330, idealWidth: 330, minHeight: 540, idealHeight: 540)
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: container.callManager.lastCallErrorMessage) { _ in
            dismissedCallErrorMessage = nil
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 5) {
            accountMenu

            Spacer(minLength: 4)

            autoAnswerButton
            dndButton
            alwaysOnTopButton
            quickSettingsButton
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))
    }

    private var accountMenu: some View {
        let current = container.activeAccount
        let status = accountStatusPresentation(for: current)

        return Menu {
            if container.accounts.isEmpty {
                Text(container.t("No SIP accounts yet", vi: "Chưa có tài khoản SIP nào"))
            } else {
                ForEach(container.accounts) { account in
                    let itemStatus = accountStatusPresentation(for: account)
                    Button {
                        Task { @MainActor in
                            await container.selectDefaultAccount(id: account.id)
                        }
                    } label: {
                        HStack {
                            if account.id == current?.id {
                                Image(systemName: "checkmark")
                            }
                            Text("\(account.name) (\(account.username)) — \(itemStatus.label)")
                        }
                    }
                    .disabled(!account.isEnabled)
                }
            }

            Divider()

            Button {
                container.selectedTab = .settings
            } label: {
                Label(container.t("Manage accounts...", vi: "Quản lý tài khoản..."), systemImage: "person.crop.circle.badge.plus")
            }
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(status.color)
                    .frame(width: 8, height: 8)

                VStack(alignment: .leading, spacing: 0) {
                    Text(current?.name ?? container.t("No Account", vi: "Chưa có tài khoản"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(status.label)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )
        }
        .menuStyle(.borderlessButton)
        .fixedSize(horizontal: false, vertical: true)
        .help(container.t("Select active SIP account", vi: "Chọn nhanh tài khoản gọi ra"))
    }

    private var autoAnswerButton: some View {
        let isAutoAnswer = container.activeAccount?.autoAnswer ?? false
        let hasAccount = container.activeAccount != nil
        return Button {
            Task { @MainActor in
                await container.toggleAutoAnswerForActiveAccount()
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: isAutoAnswer ? "phone.arrow.down.left.fill" : "phone.arrow.down.left")
                    .font(.system(size: 10.5, weight: .semibold))
                Text("AA")
                    .font(.system(size: 10, weight: .bold))
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .foregroundStyle(isAutoAnswer ? Color.white : Color.secondary)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isAutoAnswer ? Color.green : Color.primary.opacity(0.06))
            )
        }
        .buttonStyle(SnappyButtonStyle())
        .disabled(!hasAccount)
        .help(isAutoAnswer
            ? container.t("Auto-Answer is ON (click to disable)", vi: "Tự động bắt máy đang BẬT (bấm để tắt)")
            : container.t("Enable Auto-Answer", vi: "Bật tự động bắt máy (Auto-Answer)"))
        .accessibilityLabel("Auto-Answer")
    }

    private var dndButton: some View {
        let isDND = container.callManager.isDNDEnabled
        return Button {
            container.toggleDND()
        } label: {
            HStack(spacing: 3) {
                Image(systemName: isDND ? "moon.fill" : "moon")
                    .font(.system(size: 10.5, weight: .semibold))
                Text("DND")
                    .font(.system(size: 10, weight: .semibold))
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .foregroundStyle(isDND ? Color.white : Color.secondary)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isDND ? Color.purple : Color.primary.opacity(0.06))
            )
        }
        .buttonStyle(SnappyButtonStyle())
        .help(container.t("Do Not Disturb (DND) — ⌘D", vi: "Không làm phiền (DND) — ⌘D"))
        .accessibilityLabel("Do Not Disturb")
    }

    private var alwaysOnTopButton: some View {
        let isPinned = container.settings.alwaysOnTop
        return Button {
            var updated = container.settings
            updated.alwaysOnTop.toggle()
            Task { @MainActor in
                await container.saveSettings(updated)
            }
        } label: {
            Image(systemName: isPinned ? "pin.fill" : "pin")
                .font(.system(size: 11.5, weight: .semibold))
                .frame(width: 24, height: 24)
                .foregroundStyle(isPinned ? Color.accentColor : Color.secondary)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isPinned ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.06))
                )
        }
        .buttonStyle(SnappyButtonStyle())
        .help(isPinned
            ? container.t("Unpin Always on Top", vi: "Bỏ ghim luôn nổi trên cùng")
            : container.t("Pin Always on Top", vi: "Ghim luôn hiển thị trên cùng"))
        .accessibilityLabel("Always on Top")
    }

    private var quickSettingsButton: some View {
        let isSelected = container.selectedTab == .settings
        return Button {
            container.selectedTab = .settings
        } label: {
            Image(systemName: "gearshape.fill")
                .font(.system(size: 12, weight: .medium))
                .frame(width: 24, height: 24)
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isSelected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.06))
                )
        }
        .buttonStyle(SnappyButtonStyle())
        .help(container.t("Open Settings — ⌘4", vi: "Mở nhanh Cài đặt — ⌘4"))
        .accessibilityLabel(container.t("Settings", vi: "Cài đặt"))
    }

    // MARK: - Status Banner

    private func statusBanner(message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(.orange)

            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                if let trimmedBanner = container.statusBannerMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !trimmedBanner.isEmpty {
                    container.statusBannerMessage = nil
                } else {
                    dismissedCallErrorMessage = container.callManager.lastCallErrorMessage?.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .padding(4)
            }
            .buttonStyle(SnappyButtonStyle())
            .help("Đóng thông báo")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.14))
    }

    // MARK: - Tab Bar

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(AppTab.allCases, id: \.self) { tab in
                tabButton(for: tab)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.45))
    }

    private func tabButton(for tab: AppTab) -> some View {
        let isSelected = container.selectedTab == tab
        let missedCount = tab == .history ? container.callManager.missedCallCount : 0

        return Button {
            container.selectedTab = tab
        } label: {
            VStack(spacing: 3) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: tab.systemImage)
                        .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                        .frame(height: 16)

                    if missedCount > 0 {
                        Text(missedCount > 99 ? "99+" : "\(missedCount)")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.red))
                            .offset(x: 11, y: -5)
                    }
                }

                Text(tab.title(language: container.appLanguage))
                    .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.13) : Color.clear)
            )
        }
        .buttonStyle(SnappyButtonStyle())
    }

    // MARK: - Tab Content

    @ViewBuilder
    private var tabContent: some View {
        switch container.selectedTab {
        case .dialpad:
            DialpadView(container: container)
        case .history:
            CallHistoryView(container: container)
        case .contacts:
            ContactsView(container: container)
        case .settings:
            SettingsView(container: container)
        }
    }

    // MARK: - Bottom Section

    private var bottomSection: some View {
        VStack(spacing: 0) {
            if !container.callManager.activeCalls.isEmpty {
                ActiveCallsView(container: container)
                Divider()
            }

            audioSlidersBar
        }
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))
    }

    private var audioSlidersBar: some View {
        let isMicMuted = container.isMicMutedUI || container.micLevel <= 0.005
        let isSpeakerMuted = container.isSpeakerMuted || container.speakerLevel <= 0.005

        return VStack(spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    container.toggleProactiveMicMute()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isMicMuted ? "mic.slash.fill" : "mic.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(isMicMuted ? container.t("Off", vi: "Tắt") : "Mic")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .frame(width: 56, height: 22)
                    .foregroundStyle(isMicMuted ? Color.white : Color.primary)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isMicMuted ? Color.red : Color.primary.opacity(0.08))
                    )
                }
                .buttonStyle(SnappyButtonStyle())
                .help(isMicMuted
                    ? container.t("Proactive Mic Mute is ON — click to unmute (⌘M)", vi: "Mic đang tắt chủ động — bấm để bật lại (⌘M)")
                    : container.t("Mute microphone before or during a call (⌘M)", vi: "Bấm để tắt Mic chủ động trước hoặc trong khi gọi (⌘M)"))
                .accessibilityLabel(container.t("Toggle Proactive Mic Mute", vi: "Tắt hoặc bật Mic chủ động"))

                Slider(
                    value: Binding(
                        get: { Double(container.micLevel) },
                        set: { container.applyMicGain(Float($0)) }
                    ),
                    in: 0.0...2.0
                )
                .controlSize(.mini)
                .opacity(isMicMuted ? 0.55 : 1.0)

                Text(isMicMuted ? "MUTE" : "\(Int((container.micLevel * 100).rounded()))%")
                    .font(.system(size: 10, weight: isMicMuted ? .bold : .medium).monospacedDigit())
                    .foregroundStyle(isMicMuted ? Color.red : Color.secondary)
                    .frame(width: 38, alignment: .trailing)
            }

            HStack(spacing: 8) {
                Button {
                    container.toggleSpeakerMute()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isSpeakerMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(isSpeakerMuted ? container.t("Off", vi: "Tắt") : container.t("Spk", vi: "Loa"))
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .frame(width: 56, height: 22)
                    .foregroundStyle(isSpeakerMuted ? Color.white : Color.primary)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isSpeakerMuted ? Color.orange : Color.primary.opacity(0.08))
                    )
                }
                .buttonStyle(SnappyButtonStyle())
                .help(isSpeakerMuted
                    ? container.t("Speaker is muted — click to unmute", vi: "Loa đang tắt — bấm để bật lại")
                    : container.t("Quick mute speaker & ringtone", vi: "Bấm để tắt tiếng Loa nhanh"))
                .accessibilityLabel(container.t("Toggle Speaker Mute", vi: "Tắt hoặc bật Loa"))

                Slider(
                    value: Binding(
                        get: { Double(container.speakerLevel) },
                        set: { container.applySpeakerGain(Float($0)) }
                    ),
                    in: 0.0...2.0
                )
                .controlSize(.mini)
                .opacity(isSpeakerMuted ? 0.55 : 1.0)

                Text(isSpeakerMuted ? "MUTE" : "\(Int((container.speakerLevel * 100).rounded()))%")
                    .font(.system(size: 10, weight: isSpeakerMuted ? .bold : .medium).monospacedDigit())
                    .foregroundStyle(isSpeakerMuted ? Color.orange : Color.secondary)
                    .frame(width: 38, alignment: .trailing)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    // MARK: - Helpers

    private func accountStatusPresentation(for account: SIPAccount?) -> (color: Color, label: String) {
        guard let account else {
            return (.gray, container.t("No Account", vi: "Chưa có tài khoản"))
        }
        guard account.isEnabled else {
            return (.gray, container.t("Disabled", vi: "Đã tắt"))
        }

        let state = container.callManager.registrationStates[account.id] ?? .idle
        switch state {
        case .registered:
            return (.green, "Online")
        case .registering:
            return (.yellow, "Registering")
        case .failed:
            return (.red, "Error")
        case .idle:
            return (.gray, container.t("Offline", vi: "Chưa đăng ký"))
        }
    }
}

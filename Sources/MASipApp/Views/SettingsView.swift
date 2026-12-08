import AppKit
import MASipCore
import SwiftUI
import UniformTypeIdentifiers

private enum SettingsSection: String, CaseIterable, Identifiable {
    case accounts
    case audio
    case recording
    case system

    var id: String { rawValue }

    var title: String {
        title(language: CoreL10n.currentLanguage)
    }

    func title(language: AppLanguage) -> String {
        switch self {
        case .accounts:
            return L10n.t("Accounts", vi: "Tài khoản", language: language)
        case .audio:
            return L10n.t("Audio", vi: "Âm thanh", language: language)
        case .recording:
            return L10n.t("Recording", vi: "Ghi âm", language: language)
        case .system:
            return L10n.t("System", vi: "Hệ thống", language: language)
        }
    }
}

private struct AccountEditorRequest: Identifiable {
    let id = UUID()
    let account: SIPAccount
    let isNew: Bool
}

@MainActor
struct SettingsView: View {
    @ObservedObject var container: MASipContainer

    @State private var selectedSection: SettingsSection = .accounts
    @State private var editorRequest: AccountEditorRequest?
    @State private var isTestingRingtone = false
    @State private var feedbackMessage: (text: String, isError: Bool)?
    @State private var newQueueId: String = ""
    @State private var newQueueName: String = ""

    var body: some View {
        VStack(spacing: 8) {
            Picker(container.t("Settings section", vi: "Mục cài đặt"), selection: $selectedSection) {
                ForEach(SettingsSection.allCases) { section in
                    Text(section.title(language: container.appLanguage)).tag(section)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 10)
            .padding(.top, 8)

            if let feedbackMessage {
                feedbackBanner(text: feedbackMessage.text, isError: feedbackMessage.isError)
            }

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 10) {
                    switch selectedSection {
                    case .accounts:
                        accountsSection
                    case .audio:
                        audioAndCodecSection
                    case .recording:
                        recordingSection
                    case .system:
                        systemAndBackupSection
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            }
        }
        .onDisappear {
            stopRingtoneTestIfNeeded()
        }
        .onChange(of: selectedSection) { newValue in
            if newValue != .audio {
                stopRingtoneTestIfNeeded()
            }
        }
        .sheet(item: $editorRequest) { request in
            AccountEditorSheet(
                container: container,
                account: request.account,
                isNew: request.isNew
            )
        }
    }

    // MARK: - Section 1: SIP Accounts

    private var accountsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Button {
                    let blank = SIPAccount(
                        name: container.t("New Account", vi: "Tài khoản mới"),
                        sipServer: "",
                        username: "",
                        isEnabled: true,
                        isDefault: container.accounts.isEmpty
                    )
                    editorRequest = AccountEditorRequest(account: blank, isNew: true)
                } label: {
                    Label(container.t("New Account", vi: "Tạo mới"), systemImage: "plus")
                        .font(.system(size: 11.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .foregroundStyle(.white)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.accentColor))
                }
                .buttonStyle(SnappyButtonStyle())

                Button {
                    let template = SIPAccount.cloudPBXTemplate(
                        name: container.t("Cloud PBX", vi: "Tổng đài Cloud PBX"),
                        server: "",
                        domain: "",
                        username: ""
                    )
                    editorRequest = AccountEditorRequest(account: template, isNew: true)
                } label: {
                    Label(container.t("Cloud PBX Preset", vi: "Mẫu Cloud PBX"), systemImage: "cloud.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .foregroundStyle(Color.accentColor)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.accentColor.opacity(0.14)))
                }
                .buttonStyle(SnappyButtonStyle())
            }

            if let activeAcc = container.activeAccount {
                cardContainer {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Label("Auto-Answer", systemImage: "phone.arrow.down.left.fill")
                                .font(.system(size: 12, weight: .semibold))
                            Spacer()
                            Text(activeAcc.name)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Toggle(
                            container.t("Enable Auto-Answer for active account", vi: "Bật Auto-Answer cho tài khoản đang chọn"),
                            isOn: Binding(
                                get: { activeAcc.autoAnswer },
                                set: { enabled in
                                    Task { @MainActor in
                                        await container.updateActiveAccountAutoAnswer(
                                            enabled: enabled,
                                            delaySec: activeAcc.autoAnswerDelaySec,
                                            headerOnly: activeAcc.autoAnswerHeaderOnly
                                        )
                                    }
                                }
                            )
                        )
                        .font(.system(size: 11.5))

                        if activeAcc.autoAnswer {
                            HStack {
                                Text(container.t("Answer delay:", vi: "Độ trễ trước khi bắt máy:"))
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Stepper(
                                    container.t("\(activeAcc.autoAnswerDelaySec)s", vi: "\(activeAcc.autoAnswerDelaySec) giây"),
                                    value: Binding(
                                        get: { activeAcc.autoAnswerDelaySec },
                                        set: { delay in
                                            Task { @MainActor in
                                                await container.updateActiveAccountAutoAnswer(
                                                    enabled: activeAcc.autoAnswer,
                                                    delaySec: delay,
                                                    headerOnly: activeAcc.autoAnswerHeaderOnly
                                                )
                                            }
                                        }
                                    ),
                                    in: 0...30
                                )
                                .font(.system(size: 11).monospacedDigit())
                            }

                            Toggle(
                                container.t("Only answer when PBX sends Auto-Answer header", vi: "Chỉ bắt máy khi tổng đài gửi header Auto-Answer"),
                                isOn: Binding(
                                    get: { activeAcc.autoAnswerHeaderOnly },
                                    set: { headerOnly in
                                        Task { @MainActor in
                                            await container.updateActiveAccountAutoAnswer(
                                                enabled: activeAcc.autoAnswer,
                                                delaySec: activeAcc.autoAnswerDelaySec,
                                                headerOnly: headerOnly
                                            )
                                        }
                                    }
                                )
                            )
                            .font(.system(size: 11))
                        }
                    }
                }
            }

            if container.accounts.isEmpty {
                cardContainer {
                    VStack(spacing: 6) {
                        Image(systemName: "person.crop.circle.badge.plus")
                            .font(.system(size: 24))
                            .foregroundStyle(.secondary)
                        Text(container.t("No SIP accounts configured", vi: "Chưa có tài khoản SIP nào"))
                            .font(.system(size: 12.5, weight: .semibold))
                        Text(container.t("Click \"Cloud PBX Preset\" to prefill rport, Keep-Alive 20s, and IP Rewrite for hosted PBXs.", vi: "Bấm \"Mẫu Cloud PBX\" để điền sẵn thông số tối ưu cho tổng đài Cloud (rport, Keep-Alive 20s, IP Rewrite)."))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                }
            } else {
                ForEach(container.accounts) { account in
                    accountCard(for: account)
                }
            }
        }
    }

    private func accountCard(for account: SIPAccount) -> some View {
        let status = registrationStatusPresentation(for: account)
        let domainLabel = account.effectiveDomain.isEmpty ? account.sipServer : account.effectiveDomain

        return cardContainer {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(status.color)
                        .frame(width: 8, height: 8)

                    Text(account.name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)

                    if account.isDefault {
                        Text(container.t("Default", vi: "Mặc định"))
                            .font(.system(size: 9.5, weight: .semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.accentColor.opacity(0.16)))
                            .foregroundStyle(Color.accentColor)
                    }

                    Spacer(minLength: 4)

                    Text(account.transport.displayName)
                        .font(.system(size: 9.5, weight: .semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                        .foregroundStyle(.secondary)
                }

                Text("\(account.username)@\(domainLabel)")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Text(status.label)
                        .font(.system(size: 10.5))
                        .foregroundStyle(status.color)
                        .lineLimit(1)

                    Spacer()

                    if account.isEnabled && !account.isDefault {
                        Button(container.t("Set Default", vi: "Đặt mặc định")) {
                            Task { @MainActor in
                                await container.selectDefaultAccount(id: account.id)
                            }
                        }
                        .font(.system(size: 10.5, weight: .medium))
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }

                    Button(container.t("Edit", vi: "Sửa")) {
                        editorRequest = AccountEditorRequest(account: account, isNew: false)
                    }
                    .font(.system(size: 10.5, weight: .medium))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    Button {
                        Task { @MainActor in
                            await container.deleteAccount(id: account.id)
                        }
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.red)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help(container.t("Delete account", vi: "Xóa tài khoản"))
                }
            }
        }
    }

    // MARK: - Section 2: Audio & Codec

    private var audioAndCodecSection: some View {
        let orderedCodecs = container.settings.codecOrder.isEmpty
            ? AppSettings.defaultCodecOrder
            : container.settings.codecOrder

        return VStack(alignment: .leading, spacing: 10) {
            cardContainer {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label(container.t("Audio Devices", vi: "Thiết bị âm thanh"), systemImage: "speaker.wave.2.fill")
                            .font(.system(size: 12, weight: .semibold))
                        Spacer()
                        Button {
                            container.audioDeviceManager.refreshDevices()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11))
                        }
                        .buttonStyle(.borderless)
                        .help(container.t("Refresh audio devices", vi: "Làm mới danh sách thiết bị âm thanh"))
                    }

                    audioDevicePicker(
                        title: "Microphone",
                        devices: container.audioDeviceManager.inputDevices,
                        selection: Binding(
                            get: { container.settings.selectedInputDeviceUID },
                            set: { newUID in
                                var updated = container.settings
                                updated.selectedInputDeviceUID = newUID
                                updateSettings(updated)
                            }
                        )
                    )

                    audioDevicePicker(
                        title: container.t("Speaker", vi: "Loa thoại"),
                        devices: container.audioDeviceManager.outputDevices,
                        selection: Binding(
                            get: { container.settings.selectedOutputDeviceUID },
                            set: { newUID in
                                var updated = container.settings
                                updated.selectedOutputDeviceUID = newUID
                                updateSettings(updated)
                            }
                        )
                    )

                    audioDevicePicker(
                        title: container.t("Ring Device", vi: "Thiết bị đổ chuông"),
                        devices: container.audioDeviceManager.outputDevices,
                        selection: Binding(
                            get: { container.settings.selectedRingDeviceUID },
                            set: { newUID in
                                var updated = container.settings
                                updated.selectedRingDeviceUID = newUID
                                updateSettings(updated)
                            }
                        )
                    )
                }
            }

            cardContainer {
                VStack(alignment: .leading, spacing: 8) {
                    Label(container.t("Ringtone & Voice Processing", vi: "Nhạc chuông & Xử lý thoại"), systemImage: "bell.badge.fill")
                        .font(.system(size: 12, weight: .semibold))

                    VStack(alignment: .leading, spacing: 5) {
                        Text(container.t("Custom ringtone (.wav / .mp3 / .m4a)", vi: "Nhạc chuông tùy chỉnh (.wav / .mp3 / .m4a)"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)

                        Text(ringtoneDisplayName)
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.middle)

                        HStack(spacing: 6) {
                            Button(container.t("Choose file...", vi: "Chọn file...")) {
                                selectCustomRingtone()
                            }
                            .controlSize(.small)

                            Button(isTestingRingtone ? container.t("Stop", vi: "Dừng thử") : container.t("Test Ring", vi: "Test chuông")) {
                                toggleRingtoneTest()
                            }
                            .controlSize(.small)

                            if container.settings.customRingtonePath != nil {
                                Button(container.t("Default", vi: "Mặc định")) {
                                    stopRingtoneTestIfNeeded()
                                    var updated = container.settings
                                    updated.customRingtonePath = nil
                                    updateSettings(updated)
                                }
                                .controlSize(.small)
                            }
                        }
                    }

                    Divider()

                    Toggle(
                        container.t("Echo Cancellation (AEC)", vi: "Khử vọng âm thanh (AEC)"),
                        isOn: Binding(
                            get: { container.settings.aecEnabled },
                            set: { value in
                                var updated = container.settings
                                updated.aecEnabled = value
                                updateSettings(updated)
                            }
                        )
                    )
                    .font(.system(size: 12))

                    Toggle(
                        container.t("Call Waiting Beep", vi: "Âm báo cuộc gọi chờ (Single Call Beep)"),
                        isOn: Binding(
                            get: { container.settings.singleCallBeepEnabled },
                            set: { value in
                                var updated = container.settings
                                updated.singleCallBeepEnabled = value
                                updateSettings(updated)
                            }
                        )
                    )
                    .font(.system(size: 12))
                }
            }

            cardContainer {
                VStack(alignment: .leading, spacing: 7) {
                    Label(container.t("Codec Priority Order", vi: "Thứ tự ưu tiên Codec"), systemImage: "waveform")
                        .font(.system(size: 12, weight: .semibold))

                    Text(container.t("Ordered top to bottom (PCMA/PCMU recommended for VoIP).", vi: "Ưu tiên từ trên xuống dưới (khuyến nghị PCMA/PCMU cho tổng đài VoIP)."))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)

                    ForEach(Array(orderedCodecs.enumerated()), id: \.element) { index, codec in
                        codecRow(
                            codec: codec,
                            index: index,
                            total: orderedCodecs.count,
                            orderedCodecs: orderedCodecs
                        )
                    }
                }
            }
        }
    }

    private func audioDevicePicker(
        title: String,
        devices: [AudioDeviceInfo],
        selection: Binding<String?>
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)

            Picker(title, selection: selection) {
                Text(container.t("System Default", vi: "Theo mặc định hệ thống")).tag(String?.none)
                ForEach(devices) { device in
                    Text(device.name).tag(Optional(device.uid))
                }
                if let saved = selection.wrappedValue,
                   !devices.contains(where: { $0.uid == saved }) {
                    Text(container.t("Disconnected device", vi: "Thiết bị đã ngắt kết nối")).tag(Optional(saved))
                }
            }
            .labelsHidden()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func codecRow(
        codec: String,
        index: Int,
        total: Int,
        orderedCodecs: [String]
    ) -> some View {
        let prefix = String(codec.split(separator: "/").first ?? Substring(codec))
        let isEnabled = !container.settings.disabledCodecs.contains(codec)
            && !container.settings.disabledCodecs.contains(prefix)

        return HStack(spacing: 6) {
            Toggle(
                isOn: Binding(
                    get: { isEnabled },
                    set: { enabled in
                        var updated = container.settings
                        if updated.codecOrder.isEmpty {
                            updated.codecOrder = orderedCodecs
                        }
                        if enabled {
                            updated.disabledCodecs.remove(codec)
                            updated.disabledCodecs.remove(prefix)
                        } else {
                            updated.disabledCodecs.insert(codec)
                        }
                        updateSettings(updated)
                    }
                )
            ) {
                Text(codec)
                    .font(.system(size: 11.5, weight: .medium).monospaced())
            }
            .toggleStyle(.checkbox)

            Spacer()

            Button {
                moveCodec(at: index, direction: -1, currentOrder: orderedCodecs)
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .disabled(index == 0)
            .help(container.t("Move up", vi: "Tăng ưu tiên"))

            Button {
                moveCodec(at: index, direction: 1, currentOrder: orderedCodecs)
            } label: {
                Image(systemName: "arrow.down")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .disabled(index >= total - 1)
            .help(container.t("Move down", vi: "Giảm ưu tiên"))
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
    }

    // MARK: - Section 3: Recording

    private var recordingSection: some View {
        let currentDir = container.settings.recordingsDirectory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? AppSettings.defaultRecordingsDirectory
            : container.settings.recordingsDirectory

        return VStack(alignment: .leading, spacing: 10) {
            cardContainer {
                VStack(alignment: .leading, spacing: 8) {
                    Label(container.t("Call Recording Options", vi: "Tùy chọn ghi âm cuộc gọi"), systemImage: "record.circle")
                        .font(.system(size: 12, weight: .semibold))

                    Toggle(
                        container.t("Auto-record all calls", vi: "Tự động ghi âm mọi cuộc gọi"),
                        isOn: Binding(
                            get: { container.settings.autoRecordEnabled },
                            set: { value in
                                var updated = container.settings
                                updated.autoRecordEnabled = value
                                updateSettings(updated)
                            }
                        )
                    )
                    .font(.system(size: 12))

                    Text(container.t("OFF by default. Click ● Rec during a call or press ⌘⇧R anytime.", vi: "Mặc định TẮT. Bạn vẫn có thể bấm nút ● Rec trong cuộc gọi hoặc nhấn ⌘⇧R bất kỳ lúc nào."))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)

                    Divider()

                    Toggle(
                        container.t("Keep original .WAV after .m4a compression", vi: "Giữ lại file .WAV gốc sau khi nén .m4a"),
                        isOn: Binding(
                            get: { container.settings.keepOriginalWav },
                            set: { value in
                                var updated = container.settings
                                updated.keepOriginalWav = value
                                updateSettings(updated)
                            }
                        )
                    )
                    .font(.system(size: 12))
                }
            }

            cardContainer {
                VStack(alignment: .leading, spacing: 8) {
                    Label(container.t("Recordings Folder", vi: "Thư mục lưu file ghi âm"), systemImage: "folder.fill")
                        .font(.system(size: 12, weight: .semibold))

                    Text(currentDir)
                        .font(.system(size: 10.5).monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .padding(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.primary.opacity(0.04))
                        )

                    HStack(spacing: 6) {
                        Button(container.t("Choose...", vi: "Chọn thư mục...")) {
                            chooseRecordingsDirectory()
                        }
                        .controlSize(.small)

                        Button(container.t("Reveal in Finder", vi: "Mở thư mục")) {
                            container.openRecordingsFolder()
                        }
                        .controlSize(.small)

                        if currentDir != AppSettings.defaultRecordingsDirectory {
                            Button(container.t("Default", vi: "Mặc định")) {
                                var updated = container.settings
                                updated.recordingsDirectory = AppSettings.defaultRecordingsDirectory
                                updateSettings(updated)
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Section 4: System & Backup

    private var systemAndBackupSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            cardContainer {
                VStack(alignment: .leading, spacing: 7) {
                    Label(container.t("Language / Ngôn ngữ", vi: "Ngôn ngữ / Language"), systemImage: "globe")
                        .font(.system(size: 12, weight: .semibold))

                    Picker(
                        container.t("Interface language", vi: "Ngôn ngữ giao diện"),
                        selection: Binding(
                            get: { container.settings.appLanguage },
                            set: { value in
                                var updated = container.settings
                                updated.appLanguage = value
                                updateSettings(updated)
                            }
                        )
                    ) {
                        Text(container.t("System", vi: "Theo máy")).tag(AppLanguage.system)
                        Text("English").tag(AppLanguage.en)
                        Text("Tiếng Việt").tag(AppLanguage.vi)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
            }

            cardContainer {
                VStack(alignment: .leading, spacing: 7) {
                    Label(container.t("Default Calling App (tel: / sip:)", vi: "Ứng dụng gọi mặc định (tel: / sip:)"), systemImage: "phone.connection.fill")
                        .font(.system(size: 12, weight: .semibold))

                    Text(container.t("To open tel: / sip: links from Chrome, Safari, or your CRM in MASip:", vi: "Để bấm số trực tiếp từ Chrome, Safari hoặc CRM mở bằng MASip:"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(container.t("1. Open Apple FaceTime on macOS.", vi: "1. Mở ứng dụng FaceTime trên macOS."))
                        Text(container.t("2. Choose FaceTime → Settings from the menu bar.", vi: "2. Chọn FaceTime → Cài đặt (Settings) trên thanh menu."))
                        Text(container.t("3. Set \"Default for calls\" to MASip.", vi: "3. Ở mục \"Mặc định cho cuộc gọi\" (Default for calls), chọn MASip."))
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.primary)

                    Toggle(
                        container.t("Always on Top", vi: "Luôn giữ cửa sổ nổi trên cùng (Always on Top)"),
                        isOn: Binding(
                            get: { container.settings.alwaysOnTop },
                            set: { value in
                                var updated = container.settings
                                updated.alwaysOnTop = value
                                updateSettings(updated)
                            }
                        )
                    )
                    .font(.system(size: 11.5))
                    .padding(.top, 2)
                }
            }

            systemQuickQueuesCard

            cardContainer {
                VStack(alignment: .leading, spacing: 8) {
                    Label(container.t("Backup & Restore Configuration", vi: "Sao lưu & Khôi phục cấu hình"), systemImage: "externaldrive.badge.icloud")
                        .font(.system(size: 12, weight: .semibold))

                    Text(container.t("Security note: Exported JSON includes SIP account parameters and app preferences only — Keychain passwords are NEVER exported.", vi: "Lưu ý bảo mật: Tệp JSON xuất ra chỉ chứa thông số tài khoản SIP và cài đặt hệ thống, tuyệt đối KHÔNG bao gồm mật khẩu Keychain."))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        Button {
                            exportBackupJSON()
                        } label: {
                            Label(container.t("Export JSON", vi: "Xuất JSON"), systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        Button {
                            importBackupJSON()
                        } label: {
                            Label(container.t("Import JSON", vi: "Nhập JSON"), systemImage: "square.and.arrow.down")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    private var systemQuickQueuesCard: some View {
        cardContainer {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label(container.t("Quick Transfer Queues (Blind Transfer)", vi: "Queue chuyển nhanh (Blind Transfer)"), systemImage: "arrow.uturn.right.circle")
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    if !container.settings.quickTransferQueues.isEmpty {
                        Button(container.t("Clear", vi: "Xoá hết")) {
                            var updated = container.settings
                            updated.quickTransferQueues = []
                            updateSettings(updated)
                        }
                        .controlSize(.mini)
                    }
                }

                if container.settings.quickTransferQueues.isEmpty {
                    Text(container.t("Add your team's extension or ring-group IDs below for one-click blind transfer.", vi: "Thêm mã nhánh hoặc queue bên dưới để chuyển cuộc gọi nhanh bằng 1 cú bấm."))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }

                ForEach(container.settings.quickTransferQueues) { queue in
                    HStack(spacing: 6) {
                        Text(queue.id)
                            .font(.system(size: 11, weight: .bold).monospacedDigit())
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 46, alignment: .leading)
                        Text(queue.name)
                            .font(.system(size: 11.5))
                            .lineLimit(1)
                        Spacer()
                        Button {
                            var updated = container.settings
                            updated.quickTransferQueues.removeAll { $0.id == queue.id }
                            updateSettings(updated)
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 10))
                                .foregroundStyle(.red)
                        }
                        .buttonStyle(SnappyButtonStyle())
                    }
                }

                HStack(spacing: 6) {
                    TextField(container.t("ID (e.g. 200)", vi: "ID (VD: 200)"), text: $newQueueId)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 88)
                    TextField(container.t("Queue Name", vi: "Tên Queue"), text: $newQueueName)
                        .textFieldStyle(.roundedBorder)
                    Button(container.t("Add", vi: "Thêm")) {
                        let qid = DialPlan.normalize(input: newQueueId)
                        let qname = newQueueName.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !qid.isEmpty, !qname.isEmpty else { return }
                        var updated = container.settings
                        updated.quickTransferQueues.removeAll { $0.id == qid }
                        updated.quickTransferQueues.append(QuickTransferQueue(id: qid, name: qname))
                        updateSettings(updated)
                        newQueueId = ""
                        newQueueName = ""
                    }
                    .controlSize(.small)
                    .disabled(DialPlan.normalize(input: newQueueId).isEmpty || newQueueName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    // MARK: - Helpers

    private var ringtoneDisplayName: String {
        guard let raw = container.settings.customRingtonePath?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return container.t("Default MASip Ringtone", vi: "Nhạc chuông mặc định của MASip")
        }
        return URL(fileURLWithPath: raw).lastPathComponent
    }

    private func cardContainer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
    }

    private func feedbackBanner(text: String, isError: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(isError ? .orange : .green)
            Text(text)
                .font(.system(size: 11))
                .lineLimit(2)
            Spacer()
            Button {
                feedbackMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(SnappyButtonStyle())
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background((isError ? Color.orange : Color.green).opacity(0.14))
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .padding(.horizontal, 10)
    }

    private func registrationStatusPresentation(for account: SIPAccount) -> (color: Color, label: String) {
        guard account.isEnabled else {
            return (.gray, container.t("Disabled", vi: "Đã tắt"))
        }
        let state = container.callManager.registrationStates[account.id] ?? .idle
        switch state {
        case .idle:
            return (.gray, state.displayText)
        case .registering:
            return (.yellow, state.displayText)
        case .registered:
            return (.green, state.displayText)
        case .failed:
            return (.red, state.displayText)
        }
    }

    private func updateSettings(_ newSettings: AppSettings) {
        Task { @MainActor in
            await container.saveSettings(newSettings)
        }
    }

    private func moveCodec(at index: Int, direction: Int, currentOrder: [String]) {
        let targetIndex = index + direction
        guard currentOrder.indices.contains(index),
              currentOrder.indices.contains(targetIndex) else {
            return
        }
        var reordered = currentOrder
        reordered.swapAt(index, targetIndex)
        var updated = container.settings
        updated.codecOrder = reordered
        updateSettings(updated)
    }

    private func selectCustomRingtone() {
        let panel = NSOpenPanel()
        panel.title = container.t("Choose Ringtone File", vi: "Chọn file nhạc chuông")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false

        var types: [UTType] = [.wav, .mp3, .mpeg4Audio, .audio]
        if let m4aType = UTType(filenameExtension: "m4a") {
            types.append(m4aType)
        }
        panel.allowedContentTypes = types

        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }

        stopRingtoneTestIfNeeded()
        var updated = container.settings
        updated.customRingtonePath = url.path
        updateSettings(updated)
    }

    private func toggleRingtoneTest() {
        if isTestingRingtone {
            stopRingtoneTestIfNeeded()
            return
        }

        let soundURL: URL?
        if let path = container.settings.customRingtonePath?.trimmingCharacters(in: .whitespacesAndNewlines),
           !path.isEmpty {
            soundURL = URL(fileURLWithPath: path)
        } else {
            soundURL = nil
        }
        container.audioDeviceManager.startRinging(customSoundURL: soundURL)
        isTestingRingtone = true
    }

    private func stopRingtoneTestIfNeeded() {
        if isTestingRingtone {
            container.audioDeviceManager.stopRinging()
            isTestingRingtone = false
        }
    }

    private func chooseRecordingsDirectory() {
        let panel = NSOpenPanel()
        panel.title = container.t("Choose Recordings Folder", vi: "Chọn thư mục lưu file ghi âm")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false

        let currentPath = container.settings.recordingsDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        if !currentPath.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: currentPath, isDirectory: true)
        }

        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }

        var updated = container.settings
        updated.recordingsDirectory = url.path
        updateSettings(updated)
    }

    private func exportBackupJSON() {
        let panel = NSSavePanel()
        panel.title = container.t("Export MASip Configuration (JSON)", vi: "Export cấu hình MASip (JSON)")
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "MASip-Config-Backup.json"
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }

        do {
            let data = try container.exportBackupJSON()
            try data.write(to: url, options: .atomic)
            feedbackMessage = (container.t("Configuration exported successfully (passwords excluded).", vi: "Đã xuất cấu hình JSON thành công (không bao gồm mật khẩu)."), false)
        } catch {
            feedbackMessage = (error.localizedDescription, true)
        }
    }

    private func importBackupJSON() {
        let panel = NSOpenPanel()
        panel.title = container.t("Import MASip Configuration (JSON)", vi: "Import cấu hình MASip (JSON)")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.json]

        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }

        Task { @MainActor in
            do {
                let data = try Data(contentsOf: url)
                try await container.importBackupJSON(data)
                feedbackMessage = (container.t("Configuration imported. Re-enter SIP passwords for restored accounts if needed.", vi: "Đã khôi phục cấu hình JSON. Vui lòng nhập lại mật khẩu cho các tài khoản mới nếu cần."), false)
            } catch {
                feedbackMessage = (error.localizedDescription, true)
            }
        }
    }
}

// MARK: - Account Editor Sheet

@MainActor
private struct AccountEditorSheet: View {
    @ObservedObject var container: MASipContainer
    let isNew: Bool

    @Environment(\.dismiss) private var dismiss

    @State private var accountId: UUID
    @State private var name: String
    @State private var sipServer: String
    @State private var outboundProxy: String
    @State private var domain: String
    @State private var username: String
    @State private var authLogin: String
    @State private var password: String
    @State private var showPassword = false
    @State private var displayName: String

    @State private var transport: SIPTransportType
    @State private var srtpMode: SRTPMode
    @State private var dtmfMode: DTMFMode
    @State private var useDTMFTransfer: Bool
    @State private var transferDTMFCode: String

    @State private var stunServer: String
    @State private var iceEnabled: Bool
    @State private var keepAliveIntervalSec: Int
    @State private var registerRefreshSec: Int
    @State private var allowIPRewrite: Bool
    @State private var useRport: Bool
    @State private var dialPrefix: String

    @State private var autoAnswer: Bool
    @State private var autoAnswerDelaySec: Int
    @State private var autoAnswerHeaderOnly: Bool

    @State private var allowSelfSignedTLS: Bool
    @State private var clientCertPath: String

    @State private var isEnabled: Bool
    @State private var isDefault: Bool

    @State private var isSaving = false
    @State private var validationError: String?

    init(container: MASipContainer, account: SIPAccount, isNew: Bool) {
        self.container = container
        self.isNew = isNew
        self._accountId = State(initialValue: account.id)
        self._name = State(initialValue: account.name)
        self._sipServer = State(initialValue: account.sipServer)
        self._outboundProxy = State(initialValue: account.outboundProxy)
        self._domain = State(initialValue: account.domain)
        self._username = State(initialValue: account.username)
        self._authLogin = State(initialValue: account.authLogin)

        let existingPassword = isNew ? "" : ((try? container.keychain.loadPassword(forAccountId: account.id)) ?? "")
        self._password = State(initialValue: existingPassword)
        self._displayName = State(initialValue: account.displayName)

        self._transport = State(initialValue: account.transport)
        self._srtpMode = State(initialValue: account.srtpMode)
        self._dtmfMode = State(initialValue: account.dtmfMode)

        switch account.transferMode {
        case .sipRefer:
            self._useDTMFTransfer = State(initialValue: false)
            self._transferDTMFCode = State(initialValue: "*2")
        case .dtmfCode(let code):
            self._useDTMFTransfer = State(initialValue: true)
            self._transferDTMFCode = State(initialValue: code.isEmpty ? "*2" : code)
        }

        self._stunServer = State(initialValue: account.stunServer)
        self._iceEnabled = State(initialValue: account.iceEnabled)
        self._keepAliveIntervalSec = State(initialValue: account.keepAliveIntervalSec)
        self._registerRefreshSec = State(initialValue: account.registerRefreshSec)
        self._allowIPRewrite = State(initialValue: account.allowIPRewrite)
        self._useRport = State(initialValue: account.useRport)
        self._dialPrefix = State(initialValue: account.dialPrefix)

        self._autoAnswer = State(initialValue: account.autoAnswer)
        self._autoAnswerDelaySec = State(initialValue: account.autoAnswerDelaySec)
        self._autoAnswerHeaderOnly = State(initialValue: account.autoAnswerHeaderOnly)

        self._allowSelfSignedTLS = State(initialValue: account.allowSelfSignedTLS)
        self._clientCertPath = State(initialValue: account.clientCertPath ?? "")

        self._isEnabled = State(initialValue: account.isEnabled)
        self._isDefault = State(initialValue: account.isDefault)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(isNew ? container.t("Add SIP Account", vi: "Thêm tài khoản SIP") : container.t("Configure SIP Account", vi: "Cấu hình tài khoản SIP"))
                    .font(.headline)
                Spacer()
                Button(container.t("Close", vi: "Đóng")) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 12) {
                    formSection(container.t("Connection Details", vi: "Thông tin kết nối cơ bản")) {
                        textInputRow(container.t("Account Name *", vi: "Tên tài khoản *"), placeholder: container.t("e.g. Support Line", vi: "VD: Tổng đài CSKH"), text: $name)
                        textInputRow("SIP Server *", placeholder: container.t("pbx.example.com or ip:5060", vi: "pbx.congty.vn hoặc ip:5060"), text: $sipServer)
                        textInputRow("Outbound Proxy", placeholder: container.t("Leave empty if unused", vi: "Để trống nếu không dùng"), text: $outboundProxy)
                        textInputRow("Domain / Realm", placeholder: container.t("Defaults to SIP Server if empty", vi: "Để trống sẽ tự lấy theo SIP Server"), text: $domain)
                        textInputRow("Username / Extension *", placeholder: container.t("e.g. 101", vi: "VD: 101"), text: $username)
                        textInputRow("Auth Login", placeholder: container.t("Leave empty if same as Username", vi: "Để trống nếu trùng Username"), text: $authLogin)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(container.t("SIP Password (stored in Keychain)", vi: "Mật khẩu SIP (lưu Keychain)"))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            HStack(spacing: 6) {
                                Group {
                                    if showPassword {
                                        TextField(container.t("Enter SIP password", vi: "Nhập mật khẩu SIP"), text: $password)
                                    } else {
                                        SecureField(container.t("Enter SIP password", vi: "Nhập mật khẩu SIP"), text: $password)
                                    }
                                }
                                .textFieldStyle(.roundedBorder)

                                Button {
                                    showPassword.toggle()
                                } label: {
                                    Image(systemName: showPassword ? "eye.slash" : "eye")
                                        .font(.system(size: 12))
                                }
                                .buttonStyle(.bordered)
                                .help(showPassword ? container.t("Hide password", vi: "Ẩn mật khẩu") : container.t("Show password", vi: "Hiện mật khẩu"))
                            }
                        }

                        textInputRow(container.t("Display Name (Caller ID)", vi: "Tên hiển thị (Caller ID)"), placeholder: container.t("e.g. Support Desk", vi: "VD: CSKH"), text: $displayName)
                    }

                    formSection(container.t("Protocol & Call Transfer", vi: "Giao thức & Chuyển cuộc gọi")) {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Transport")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Picker("Transport", selection: $transport) {
                                    ForEach(SIPTransportType.allCases) { item in
                                        Text(item.displayName).tag(item)
                                    }
                                }
                                .labelsHidden()
                            }

                            VStack(alignment: .leading, spacing: 3) {
                                Text(container.t("SRTP Encryption", vi: "Mã hóa SRTP"))
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Picker("SRTP", selection: $srtpMode) {
                                    ForEach(SRTPMode.allCases) { item in
                                        Text(item.displayName).tag(item)
                                    }
                                }
                                .labelsHidden()
                            }
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            Text(container.t("DTMF Mode", vi: "Chế độ DTMF"))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Picker("DTMF", selection: $dtmfMode) {
                                ForEach(DTMFMode.allCases) { item in
                                    Text(item.displayName).tag(item)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                        }

                        VStack(alignment: .leading, spacing: 5) {
                            Text(container.t("Transfer Mode", vi: "Chế độ chuyển cuộc gọi (Transfer Mode)"))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Picker("Transfer Mode", selection: $useDTMFTransfer) {
                                Text(container.t("SIP REFER (Standard)", vi: "SIP REFER (Chuẩn)")).tag(false)
                                Text(container.t("DTMF Code (*2 / ##)", vi: "Mã DTMF (*2 / ##)")).tag(true)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()

                            if useDTMFTransfer {
                                textInputRow(container.t("Transfer DTMF Code", vi: "Mã DTMF chuyển máy"), placeholder: container.t("e.g. *2 or ##", vi: "VD: *2 hoặc ##"), text: $transferDTMFCode)
                            }
                        }
                    }

                    formSection(container.t("NAT, Keep-Alive & Dialing (Cloud PBX)", vi: "NAT, Keep-Alive & Quay số (Cloud PBX)")) {
                        textInputRow("STUN Server", placeholder: container.t("e.g. stun.l.google.com:19302", vi: "VD: stun.l.google.com:19302"), text: $stunServer)

                        HStack(spacing: 12) {
                            numberStepperRow(container.t("Keep-Alive (sec)", vi: "Keep-Alive (giây)"), value: $keepAliveIntervalSec, range: 0...300, step: 5)
                            numberStepperRow(container.t("Register Refresh (sec)", vi: "Register Refresh (giây)"), value: $registerRefreshSec, range: 30...3600, step: 30)
                        }

                        textInputRow(container.t("Dial Prefix", vi: "Tiền tố quay số (Dial Prefix)"), placeholder: container.t("e.g. 9 (prepended on outbound calls)", vi: "VD: 9 (tự thêm trước số quay)"), text: $dialPrefix)

                        Toggle(container.t("Enable ICE", vi: "Bật ICE"), isOn: $iceEnabled)
                            .font(.system(size: 12))
                        Toggle(container.t("Allow IP Rewrite (Cloud PBX NAT traversal)", vi: "Allow IP Rewrite (Xử lý NAT tổng đài Cloud)"), isOn: $allowIPRewrite)
                            .font(.system(size: 12))
                        Toggle(container.t("Use rport (RFC 3581)", vi: "Dùng rport (RFC 3581)"), isOn: $useRport)
                            .font(.system(size: 12))
                    }

                    formSection(container.t("Auto-Answer", vi: "Tự động trả lời (Auto-Answer)")) {
                        Toggle(container.t("Enable Auto-Answer for incoming calls", vi: "Bật tự động trả lời cuộc gọi đến"), isOn: $autoAnswer)
                            .font(.system(size: 12))

                        if autoAnswer {
                            numberStepperRow(container.t("Answer delay (sec)", vi: "Độ trễ trước khi bắt máy (giây)"), value: $autoAnswerDelaySec, range: 0...30, step: 1)
                            Toggle(container.t("Only auto-answer when Call-Info / Auto-Answer header is present", vi: "Chỉ tự động bắt máy khi có header Call-Info / Auto-Answer"), isOn: $autoAnswerHeaderOnly)
                                .font(.system(size: 12))
                        }
                    }

                    formSection(container.t("TLS / mTLS Security", vi: "Bảo mật TLS / mTLS")) {
                        Toggle(container.t("Allow self-signed TLS certificates", vi: "Cho phép chứng chỉ TLS tự ký (Self-signed)"), isOn: $allowSelfSignedTLS)
                            .font(.system(size: 12))

                        VStack(alignment: .leading, spacing: 4) {
                            Text(container.t("Client mTLS Certificate (.p12 / .pem)", vi: "Chứng chỉ Client mTLS (.p12 / .pem)"))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)

                            Text(clientCertPath.isEmpty ? container.t("No certificate selected", vi: "Chưa chọn chứng chỉ") : clientCertPath)
                                .font(.system(size: 10.5).monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .truncationMode(.middle)

                            HStack(spacing: 6) {
                                Button(container.t("Choose certificate...", vi: "Chọn chứng chỉ...")) {
                                    chooseClientCertificate()
                                }
                                .controlSize(.small)

                                if !clientCertPath.isEmpty {
                                    Button(container.t("Remove", vi: "Xóa")) {
                                        clientCertPath = ""
                                    }
                                    .controlSize(.small)
                                }
                            }
                        }
                    }

                    formSection(container.t("Account Status", vi: "Trạng thái tài khoản")) {
                        Toggle(container.t("Enable this account", vi: "Kích hoạt tài khoản này"), isOn: $isEnabled)
                            .font(.system(size: 12))
                        Toggle(container.t("Set as default outbound account", vi: "Đặt làm tài khoản gọi mặc định"), isOn: $isDefault)
                            .font(.system(size: 12))
                    }

                    if let validationError {
                        Text(validationError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
                .padding(16)
            }

            Divider()

            HStack {
                Spacer()
                Button(container.t("Cancel", vi: "Hủy")) {
                    dismiss()
                }
                .buttonStyle(.bordered)

                Button {
                    saveAccount()
                } label: {
                    if isSaving {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Text(container.t("Save Account", vi: "Lưu tài khoản"))
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isSaving)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(width: 430, height: 540)
    }

    private func formSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.primary)

            VStack(alignment: .leading, spacing: 7) {
                content()
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
    }

    private func textInputRow(_ title: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            TextField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
        }
    }

    private func numberStepperRow(
        _ title: String,
        value: Binding<Int>,
        range: ClosedRange<Int>,
        step: Int
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                TextField("", value: value, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 72)
                Stepper("", value: value, in: range, step: step)
                    .labelsHidden()
            }
        }
    }

    private func chooseClientCertificate() {
        let panel = NSOpenPanel()
        panel.title = container.t("Select Client Certificate (.p12 / .pem)", vi: "Chọn chứng chỉ Client (.p12 / .pem)")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false

        var types: [UTType] = [.x509Certificate]
        if let p12 = UTType(filenameExtension: "p12") {
            types.append(p12)
        }
        if let pem = UTType(filenameExtension: "pem") {
            types.append(pem)
        }
        panel.allowedContentTypes = types

        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }
        clientCertPath = url.path
    }

    private func saveAccount() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedServer = sipServer.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedUsername = username.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedName.isEmpty else {
            validationError = container.t("Please enter an account name.", vi: "Vui lòng nhập tên tài khoản.")
            return
        }
        guard !trimmedServer.isEmpty else {
            validationError = container.t("Please enter the SIP Server address.", vi: "Vui lòng nhập địa chỉ SIP Server.")
            return
        }
        guard !trimmedUsername.isEmpty else {
            validationError = container.t("Please enter Username / Extension.", vi: "Vui lòng nhập Username / Số máy nhánh.")
            return
        }

        let trimmedDTMF = transferDTMFCode.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTransferMode: TransferMode = useDTMFTransfer
            ? .dtmfCode(trimmedDTMF.isEmpty ? "*2" : trimmedDTMF)
            : .sipRefer

        let trimmedCert = clientCertPath.trimmingCharacters(in: .whitespacesAndNewlines)

        let updatedAccount = SIPAccount(
            id: accountId,
            name: trimmedName,
            sipServer: trimmedServer,
            outboundProxy: outboundProxy.trimmingCharacters(in: .whitespacesAndNewlines),
            domain: domain.trimmingCharacters(in: .whitespacesAndNewlines),
            username: trimmedUsername,
            authLogin: authLogin.trimmingCharacters(in: .whitespacesAndNewlines),
            displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines),
            transport: transport,
            srtpMode: srtpMode,
            dtmfMode: dtmfMode,
            transferMode: resolvedTransferMode,
            stunServer: stunServer.trimmingCharacters(in: .whitespacesAndNewlines),
            iceEnabled: iceEnabled,
            keepAliveIntervalSec: max(0, keepAliveIntervalSec),
            registerRefreshSec: max(15, registerRefreshSec),
            allowIPRewrite: allowIPRewrite,
            useRport: useRport,
            dialPrefix: dialPrefix.trimmingCharacters(in: .whitespacesAndNewlines),
            autoAnswer: autoAnswer,
            autoAnswerDelaySec: max(0, autoAnswerDelaySec),
            autoAnswerHeaderOnly: autoAnswerHeaderOnly,
            allowSelfSignedTLS: allowSelfSignedTLS,
            clientCertPath: trimmedCert.isEmpty ? nil : trimmedCert,
            isEnabled: isEnabled,
            isDefault: isDefault
        )

        validationError = nil
        isSaving = true
        Task { @MainActor in
            defer { isSaving = false }
            await container.saveAccount(updatedAccount, password: password)
            dismiss()
        }
    }
}

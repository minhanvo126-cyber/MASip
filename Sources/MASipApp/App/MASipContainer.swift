import AppKit
import Combine
import Contacts
import Foundation
import MASipCore

public enum AppTab: Int, CaseIterable, Hashable, Sendable {
    case dialpad = 1
    case history = 2
    case contacts = 3
    case settings = 4

    public var title: String {
        title(language: CoreL10n.currentLanguage)
    }

    public func title(language: AppLanguage) -> String {
        switch self {
        case .dialpad:
            return L10n.t("Dialpad", vi: "Bàn phím", language: language)
        case .history:
            return L10n.t("History", vi: "Lịch sử", language: language)
        case .contacts:
            return L10n.t("Contacts", vi: "Danh bạ", language: language)
        case .settings:
            return L10n.t("Settings", vi: "Cài đặt", language: language)
        }
    }

    public var systemImage: String {
        switch self {
        case .dialpad:
            return "circle.grid.3x3.fill"
        case .history:
            return "clock.fill"
        case .contacts:
            return "person.2.fill"
        case .settings:
            return "gearshape.fill"
        }
    }
}

enum SystemContactsError: LocalizedError {
    case permissionDenied

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return CoreL10n.t(
                "macOS Contacts permission is not granted. Enable it in System Settings -> Privacy & Security -> Contacts.",
                vi: "Chưa được cấp quyền đọc Danh bạ macOS. Vui lòng bật trong System Settings → Privacy & Security → Contacts."
            )
        }
    }
}

@MainActor
final class MASipContainer: ObservableObject {
    @Published var accounts: [SIPAccount] = []
    @Published var settings: AppSettings = AppSettings()
    @Published var callLogs: [CallLogEntry] = []
    @Published var contacts: [ContactEntry] = []
    @Published var systemContacts: [ContactEntry] = []
    @Published var selectedTab: AppTab = .dialpad {
        didSet {
            if selectedTab == .history {
                callManager.resetMissedCallCount()
            }
        }
    }
    @Published var dialInput: String = ""
    @Published var micLevel: Float = 1.0
    @Published var speakerLevel: Float = 1.0
    @Published var isSpeakerMuted: Bool = false
    @Published var statusBannerMessage: String?

    var isMicMutedUI: Bool {
        if callManager.isGlobalMicMuted {
            return true
        }
        let activeCall = callManager.activeCalls.first(where: { $0.state == .confirmed })
            ?? callManager.activeCalls.first(where: { $0.state != .disconnected })
        return activeCall?.isMuted ?? false
    }

    let database: DatabaseService?
    let keychain: KeychainService
    let driver: PJSIPTransportDriver
    let callManager: CallManager
    let audioDeviceManager: AudioDeviceManager
    let recordingService: RecordingService
    let networkMonitor: NetworkResilienceMonitor
    let incomingCallPanelController: IncomingCallPanelController

    var onOpenMainWindow: (() -> Void)?
    var onAlwaysOnTopChanged: ((Bool) -> Void)?

    private var cancellables: Set<AnyCancellable> = []
    private var isBootstrapped = false
    private var isBootstrapping = false
    private var pendingIncomingURLs: [URL] = []
    private var micGainSyncTask: Task<Void, Never>?
    private var speakerGainSyncTask: Task<Void, Never>?
    private var persistAudioLevelsTask: Task<Void, Never>?

    var activeAccount: SIPAccount? {
        if let activeId = callManager.activeAccountId,
           let match = accounts.first(where: { $0.id == activeId }) {
            return match
        }
        return accounts.first(where: { $0.isEnabled && $0.isDefault })
            ?? accounts.first(where: \.isEnabled)
            ?? accounts.first
    }

    init() {
        CoreL10n.setLanguage(.system)
        let (openedDB, dbWarning) = Self.openDatabaseWithFallback()
        self.database = openedDB
        self.keychain = KeychainService()
        self.driver = PJSIPTransportDriver()
        self.callManager = CallManager(driver: driver, database: openedDB)
        self.audioDeviceManager = AudioDeviceManager(driver: driver)
        self.recordingService = RecordingService(driver: driver, database: openedDB)
        self.networkMonitor = NetworkResilienceMonitor()
        self.incomingCallPanelController = IncomingCallPanelController()

        if let dbWarning {
            self.statusBannerMessage = dbWarning
        }

        callManager.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        audioDeviceManager.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        recordingService.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)
    }

    func bootstrap() async {
        guard !isBootstrapped && !isBootstrapping else { return }
        isBootstrapping = true
        defer { isBootstrapping = false }

        do {
            if let loadedSettings = try database?.loadSettings() {
                settings = loadedSettings
                CoreL10n.setLanguage(loadedSettings.appLanguage)
            }
        } catch {
            statusBannerMessage = error.localizedDescription
        }

        accounts = (try? database?.fetchAccounts()) ?? []
        callLogs = (try? database?.fetchCallLogs()) ?? []
        contacts = (try? database?.searchContacts(query: "")) ?? []

        micLevel = max(0.0, min(2.0, settings.micLevel))
        speakerLevel = max(0.0, min(2.0, settings.speakerLevel))

        onAlwaysOnTopChanged?(settings.alwaysOnTop)

        let stunServer = accounts.first {
            $0.isEnabled && !$0.stunServer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }?.stunServer

        do {
            try await driver.initialize(stunServer: stunServer, aecEnabled: settings.aecEnabled)
            try? await driver.setMicGain(micLevel)
            let effectiveSpeaker = isSpeakerMuted ? Float(0.0) : speakerLevel
            try? await driver.setSpeakerGain(effectiveSpeaker)
            audioDeviceManager.setOutputGain(effectiveSpeaker)
        } catch {
            statusBannerMessage = error.localizedDescription
        }

        configureCallManagerHooks()
        callManager.start()

        let passwords = loadPasswords(for: accounts)
        await callManager.syncAccounts(accounts, passwords: passwords)
        await applyCodecPriorities(from: settings)

        audioDeviceManager.refreshDevices()
        audioDeviceManager.selectedInputUID = settings.selectedInputDeviceUID
        audioDeviceManager.selectedOutputUID = settings.selectedOutputDeviceUID
        audioDeviceManager.selectedRingUID = settings.selectedRingDeviceUID
        audioDeviceManager.startHotPlugMonitoring()
        await audioDeviceManager.applyConversationDevices()

        networkMonitor.start { [weak self] in
            Task { @MainActor [weak self] in
                await self?.handleNetworkReady()
            }
        }

        isBootstrapped = true

        if !pendingIncomingURLs.isEmpty {
            let queued = pendingIncomingURLs
            pendingIncomingURLs.removeAll()
            for url in queued {
                handleIncomingURL(url)
            }
        }
    }

    func saveAccount(_ account: SIPAccount, password: String?) async {
        do {
            if account.isDefault {
                for idx in accounts.indices where accounts[idx].id != account.id && accounts[idx].isDefault {
                    accounts[idx].isDefault = false
                    try database?.upsertAccount(accounts[idx])
                }
            }

            try database?.upsertAccount(account)

            if let password {
                try keychain.savePassword(password, forAccountId: account.id)
            }

            accounts = (try database?.fetchAccounts()) ?? upsertInMemory(account, into: accounts)
            if account.isDefault && account.isEnabled {
                callManager.activeAccountId = account.id
            }

            await callManager.syncAccounts(accounts, passwords: loadPasswords(for: accounts))
        } catch {
            statusBannerMessage = error.localizedDescription
        }
    }

    func deleteAccount(id: UUID) async {
        do {
            try database?.deleteAccount(id: id)
            try? keychain.deletePassword(forAccountId: id)

            accounts.removeAll { $0.id == id }
            if !accounts.contains(where: { $0.isDefault && $0.isEnabled }),
               let firstEnabledIndex = accounts.firstIndex(where: \.isEnabled) {
                accounts[firstEnabledIndex].isDefault = true
                try? database?.upsertAccount(accounts[firstEnabledIndex])
            }

            await callManager.syncAccounts(accounts, passwords: loadPasswords(for: accounts))
        } catch {
            statusBannerMessage = error.localizedDescription
        }
    }

    func selectDefaultAccount(id: UUID) async {
        var didChange = false
        for idx in accounts.indices {
            let shouldBeDefault = accounts[idx].id == id
            if accounts[idx].isDefault != shouldBeDefault {
                accounts[idx].isDefault = shouldBeDefault
                try? database?.upsertAccount(accounts[idx])
                didChange = true
            }
        }

        if let target = accounts.first(where: { $0.id == id && $0.isEnabled }) {
            callManager.activeAccountId = target.id
        }

        if didChange {
            accounts = (try? database?.fetchAccounts()) ?? accounts
        }
        await callManager.syncAccounts(accounts, passwords: loadPasswords(for: accounts))
    }

    func toggleDND() {
        callManager.isDNDEnabled.toggle()
        if callManager.isDNDEnabled {
            audioDeviceManager.stopRinging()
            incomingCallPanelController.hideAll()
        }
    }

    func toggleAutoAnswerForActiveAccount() async {
        guard let target = activeAccount else { return }
        await updateActiveAccountAutoAnswer(
            enabled: !target.autoAnswer,
            delaySec: target.autoAnswerDelaySec,
            headerOnly: target.autoAnswerHeaderOnly
        )
    }

    func updateActiveAccountAutoAnswer(enabled: Bool, delaySec: Int, headerOnly: Bool) async {
        guard let target = activeAccount else { return }
        var updated = target
        updated.autoAnswer = enabled
        updated.autoAnswerDelaySec = max(0, delaySec)
        updated.autoAnswerHeaderOnly = headerOnly

        // Cập nhật lạc quan ngay trên @MainActor để nút AA và Settings phản hồi 0ms
        accounts = upsertInMemory(updated, into: accounts)
        callManager.updateAccountSettingsLocally(updated)

        do {
            try database?.upsertAccount(updated)
        } catch {
            statusBannerMessage = error.localizedDescription
        }
    }

    func saveSettings(_ newSettings: AppSettings) async {
        let previous = settings
        do {
            try database?.saveSettings(newSettings)
            settings = newSettings
            CoreL10n.setLanguage(newSettings.appLanguage)

            audioDeviceManager.selectedInputUID = newSettings.selectedInputDeviceUID
            audioDeviceManager.selectedOutputUID = newSettings.selectedOutputDeviceUID
            audioDeviceManager.selectedRingUID = newSettings.selectedRingDeviceUID
            await audioDeviceManager.applyConversationDevices()

            if previous.aecEnabled != newSettings.aecEnabled {
                try? await driver.setAECEnabled(newSettings.aecEnabled)
            }

            if previous.codecOrder != newSettings.codecOrder || previous.disabledCodecs != newSettings.disabledCodecs {
                await applyCodecPriorities(from: newSettings)
            }

            if previous.alwaysOnTop != newSettings.alwaysOnTop {
                onAlwaysOnTopChanged?(newSettings.alwaysOnTop)
            }
        } catch {
            statusBannerMessage = error.localizedDescription
        }
    }

    func applyMicGain(_ level: Float) {
        let clamped = max(0.0, min(2.0, level))
        micLevel = clamped
        scheduleMicGainSync()
        schedulePersistAudioLevels()
    }

    func applySpeakerGain(_ level: Float) {
        let clamped = max(0.0, min(2.0, level))
        speakerLevel = clamped
        if isSpeakerMuted && clamped > 0.005 {
            isSpeakerMuted = false
        }
        let effective = isSpeakerMuted ? Float(0.0) : clamped
        audioDeviceManager.setOutputGain(effective)
        scheduleSpeakerGainSync()
        schedulePersistAudioLevels()
    }

    func toggleSpeakerMute() {
        isSpeakerMuted.toggle()
        if !isSpeakerMuted && speakerLevel <= 0.005 {
            speakerLevel = 1.0
            schedulePersistAudioLevels()
        }
        let effective = isSpeakerMuted ? Float(0.0) : speakerLevel
        audioDeviceManager.setOutputGain(effective)
        scheduleSpeakerGainSync()
    }

    func toggleProactiveMicMute() {
        let shouldMute = !isMicMutedUI
        if !shouldMute && micLevel <= 0.005 {
            micLevel = 1.0
            scheduleMicGainSync()
            schedulePersistAudioLevels()
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.callManager.setGlobalMicMuted(shouldMute)
            } catch {
                self.statusBannerMessage = error.localizedDescription
            }
        }
    }

    func toggleRecording(for call: CallSession) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.recordingService.toggleRecording(for: call, settings: self.settings)
                let isRec = self.recordingService.activeRecorderCallUUIDs.contains(call.uuid)
                self.callManager.setRecordingState(isRec, for: call.uuid)
            } catch {
                self.statusBannerMessage = error.localizedDescription
            }
        }
    }

    func toggleMuteForActiveCall() {
        toggleProactiveMicMute()
    }

    private func scheduleMicGainSync() {
        micGainSyncTask?.cancel()
        micGainSyncTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled {
                let target = self.micLevel
                try? await self.driver.setMicGain(target)
                if Task.isCancelled || abs(self.micLevel - target) < 0.0001 {
                    break
                }
            }
        }
    }

    private func scheduleSpeakerGainSync() {
        speakerGainSyncTask?.cancel()
        speakerGainSyncTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled {
                let target = self.isSpeakerMuted ? Float(0.0) : self.speakerLevel
                try? await self.driver.setSpeakerGain(target)
                let latest = self.isSpeakerMuted ? Float(0.0) : self.speakerLevel
                if Task.isCancelled || abs(latest - target) < 0.0001 {
                    break
                }
            }
        }
    }

    private func schedulePersistAudioLevels() {
        persistAudioLevelsTask?.cancel()
        persistAudioLevelsTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard let self, !Task.isCancelled else { return }
            var updated = self.settings
            updated.micLevel = self.micLevel
            updated.speakerLevel = self.speakerLevel
            if updated != self.settings {
                self.settings = updated
                try? self.database?.saveSettings(updated)
            }
        }
    }

    func toggleHoldForActiveCall() {
        guard let target = callManager.activeCalls.first(where: { $0.state == .confirmed })
            ?? callManager.activeCalls.first(where: { $0.state == .localHold }) else {
            return
        }
        Task { @MainActor [weak self] in
            do {
                try await self?.callManager.toggleHold(callUUID: target.uuid)
            } catch {
                self?.statusBannerMessage = error.localizedDescription
            }
        }
    }

    func toggleRecordingForActiveCall() {
        guard let target = callManager.activeCalls.first(where: { $0.state == .confirmed })
            ?? callManager.activeCalls.first(where: { $0.state == .localHold || $0.state == .remoteHold })
            ?? callManager.activeCalls.first else {
            return
        }
        toggleRecording(for: target)
    }

    func reloadCallLogs(missedOnly: Bool = false, search: String = "") {
        callLogs = (try? database?.fetchCallLogs(filterMissedOnly: missedOnly, search: search)) ?? []
    }

    func updateCallNote(callId: UUID, note: String) {
        do {
            try database?.updateCallNote(callId: callId, note: note)
            if let index = callLogs.firstIndex(where: { $0.id == callId }) {
                callLogs[index].note = note
            }
        } catch {
            statusBannerMessage = error.localizedDescription
        }
    }

    func deleteCallLog(id: UUID) {
        do {
            try database?.deleteCallLog(id: id)
            callLogs.removeAll { $0.id == id }
        } catch {
            statusBannerMessage = error.localizedDescription
        }
    }

    func reloadContacts(query: String = "") {
        contacts = (try? database?.searchContacts(query: query)) ?? []
    }

    func saveContact(_ contact: ContactEntry) {
        do {
            try database?.upsertContact(contact)
            reloadContacts()
        } catch {
            statusBannerMessage = error.localizedDescription
        }
    }

    func deleteContact(id: UUID) {
        do {
            try database?.deleteContact(id: id)
            contacts.removeAll { $0.id == id }
        } catch {
            statusBannerMessage = error.localizedDescription
        }
    }

    func importContactsFromCSV(_ csv: String) throws -> Int {
        let imported = try CSVContactCodec.importCSV(csv)
        for contact in imported {
            try database?.upsertContact(contact)
        }
        reloadContacts()
        return imported.count
    }

    func exportContactsToCSV() -> String {
        CSVContactCodec.exportCSV(contacts: contacts)
    }

    func importSystemContacts() async throws -> Int {
        let status = CNContactStore.authorizationStatus(for: .contacts)
        if status == .denied || status == .restricted {
            throw SystemContactsError.permissionDenied
        }

        if status == .notDetermined {
            let granted: Bool = try await withCheckedThrowingContinuation { continuation in
                let store = CNContactStore()
                store.requestAccess(for: .contacts) { allowed, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume(returning: allowed)
                    }
                }
            }
            guard granted else {
                throw SystemContactsError.permissionDenied
            }
        }

        let fetched: [ContactEntry] = try await Task.detached(priority: .userInitiated) {
            let store = CNContactStore()
            let keys: [CNKeyDescriptor] = [
                CNContactGivenNameKey as CNKeyDescriptor,
                CNContactMiddleNameKey as CNKeyDescriptor,
                CNContactFamilyNameKey as CNKeyDescriptor,
                CNContactOrganizationNameKey as CNKeyDescriptor,
                CNContactPhoneNumbersKey as CNKeyDescriptor
            ]
            let request = CNContactFetchRequest(keysToFetch: keys)
            var entries: [ContactEntry] = []

            try store.enumerateContacts(with: request) { cnContact, _ in
                let phoneNumbers = cnContact.phoneNumbers
                    .map { $0.value.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                guard let primary = phoneNumbers.first else {
                    return
                }
                let secondary = phoneNumbers.dropFirst().first

                let nameParts = [
                    cnContact.familyName,
                    cnContact.middleName,
                    cnContact.givenName
                ]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }

                let org = cnContact.organizationName.trimmingCharacters(in: .whitespacesAndNewlines)
                let resolvedName = nameParts.isEmpty ? (org.isEmpty ? primary : org) : nameParts.joined(separator: " ")

                entries.append(
                    ContactEntry(
                        name: resolvedName,
                        primaryNumber: primary,
                        secondaryNumber: secondary,
                        company: org.isEmpty ? nil : org,
                        notes: nil,
                        isSystemContact: true
                    )
                )
            }

            entries.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            return entries
        }.value

        systemContacts = fetched
        return fetched.count
    }

    func exportBackupJSON() throws -> Data {
        try ConfigBackupService.exportJSON(accounts: accounts, settings: settings)
    }

    func importBackupJSON(_ data: Data) async throws {
        let imported = try ConfigBackupService.importJSON(data)
        for account in imported.accounts {
            try database?.upsertAccount(account)
        }
        accounts = (try? database?.fetchAccounts()) ?? imported.accounts
        await saveSettings(imported.settings)
        await callManager.syncAccounts(accounts, passwords: loadPasswords(for: accounts))
    }

    func openRecordingsFolder() {
        let rawPath = settings.recordingsDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedPath = rawPath.isEmpty ? AppSettings.defaultRecordingsDirectory : rawPath
        let folderURL = URL(fileURLWithPath: resolvedPath, isDirectory: true)
        try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folderURL)
    }

    func handleIncomingURL(_ url: URL) {
        guard let target = URLSchemeHandler.extractDialTarget(from: url) else {
            return
        }

        if !isBootstrapped {
            pendingIncomingURLs.append(url)
            return
        }

        dialInput = target
        selectedTab = .dialpad
        onOpenMainWindow?()

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                _ = try await self.callManager.makeCall(rawInput: target)
            } catch {
                self.statusBannerMessage = error.localizedDescription
            }
        }
    }

    func shutdown() {
        micGainSyncTask?.cancel()
        speakerGainSyncTask?.cancel()
        persistAudioLevelsTask?.cancel()
        networkMonitor.stop()
        audioDeviceManager.stopRinging()
        audioDeviceManager.stopHotPlugMonitoring()
        incomingCallPanelController.hideAll()
        callManager.stop()

        let driverRef = driver
        Task {
            await driverRef.shutdown()
        }
    }

    // MARK: - Private Helpers

    private func configureCallManagerHooks() {
        callManager.onCallConfirmed = { [weak self] session in
            guard let self else { return }
            self.incomingCallPanelController.hide(callUUID: session.uuid)
            if !self.callManager.activeCalls.contains(where: { $0.state == .incoming }) {
                self.audioDeviceManager.stopRinging()
            }

            Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    try await self.recordingService.startIfAutoRecordEnabled(for: session, settings: self.settings)
                    let isRec = self.recordingService.activeRecorderCallUUIDs.contains(session.uuid)
                    self.callManager.setRecordingState(isRec, for: session.uuid)
                } catch {
                    self.statusBannerMessage = error.localizedDescription
                }
            }
        }

        callManager.onCallEnded = { [weak self] session, logEntry in
            guard let self else { return }
            self.incomingCallPanelController.hide(callUUID: session.uuid)
            if !self.callManager.activeCalls.contains(where: { $0.state == .incoming }) {
                self.audioDeviceManager.stopRinging()
            }

            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.recordingService.finalizeRecording(
                    for: session.uuid,
                    dbCallLogId: logEntry.id,
                    keepOriginalWav: self.settings.keepOriginalWav
                )
                self.reloadCallLogs()
            }
        }

        callManager.onIncomingCallRinging = { [weak self] session in
            guard let self else { return }
            let hasOtherActiveCall = self.callManager.activeCalls.contains {
                $0.uuid != session.uuid && $0.state != .disconnected
            }

            if hasOtherActiveCall {
                if self.settings.singleCallBeepEnabled {
                    self.audioDeviceManager.playSingleCallBeep()
                }
            } else {
                let ringURL: URL?
                if let customPath = self.settings.customRingtonePath?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !customPath.isEmpty {
                    ringURL = URL(fileURLWithPath: customPath)
                } else {
                    ringURL = nil
                }
                self.audioDeviceManager.startRinging(customSoundURL: ringURL)
            }

            let receivingAccount = self.callManager.account(for: session.accountId)
            let accountLabel: String
            if let receivingAccount {
                accountLabel = receivingAccount.username.isEmpty
                    ? receivingAccount.name
                    : "\(receivingAccount.name) (\(receivingAccount.username))"
            } else {
                accountLabel = "SIP"
            }

            self.incomingCallPanelController.show(
                call: session,
                accountLabel: accountLabel,
                isCallWaiting: hasOtherActiveCall,
                language: self.settings.appLanguage,
                onAnswer: { [weak self] callUUID in
                    Task { @MainActor [weak self] in
                        try? await self?.callManager.answer(callUUID: callUUID)
                    }
                },
                onReject: { [weak self] callUUID in
                    Task { @MainActor [weak self] in
                        try? await self?.callManager.hangup(callUUID: callUUID, statusCode: 486)
                    }
                },
                onSilence: { [weak self] _ in
                    self?.audioDeviceManager.stopRinging()
                }
            )
        }

        callManager.onStopRinging = { [weak self] callUUID in
            guard let self else { return }
            self.audioDeviceManager.stopRinging()
            self.incomingCallPanelController.hide(callUUID: callUUID)
        }
    }

    private func handleNetworkReady() async {
        try? await driver.handleIPChange()
        await callManager.syncAccounts(accounts, passwords: loadPasswords(for: accounts))
    }

    private func applyCodecPriorities(from currentSettings: AppSettings) async {
        let ordered = currentSettings.codecOrder.isEmpty
            ? AppSettings.defaultCodecOrder
            : currentSettings.codecOrder

        var priorities: [(prefix: String, priority: UInt8)] = []
        priorities.reserveCapacity(ordered.count)

        for (index, codec) in ordered.enumerated() {
            let prefix = String(codec.split(separator: "/").first ?? Substring(codec))
            guard !prefix.isEmpty else { continue }

            let isDisabled = currentSettings.disabledCodecs.contains(codec)
                || currentSettings.disabledCodecs.contains(prefix)
            let weight: UInt8 = isDisabled ? 0 : UInt8(max(1, 250 - index * 10))
            priorities.append((prefix: prefix, priority: weight))
        }

        try? await driver.setCodecPriorities(priorities)
    }

    private func loadPasswords(for accounts: [SIPAccount]) -> [UUID: String] {
        var result: [UUID: String] = [:]
        for account in accounts {
            if let password = try? keychain.loadPassword(forAccountId: account.id) {
                result[account.id] = password
            }
        }
        return result
    }

    private func upsertInMemory(_ account: SIPAccount, into list: [SIPAccount]) -> [SIPAccount] {
        var next = list
        if let index = next.firstIndex(where: { $0.id == account.id }) {
            next[index] = account
        } else {
            next.append(account)
        }
        return next.sorted { lhs, rhs in
            if lhs.isDefault != rhs.isDefault {
                return lhs.isDefault
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    private static func openDatabaseWithFallback() -> (DatabaseService?, String?) {
        let fm = FileManager.default
        if let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            let primaryURL = appSupport
                .appendingPathComponent("MASip", isDirectory: true)
                .appendingPathComponent("masip.sqlite")
            do {
                let db = try DatabaseService(path: primaryURL.path)
                return (db, nil)
            } catch {
                // Fall back to temporary directory if Application Support cannot be created/opened
            }
        }

        let tempURL = fm.temporaryDirectory
            .appendingPathComponent("MASip", isDirectory: true)
            .appendingPathComponent("masip.sqlite")
        if let db = try? DatabaseService(path: tempURL.path) {
            return (db, CoreL10n.t("Using temporary database because Application Support is not writable.", vi: "Đang dùng cơ sở dữ liệu tạm vì không thể ghi vào Application Support."))
        }

        if let memoryDB = try? DatabaseService(path: ":memory:") {
            return (memoryDB, CoreL10n.t("Using in-memory database; data will not persist after quit.", vi: "Đang dùng cơ sở dữ liệu bộ nhớ tạm; dữ liệu sẽ không lưu sau khi thoát."))
        }

        return (nil, CoreL10n.t("Unable to initialize local SQLite database.", vi: "Không thể khởi tạo cơ sở dữ liệu SQLite cục bộ."))
    }
}

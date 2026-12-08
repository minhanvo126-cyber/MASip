import AppKit
import AVFoundation
import MASipCore
import SwiftUI

@MainActor
final class RecordingPlaybackController: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var activeRecordingPath: String?
    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published var errorMessage: String?

    private var player: AVAudioPlayer?
    private var progressTimer: Timer?

    func togglePlay(path: String) {
        if activeRecordingPath == path, let player {
            if player.isPlaying {
                player.pause()
                isPlaying = false
                stopTimer()
            } else {
                if currentTime >= duration && duration > 0 {
                    player.currentTime = 0
                    currentTime = 0
                }
                if player.play() {
                    isPlaying = true
                    startTimer()
                } else {
                    errorMessage = CoreL10n.t("Unable to resume recording playback.", vi: "Không thể tiếp tục phát tệp ghi âm.")
                }
            }
            return
        }

        startNewPlayback(path: path)
    }

    func seek(to time: TimeInterval) {
        guard let player else { return }
        let clamped = max(0, min(time, player.duration))
        player.currentTime = clamped
        currentTime = clamped
    }

    func stop() {
        stopTimer()
        player?.stop()
        player = nil
        activeRecordingPath = nil
        isPlaying = false
        currentTime = 0
        duration = 0
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let finishedPath = player.url?.path
        Task { @MainActor [weak self] in
            guard let self,
                  let activePath = self.activeRecordingPath,
                  finishedPath == nil || finishedPath == activePath else {
                return
            }
            self.stopTimer()
            self.isPlaying = false
            self.currentTime = flag ? self.duration : 0
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        let failedPath = player.url?.path
        let message = error?.localizedDescription ?? CoreL10n.t("Audio recording decoding error.", vi: "Lỗi giải mã tệp ghi âm.")
        Task { @MainActor [weak self] in
            guard let self,
                  let activePath = self.activeRecordingPath,
                  failedPath == nil || failedPath == activePath else {
                return
            }
            self.stop()
            self.errorMessage = message
        }
    }

    // MARK: - Private Helpers

    private func startNewPlayback(path: String) {
        stop()
        errorMessage = nil

        let fileURL = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            errorMessage = CoreL10n.t("Recording file no longer exists.", vi: "Tệp ghi âm không còn tồn tại.")
            return
        }

        do {
            let newPlayer = try AVAudioPlayer(contentsOf: fileURL)
            newPlayer.delegate = self
            newPlayer.prepareToPlay()

            guard newPlayer.play() else {
                errorMessage = CoreL10n.t("Unable to play recording file.", vi: "Không thể phát tệp ghi âm.")
                return
            }

            player = newPlayer
            activeRecordingPath = path
            duration = max(0, newPlayer.duration)
            currentTime = 0
            isPlaying = true
            startTimer()
        } catch {
            errorMessage = CoreL10n.t("Unable to open recording: \(error.localizedDescription)", vi: "Không thể mở ghi âm: \(error.localizedDescription)")
        }
    }

    private func startTimer() {
        stopTimer()
        let timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncProgress()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        progressTimer = timer
    }

    private func stopTimer() {
        progressTimer?.invalidate()
        progressTimer = nil
    }

    private func syncProgress() {
        guard let player else {
            stopTimer()
            return
        }
        currentTime = player.currentTime
        duration = max(0, player.duration)
        if !player.isPlaying {
            isPlaying = false
            stopTimer()
        }
    }
}

@MainActor
struct CallHistoryView: View {
    @ObservedObject var container: MASipContainer
    @StateObject private var playerController = RecordingPlaybackController()

    @State private var missedOnly = false
    @State private var searchQuery = ""
    @State private var editingNoteEntry: CallLogEntry?
    @State private var copiedLogId: UUID?

    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "dd/MM HH:mm"
        return formatter
    }()

    var body: some View {
        VStack(spacing: 8) {
            filterAndSearchHeader

            if let playbackError = playerController.errorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                    Text(playbackError)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer()
                    Button {
                        playerController.errorMessage = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(SnappyButtonStyle())
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.orange.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .padding(.horizontal, 10)
            }

            if container.callLogs.isEmpty {
                emptyStateView
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 7) {
                        ForEach(container.callLogs) { entry in
                            callLogRow(for: entry)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)
                }
            }
        }
        .padding(.top, 8)
        .onAppear {
            container.reloadCallLogs(missedOnly: missedOnly, search: searchQuery)
        }
        .onDisappear {
            playerController.stop()
        }
        .onChange(of: missedOnly) { newValue in
            container.reloadCallLogs(missedOnly: newValue, search: searchQuery)
        }
        .onChange(of: searchQuery) { newValue in
            container.reloadCallLogs(missedOnly: missedOnly, search: newValue)
        }
        .sheet(item: $editingNoteEntry) { entry in
            CallNoteEditorSheet(entry: entry, language: container.appLanguage) { updatedNote in
                container.updateCallNote(callId: entry.id, note: updatedNote)
            }
        }
    }

    // MARK: - Header

    private var filterAndSearchHeader: some View {
        VStack(spacing: 7) {
            Picker(container.t("Filter history", vi: "Lọc lịch sử"), selection: $missedOnly) {
                Text(container.t("All", vi: "Tất cả")).tag(false)
                Text(container.t("Missed", vi: "Cuộc gọi nhỡ")).tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)

                TextField(container.t("Search name, number, or note...", vi: "Tìm tên, số ĐT hoặc ghi chú..."), text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))

                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(SnappyButtonStyle())
                    .help(container.t("Clear search", vi: "Xóa từ khóa"))
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
            )
        }
        .padding(.horizontal, 10)
    }

    // MARK: - Empty State

    private var emptyStateView: some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: missedOnly ? "phone.down.circle" : "clock.badge.questionmark")
                .font(.system(size: 28))
                .foregroundStyle(.secondary)
            Text(missedOnly ? container.t("No missed calls", vi: "Không có cuộc gọi nhỡ") : container.t("No call history yet", vi: "Chưa có lịch sử cuộc gọi"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
            Text(searchQuery.isEmpty
                ? container.t("Incoming and outgoing calls will appear here automatically.", vi: "Các cuộc gọi đến và gọi đi sẽ tự động lưu tại đây.")
                : container.t("No calls match \"\(searchQuery)\".", vi: "Không tìm thấy kết quả khớp với \"\(searchQuery)\"."))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Row Card

    private func callLogRow(for entry: CallLogEntry) -> some View {
        let directionInfo = directionPresentation(for: entry)
        let cleanedNumber = Self.cleanDisplayNumber(from: entry.remoteURI)
        let displayTitle: String
        let displaySubtitle: String
        if let name = entry.remoteName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !name.isEmpty,
           name != cleanedNumber {
            displayTitle = name
            displaySubtitle = cleanedNumber
        } else {
            displayTitle = cleanedNumber.isEmpty ? entry.remoteURI : cleanedNumber
            displaySubtitle = ""
        }

        let validRecordingPath = existingRecordingPath(for: entry)
        let trimmedNote = entry.note.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: directionInfo.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(directionInfo.color)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(directionInfo.color.opacity(0.14)))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(displayTitle)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        if !displaySubtitle.isEmpty {
                            Text(displaySubtitle)
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    HStack(spacing: 6) {
                        Text(Self.timestampFormatter.string(from: entry.startedAt))
                            .font(.system(size: 10.5).monospacedDigit())
                            .foregroundStyle(.secondary)

                        Text("•")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)

                        Text(Self.formattedDuration(seconds: entry.durationSec))
                            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(.secondary)

                        Text("SIP \(entry.sipStatusCode)")
                            .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(
                                Capsule().fill(sipCodeColor(entry.sipStatusCode).opacity(0.14))
                            )
                            .foregroundStyle(sipCodeColor(entry.sipStatusCode))
                    }
                }

                Spacer(minLength: 2)

                rowActionButtons(for: entry, dialNumber: cleanedNumber.isEmpty ? entry.remoteURI : cleanedNumber)
            }

            if !trimmedNote.isEmpty {
                HStack(alignment: .top, spacing: 5) {
                    Image(systemName: "note.text")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                    Text(trimmedNote)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                )
            }

            if let recPath = validRecordingPath {
                recordingMiniPlayer(for: recPath)
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private func rowActionButtons(for entry: CallLogEntry, dialNumber: String) -> some View {
        HStack(spacing: 4) {
            Button {
                callBack(number: dialNumber)
            } label: {
                Image(systemName: "phone.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .frame(width: 24, height: 24)
                    .foregroundStyle(.white)
                    .background(Circle().fill(Color.green))
            }
            .buttonStyle(SnappyButtonStyle())
            .help(container.t("Call back \(dialNumber)", vi: "Gọi lại \(dialNumber)"))

            Button {
                editingNoteEntry = entry
            } label: {
                Image(systemName: entry.note.isEmpty ? "square.and.pencil" : "note.text.badge.plus")
                    .font(.system(size: 11))
                    .frame(width: 24, height: 24)
                    .foregroundStyle(.primary)
                    .background(Circle().fill(Color.primary.opacity(0.07)))
            }
            .buttonStyle(SnappyButtonStyle())
            .help(container.t("Edit note", vi: "Sửa ghi chú"))

            Button {
                copyNumber(dialNumber, logId: entry.id)
            } label: {
                Image(systemName: copiedLogId == entry.id ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 10.5))
                    .frame(width: 24, height: 24)
                    .foregroundStyle(copiedLogId == entry.id ? .green : .primary)
                    .background(Circle().fill(Color.primary.opacity(0.07)))
            }
            .buttonStyle(SnappyButtonStyle())
            .help(container.t("Copy number", vi: "Copy số"))

            Button {
                if let recPath = entry.recordingPath,
                   playerController.activeRecordingPath == recPath {
                    playerController.stop()
                }
                container.deleteCallLog(id: entry.id)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 10.5))
                    .frame(width: 24, height: 24)
                    .foregroundStyle(.red)
                    .background(Circle().fill(Color.red.opacity(0.1)))
            }
            .buttonStyle(SnappyButtonStyle())
            .help(container.t("Delete entry", vi: "Xóa dòng lịch sử"))
        }
    }

    private func recordingMiniPlayer(for path: String) -> some View {
        let isCurrent = playerController.activeRecordingPath == path
        let isPlaying = isCurrent && playerController.isPlaying
        let duration = isCurrent ? max(playerController.duration, 0.01) : 1.0
        let current = isCurrent ? min(playerController.currentTime, duration) : 0.0

        return HStack(spacing: 7) {
            Button {
                playerController.togglePlay(path: path)
            } label: {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .frame(width: 22, height: 22)
                    .foregroundStyle(.white)
                    .background(Circle().fill(Color.accentColor))
            }
            .buttonStyle(SnappyButtonStyle())
            .help(isPlaying ? container.t("Pause recording", vi: "Tạm dừng ghi âm") : container.t("Play recording", vi: "Nghe lại ghi âm"))

            if isCurrent {
                Slider(
                    value: Binding(
                        get: { current },
                        set: { playerController.seek(to: $0) }
                    ),
                    in: 0...duration
                )
                .controlSize(.mini)

                Text("\(Self.formattedDuration(seconds: Int(current)))/\(Self.formattedDuration(seconds: Int(playerController.duration)))")
                    .font(.system(size: 9.5).monospacedDigit())
                    .foregroundStyle(.secondary)
            } else {
                Text(URL(fileURLWithPath: path).lastPathComponent)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 2)
            }

            Button {
                let url = URL(fileURLWithPath: path)
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } label: {
                Image(systemName: "folder")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.06)))
            }
            .buttonStyle(SnappyButtonStyle())
            .help(container.t("Reveal in Finder", vi: "Mở trong Finder"))
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.accentColor.opacity(0.08))
        )
    }

    // MARK: - Actions & Helpers

    private func callBack(number: String) {
        let trimmed = number.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        container.dialInput = trimmed
        container.selectedTab = .dialpad
        Task { @MainActor in
            do {
                _ = try await container.callManager.makeCall(rawInput: trimmed)
            } catch {
                container.statusBannerMessage = error.localizedDescription
            }
        }
    }

    private func copyNumber(_ number: String, logId: UUID) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(number, forType: .string)
        copiedLogId = logId
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if copiedLogId == logId {
                copiedLogId = nil
            }
        }
    }

    private func existingRecordingPath(for entry: CallLogEntry) -> String? {
        guard let raw = entry.recordingPath?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              FileManager.default.fileExists(atPath: raw) else {
            return nil
        }
        return raw
    }

    private func directionPresentation(for entry: CallLogEntry) -> (symbol: String, color: Color) {
        if entry.direction == .missed || entry.outcome == .missed {
            return ("phone.arrow.down.left.fill", .red)
        }
        switch entry.direction {
        case .incoming:
            return ("phone.arrow.down.left.fill", .green)
        case .outgoing:
            return ("phone.arrow.up.right.fill", .blue)
        case .missed:
            return ("phone.arrow.down.left.fill", .red)
        }
    }

    private func sipCodeColor(_ code: Int) -> Color {
        if (200..<300).contains(code) {
            return .green
        } else if code == 486 || code == 603 || code == 487 {
            return .orange
        }
        return .red
    }

    private static func formattedDuration(seconds: Int) -> String {
        let safe = max(0, seconds)
        let hours = safe / 3600
        let minutes = (safe % 3600) / 60
        let secs = safe % 60
        if hours > 0 {
            return String(format: "%02d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

    private static func cleanDisplayNumber(from remoteURI: String) -> String {
        var working = remoteURI.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = working.lowercased()
        if lower.hasPrefix("sips:") {
            working = String(working.dropFirst(5))
        } else if lower.hasPrefix("sip:") {
            working = String(working.dropFirst(4))
        } else if lower.hasPrefix("tel:") {
            working = String(working.dropFirst(4))
        }
        if let semiIndex = working.firstIndex(of: ";") {
            working = String(working[..<semiIndex])
        }
        if let atIndex = working.firstIndex(of: "@") {
            working = String(working[..<atIndex])
        }
        return working
    }
}

// MARK: - Note Editor Sheet

@MainActor
private struct CallNoteEditorSheet: View {
    let entry: CallLogEntry
    let language: AppLanguage
    let onSave: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var noteText: String

    init(entry: CallLogEntry, language: AppLanguage = .system, onSave: @escaping (String) -> Void) {
        self.entry = entry
        self.language = language
        self.onSave = onSave
        self._noteText = State(initialValue: entry.note)
    }

    private func t(_ en: String, vi: String) -> String {
        L10n.t(en, vi: vi, language: language)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("Call Note", vi: "Ghi chú cuộc gọi"))
                        .font(.headline)
                    Text(entry.remoteName ?? entry.remoteURI)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button(t("Close", vi: "Đóng")) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }

            TextEditor(text: $noteText)
                .font(.system(size: 12.5))
                .frame(height: 110)
                .padding(6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(nsColor: .textBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
                )

            HStack {
                Button(t("Clear", vi: "Xóa ghi chú")) {
                    noteText = ""
                }
                .buttonStyle(.bordered)
                .disabled(noteText.isEmpty)

                Spacer()

                Button(t("Cancel", vi: "Hủy")) {
                    dismiss()
                }
                .buttonStyle(.bordered)

                Button(t("Save", vi: "Lưu ghi chú")) {
                    onSave(noteText.trimmingCharacters(in: .whitespacesAndNewlines))
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 310)
    }
}

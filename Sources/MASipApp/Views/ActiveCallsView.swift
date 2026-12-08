import MASipCore
import SwiftUI

@MainActor
struct ActiveCallsView: View {
    @ObservedObject var container: MASipContainer
    @State private var transferTargetCall: CallSession?

    private var conferenceEligibleCount: Int {
        container.callManager.activeCalls.filter {
            $0.state == .confirmed || $0.state == .localHold
        }.count
    }

    var body: some View {
        VStack(spacing: 6) {
            if conferenceEligibleCount >= 2 {
                Button {
                    Task { @MainActor in
                        do {
                            try await container.callManager.mergeConference()
                        } catch {
                            container.statusBannerMessage = error.localizedDescription
                        }
                    }
                } label: {
                    Label(container.t("Merge Conference", vi: "Gộp Hội nghị (Conference)"), systemImage: "person.3.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .foregroundStyle(.white)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.indigo)
                        )
                }
                .buttonStyle(SnappyButtonStyle())
                .padding(.horizontal, 10)
                .padding(.top, 6)
            }

            ScrollView(.vertical, showsIndicators: container.callManager.activeCalls.count > 1) {
                VStack(spacing: 6) {
                    ForEach(container.callManager.activeCalls) { call in
                        callLineCard(for: call)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
            .frame(maxHeight: container.callManager.activeCalls.count > 1 ? 210 : 145)
        }
        .sheet(item: $transferTargetCall) { call in
            TransferCallSheet(container: container, call: call)
        }
    }

    // MARK: - Call Line Card

    private func callLineCard(for call: CallSession) -> some View {
        let statusInfo = callStatusPresentation(for: call)
        let isRecording = call.isRecording || container.recordingService.activeRecorderCallUUIDs.contains(call.uuid)
        let cleanedNumber = Self.cleanDisplayNumber(from: call.remoteURI)
        let titleText: String
        let subtitleText: String
        if let name = call.remoteName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !name.isEmpty,
           name != cleanedNumber {
            titleText = name
            subtitleText = cleanedNumber
        } else {
            titleText = cleanedNumber.isEmpty ? call.remoteURI : cleanedNumber
            subtitleText = ""
        }

        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Circle()
                    .fill(statusInfo.color)
                    .frame(width: 7, height: 7)

                Text(statusInfo.label)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(statusInfo.color)

                if call.isConsultationCall {
                    Text(container.t("Consult", vi: "Tham vấn"))
                        .font(.system(size: 9.5, weight: .semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.blue.opacity(0.16)))
                        .foregroundStyle(.blue)
                }

                if isRecording {
                    Text("● REC")
                        .font(.system(size: 9.5, weight: .bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.red.opacity(0.16)))
                        .foregroundStyle(.red)
                }

                Spacer(minLength: 4)

                CallDurationText(connectTime: call.connectTime)
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(titleText)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                if !subtitleText.isEmpty {
                    Text(subtitleText)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()
            }

            if call.isConsultationCall, let customerUUID = call.consultingForCallUUID {
                HStack(spacing: 6) {
                    Button {
                        Task { @MainActor in
                            do {
                                try await container.callManager.completeAttendedTransfer(
                                    customerCallUUID: customerUUID,
                                    colleagueCallUUID: call.uuid
                                )
                            } catch {
                                container.statusBannerMessage = error.localizedDescription
                            }
                        }
                    } label: {
                        Label(container.t("Complete Transfer", vi: "Nối máy A↔B"), systemImage: "arrow.triangle.swap")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .foregroundStyle(.white)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.blue))
                    }
                    .buttonStyle(SnappyButtonStyle())

                    Button {
                        Task { @MainActor in
                            do {
                                try await container.callManager.cancelAttendedTransfer(
                                    customerCallUUID: customerUUID,
                                    colleagueCallUUID: call.uuid
                                )
                                if let customer = container.callManager.activeCalls.first(where: { $0.uuid == customerUUID }),
                                   customer.state == .localHold {
                                    try? await container.callManager.toggleHold(callUUID: customerUUID)
                                }
                            } catch {
                                container.statusBannerMessage = error.localizedDescription
                            }
                        }
                    } label: {
                        Text(container.t("Cancel & Return", vi: "Hủy & Quay lại Khách"))
                            .font(.system(size: 11, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .foregroundStyle(.primary)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.secondary.opacity(0.2)))
                    }
                    .buttonStyle(SnappyButtonStyle())
                }
            }

            actionButtonsRow(for: call, isRecording: isRecording)
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(statusInfo.color.opacity(0.3), lineWidth: 1)
        )
    }

    // MARK: - Action Buttons

    private func actionButtonsRow(for call: CallSession, isRecording: Bool) -> some View {
        HStack(spacing: 5) {
            if call.state == .incoming {
                lineButton(
                    title: container.t("Answer", vi: "Trả lời"),
                    systemImage: "phone.fill",
                    tint: .white,
                    background: .green
                ) {
                    Task { @MainActor in
                        do {
                            try await container.callManager.answer(callUUID: call.uuid)
                        } catch {
                            container.statusBannerMessage = error.localizedDescription
                        }
                    }
                }
            }

            if call.state == .confirmed || call.state == .localHold {
                let isHeld = call.state == .localHold
                lineButton(
                    title: isHeld ? container.t("Resume", vi: "Tiếp tục") : container.t("Hold", vi: "Giữ máy"),
                    systemImage: isHeld ? "play.fill" : "pause.fill",
                    tint: isHeld ? .white : .primary,
                    background: isHeld ? .orange : Color.primary.opacity(0.08)
                ) {
                    Task { @MainActor in
                        do {
                            try await container.callManager.toggleHold(callUUID: call.uuid)
                        } catch {
                            container.statusBannerMessage = error.localizedDescription
                        }
                    }
                }
            }

            if call.state != .incoming && call.state != .disconnected {
                lineButton(
                    title: call.isMuted ? container.t("Unmute", vi: "Bật mic") : container.t("Mute", vi: "Tắt mic"),
                    systemImage: call.isMuted ? "mic.slash.fill" : "mic.fill",
                    tint: call.isMuted ? .white : .primary,
                    background: call.isMuted ? .red.opacity(0.85) : Color.primary.opacity(0.08)
                ) {
                    Task { @MainActor in
                        do {
                            try await container.callManager.toggleMute(callUUID: call.uuid)
                        } catch {
                            container.statusBannerMessage = error.localizedDescription
                        }
                    }
                }
            }

            if call.state == .confirmed || call.state == .localHold || call.state == .remoteHold || isRecording {
                lineButton(
                    title: container.t("Rec", vi: "Ghi âm"),
                    systemImage: isRecording ? "record.circle.fill" : "record.circle",
                    tint: isRecording ? .white : .red,
                    background: isRecording ? .red : Color.red.opacity(0.12)
                ) {
                    container.toggleRecording(for: call)
                }
            }

            if !call.isConsultationCall && (call.state == .confirmed || call.state == .localHold || call.state == .remoteHold) {
                lineButton(
                    title: container.t("Transfer", vi: "Chuyển"),
                    systemImage: "arrow.uturn.right",
                    tint: .primary,
                    background: Color.primary.opacity(0.08)
                ) {
                    transferTargetCall = call
                }
            }

            lineButton(
                title: container.t("End", vi: "Kết thúc"),
                systemImage: "phone.down.fill",
                tint: .white,
                background: .red
            ) {
                Task { @MainActor in
                    do {
                        try await container.callManager.hangup(
                            callUUID: call.uuid,
                            statusCode: call.state == .incoming ? 486 : 0
                        )
                    } catch {
                        container.statusBannerMessage = error.localizedDescription
                    }
                }
            }
        }
    }

    private func lineButton(
        title: String,
        systemImage: String,
        tint: Color,
        background: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: systemImage)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 9.5, weight: .semibold))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .foregroundStyle(tint)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(background)
            )
        }
        .buttonStyle(SnappyButtonStyle())
    }

    // MARK: - Helpers

    private func callStatusPresentation(for call: CallSession) -> (label: String, color: Color) {
        switch call.state {
        case .incoming:
            return (container.t("Ringing", vi: "Đang đổ chuông"), .blue)
        case .calling:
            return (container.t("Calling", vi: "Đang gọi"), .orange)
        case .early:
            return (container.t("Ringing", vi: "Đang đổ chuông"), .orange)
        case .confirmed:
            return (container.t("Connected", vi: "Đang nghe"), .green)
        case .localHold:
            return (container.t("On Hold", vi: "Giữ máy"), .orange)
        case .remoteHold:
            return (container.t("Remote Hold", vi: "Bên kia giữ"), .purple)
        case .disconnected:
            return (container.t("Ended", vi: "Đã ngắt"), .gray)
        }
    }

    private func formattedDuration(for call: CallSession, at now: Date) -> String {
        guard let connectTime = call.connectTime else {
            return "00:00"
        }
        let elapsed = max(0, Int(now.timeIntervalSince(connectTime)))
        let hours = elapsed / 3600
        let minutes = (elapsed % 3600) / 60
        let seconds = elapsed % 60
        if hours > 0 {
            return String(format: "%02d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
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

private struct CallDurationText: View {
    let connectTime: Date?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Text(formatted(at: context.date))
                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    private func formatted(at now: Date) -> String {
        guard let connectTime else { return "00:00" }
        let totalSeconds = max(0, Int(now.timeIntervalSince(connectTime)))
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }
}

// MARK: - Transfer Sheet (Blind Transfer + Quick Queues)

@MainActor
private struct TransferCallSheet: View {
    @ObservedObject var container: MASipContainer
    let call: CallSession

    @Environment(\.dismiss) private var dismiss
    @State private var targetInput: String = ""
    @State private var errorMessage: String?
    @State private var isSubmitting = false

    private var filteredQueues: [QuickTransferQueue] {
        let query = targetInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let queues = container.settings.quickTransferQueues
        guard !query.isEmpty else { return queues }
        return queues.filter {
            $0.id.localizedCaseInsensitiveContains(query)
                || $0.name.localizedCaseInsensitiveContains(query)
        }
    }

    private var filteredContacts: [ContactEntry] {
        let query = targetInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let all = container.contacts + container.systemContacts
        var seen = Set<UUID>()
        var results: [ContactEntry] = []

        for entry in all {
            guard seen.insert(entry.id).inserted else { continue }
            if query.isEmpty
                || entry.name.localizedCaseInsensitiveContains(query)
                || entry.primaryNumber.localizedCaseInsensitiveContains(query) {
                results.append(entry)
                if results.count >= 6 {
                    break
                }
            }
        }
        return results
    }

    private var canSubmit: Bool {
        !DialPlan.normalize(input: targetInput).isEmpty && !isSubmitting
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(container.t("Blind Transfer", vi: "Chuyển cuộc gọi (Blind)"))
                        .font(.headline)
                    Text(call.remoteName ?? call.remoteURI)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                Button(container.t("Close", vi: "Đóng")) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }

            HStack(spacing: 6) {
                TextField(container.t("Enter queue ID or extension (e.g. 105)", vi: "Nhập ID queue / máy nhánh tự do (VD: 105)"), text: $targetInput)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        if canSubmit {
                            performBlindTransfer(target: targetInput)
                        }
                    }

                if !targetInput.isEmpty {
                    Button {
                        targetInput = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(SnappyButtonStyle())
                }
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            if !filteredQueues.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(container.t("Quick Queues", vi: "Chuyển nhanh Queue"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(Array(filteredQueues.enumerated()), id: \.element.id) { idx, queue in
                                HStack(spacing: 8) {
                                    Button {
                                        targetInput = queue.id
                                    } label: {
                                        HStack(spacing: 6) {
                                            Text(queue.id)
                                                .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                                                .foregroundStyle(Color.accentColor)
                                                .frame(width: 48, alignment: .leading)

                                            Text(queue.name)
                                                .font(.system(size: 12, weight: .medium))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)

                                            Spacer(minLength: 4)
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(SnappyButtonStyle())

                                    Button {
                                        targetInput = queue.id
                                        performBlindTransfer(target: queue.id)
                                    } label: {
                                        Text(container.t("Send", vi: "Chuyển"))
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .foregroundStyle(.white)
                                            .background(
                                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                    .fill(Color.green)
                                            )
                                    }
                                    .buttonStyle(SnappyButtonStyle())
                                    .disabled(isSubmitting)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)

                                if idx < filteredQueues.count - 1 {
                                    Divider()
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 165)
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

            if !filteredContacts.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(container.t("Contacts", vi: "Chọn nhanh từ danh bạ"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(filteredContacts) { entry in
                                Button {
                                    targetInput = entry.primaryNumber
                                } label: {
                                    HStack {
                                        Text(entry.name)
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundStyle(.primary)
                                        Spacer()
                                        Text(entry.primaryNumber)
                                            .font(.system(size: 11.5).monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(SnappyButtonStyle())
                                Divider()
                            }
                        }
                    }
                    .frame(maxHeight: 110)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor))
                    )
                }
            }

            Button {
                performBlindTransfer(target: targetInput)
            } label: {
                HStack(spacing: 6) {
                    if isSubmitting {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                    }
                    Text(isSubmitting
                        ? container.t("Transferring...", vi: "Đang chuyển cuộc gọi...")
                        : container.t("Transfer Now (Blind)", vi: "Chuyển ngay (Blind Transfer)"))
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!canSubmit)
        }
        .padding(16)
        .frame(width: 340)
    }

    private func performBlindTransfer(target: String) {
        let trimmed = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !DialPlan.normalize(input: trimmed).isEmpty, !isSubmitting else { return }
        isSubmitting = true
        errorMessage = nil
        Task { @MainActor in
            defer { isSubmitting = false }
            do {
                try await container.callManager.blindTransfer(callUUID: call.uuid, rawTarget: trimmed)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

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
                    Label("Gộp Hội nghị (Conference)", systemImage: "person.3.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .foregroundStyle(.white)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.indigo)
                        )
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 10)
                .padding(.top, 6)
            }

            TimelineView(.periodic(from: .now, by: 1)) { context in
                ScrollView(.vertical, showsIndicators: container.callManager.activeCalls.count > 1) {
                    VStack(spacing: 6) {
                        ForEach(container.callManager.activeCalls) { call in
                            callLineCard(for: call, at: context.date)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                }
                .frame(maxHeight: container.callManager.activeCalls.count > 1 ? 210 : 145)
            }
        }
        .sheet(item: $transferTargetCall) { call in
            TransferCallSheet(container: container, call: call)
        }
    }

    // MARK: - Call Line Card

    private func callLineCard(for call: CallSession, at now: Date) -> some View {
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
                    Text("Tham vấn")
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

                Text(formattedDuration(for: call, at: now))
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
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
                        Label("Nối máy A↔B", systemImage: "arrow.triangle.swap")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .foregroundStyle(.white)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.blue))
                    }
                    .buttonStyle(.plain)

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
                        Text("Hủy & Quay lại Khách")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .foregroundStyle(.primary)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.secondary.opacity(0.2)))
                    }
                    .buttonStyle(.plain)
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
                    title: "Trả lời",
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
                    title: isHeld ? "Resume" : "Hold",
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
                    title: call.isMuted ? "Unmute" : "Mute",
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
                    title: "Rec",
                    systemImage: isRecording ? "record.circle.fill" : "record.circle",
                    tint: isRecording ? .white : .red,
                    background: isRecording ? .red : Color.red.opacity(0.12)
                ) {
                    container.toggleRecording(for: call)
                }
            }

            if !call.isConsultationCall && (call.state == .confirmed || call.state == .localHold || call.state == .remoteHold) {
                lineButton(
                    title: "Xfer",
                    systemImage: "arrow.uturn.right",
                    tint: .primary,
                    background: Color.primary.opacity(0.08)
                ) {
                    transferTargetCall = call
                }
            }

            lineButton(
                title: "End",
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
        .buttonStyle(.plain)
    }

    // MARK: - Helpers

    private func callStatusPresentation(for call: CallSession) -> (label: String, color: Color) {
        switch call.state {
        case .incoming:
            return ("Đang đổ chuông", .blue)
        case .calling:
            return ("Đang gọi", .orange)
        case .early:
            return ("Đang đổ chuông", .orange)
        case .confirmed:
            return ("Đang nghe", .green)
        case .localHold:
            return ("Giữ máy", .orange)
        case .remoteHold:
            return ("Bên kia giữ", .purple)
        case .disconnected:
            return ("Đã ngắt", .gray)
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

// MARK: - Transfer Sheet

@MainActor
private struct TransferCallSheet: View {
    @ObservedObject var container: MASipContainer
    let call: CallSession

    @Environment(\.dismiss) private var dismiss
    @State private var targetInput: String = ""
    @State private var errorMessage: String?
    @State private var isSubmitting = false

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
                if results.count >= 8 {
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
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Chuyển cuộc gọi")
                        .font(.headline)
                    Text(call.remoteName ?? call.remoteURI)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                Button("Đóng") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }

            TextField("Số máy nhánh hoặc SIP URI (VD: 105)", text: $targetInput)
                .textFieldStyle(.roundedBorder)

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            if !filteredContacts.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Chọn nhanh từ danh bạ")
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
                                .buttonStyle(.plain)
                                Divider()
                            }
                        }
                    }
                    .frame(maxHeight: 150)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor))
                    )
                }
            }

            HStack(spacing: 8) {
                Button {
                    performBlindTransfer()
                } label: {
                    Text("Chuyển ngay (Blind)")
                        .font(.system(size: 12.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canSubmit)

                Button {
                    performAttendedTransfer()
                } label: {
                    Text("Hỏi trước (Attended)")
                        .font(.system(size: 12.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                }
                .buttonStyle(.bordered)
                .disabled(!canSubmit)
            }
        }
        .padding(16)
        .frame(width: 310)
    }

    private func performBlindTransfer() {
        guard canSubmit else { return }
        isSubmitting = true
        errorMessage = nil
        Task { @MainActor in
            defer { isSubmitting = false }
            do {
                try await container.callManager.blindTransfer(callUUID: call.uuid, rawTarget: targetInput)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func performAttendedTransfer() {
        guard canSubmit else { return }
        isSubmitting = true
        errorMessage = nil
        Task { @MainActor in
            defer { isSubmitting = false }
            do {
                _ = try await container.callManager.startAttendedTransfer(
                    customerCallUUID: call.uuid,
                    rawColleagueTarget: targetInput
                )
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

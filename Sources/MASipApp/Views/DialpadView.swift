import MASipCore
import SwiftUI

@MainActor
struct DialpadView: View {
    @ObservedObject var container: MASipContainer
    @FocusState private var isInputFocused: Bool
    @State private var isDialing = false
    @State private var dtmfFeedbackText: String?

    private struct KeypadItem: Identifiable {
        let id: String
        let primary: String
        let secondary: String
        let character: Character

        init(_ primary: String, _ secondary: String = "") {
            self.id = primary
            self.primary = primary
            self.secondary = secondary
            self.character = primary.first ?? "0"
        }
    }

    private let keypadRows: [[KeypadItem]] = [
        [KeypadItem("1", " "), KeypadItem("2", "ABC"), KeypadItem("3", "DEF")],
        [KeypadItem("4", "GHI"), KeypadItem("5", "JKL"), KeypadItem("6", "MNO")],
        [KeypadItem("7", "PQRS"), KeypadItem("8", "TUV"), KeypadItem("9", "WXYZ")],
        [KeypadItem("*", ""), KeypadItem("0", "+"), KeypadItem("#", "")]
    ]

    private var confirmedCall: CallSession? {
        container.callManager.activeCalls.first { $0.state == .confirmed }
    }

    private var hasCallableAccount: Bool {
        guard let account = container.activeAccount,
              account.isEnabled,
              container.callManager.activeAccountId == account.id else {
            return false
        }
        return true
    }

    private var normalizedInput: String {
        DialPlan.normalize(input: container.dialInput)
    }

    private var canPlaceCall: Bool {
        !normalizedInput.isEmpty && hasCallableAccount && !isDialing
    }

    private var matchingSuggestions: [ContactEntry] {
        guard confirmedCall == nil else { return [] }
        let rawQuery = container.dialInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawQuery.isEmpty else { return [] }

        let digitQuery = DialPlan.normalize(input: rawQuery).lowercased()
        let combined = container.contacts + container.systemContacts

        var seenIDs = Set<UUID>()
        var matches: [ContactEntry] = []

        for entry in combined {
            guard seenIDs.insert(entry.id).inserted else { continue }

            let nameMatch = entry.name.localizedCaseInsensitiveContains(rawQuery)
            let companyMatch = entry.company?.localizedCaseInsensitiveContains(rawQuery) ?? false
            let primaryRawMatch = entry.primaryNumber.localizedCaseInsensitiveContains(rawQuery)
            let secondaryRawMatch = entry.secondaryNumber?.localizedCaseInsensitiveContains(rawQuery) ?? false

            let primaryNorm = DialPlan.normalize(input: entry.primaryNumber).lowercased()
            let secondaryNorm = entry.secondaryNumber.map { DialPlan.normalize(input: $0).lowercased() } ?? ""
            let normMatch = !digitQuery.isEmpty
                && (primaryNorm.contains(digitQuery) || secondaryNorm.contains(digitQuery))

            if nameMatch || companyMatch || primaryRawMatch || secondaryRawMatch || normMatch {
                matches.append(entry)
                if matches.count >= 5 {
                    break
                }
            }
        }

        return matches
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 10) {
                dialInputField

                if let dtmfFeedbackText, confirmedCall != nil {
                    HStack(spacing: 6) {
                        Image(systemName: "waveform.path")
                            .font(.system(size: 11))
                            .foregroundStyle(.blue)
                        Text(dtmfFeedbackText)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 4)
                }

                if !matchingSuggestions.isEmpty {
                    suggestionsList
                }

                keypadGrid

                callActionButton
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
    }

    // MARK: - Input Field

    private var dialInputField: some View {
        HStack(spacing: 6) {
            TextField(container.t("Enter number or contact...", vi: "Nhập số hoặc tên danh bạ..."), text: $container.dialInput)
                .textFieldStyle(.plain)
                .font(.system(size: 16, weight: .medium).monospacedDigit())
                .focused($isInputFocused)
                .onSubmit {
                    if canPlaceCall {
                        placeCall(rawInput: container.dialInput)
                    }
                }

            Button {
                handleKeypadPress("+")
            } label: {
                Text("+")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.06)))
            }
            .buttonStyle(SnappyButtonStyle())
            .help(container.t("Insert +", vi: "Chèn dấu +"))

            if !container.dialInput.isEmpty {
                Button {
                    if !container.dialInput.isEmpty {
                        container.dialInput.removeLast()
                    }
                } label: {
                    Image(systemName: "delete.left.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(SnappyButtonStyle())
                .contextMenu {
                    Button(container.t("Clear all", vi: "Xóa toàn bộ số")) {
                        container.dialInput = ""
                    }
                }
                .help(container.t("Click to delete 1 digit (right-click to clear all)", vi: "Bấm để xóa 1 ký tự (chuột phải để xóa hết)"))
                .accessibilityLabel(container.t("Backspace", vi: "Xóa số"))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isInputFocused ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.12),
                    lineWidth: 1
                )
        )
    }

    // MARK: - Suggestions

    private var suggestionsList: some View {
        VStack(spacing: 0) {
            ForEach(Array(matchingSuggestions.enumerated()), id: \.element.id) { index, contact in
                HStack(spacing: 8) {
                    Button {
                        container.dialInput = contact.primaryNumber
                        if hasCallableAccount {
                            placeCall(rawInput: contact.primaryNumber)
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: contact.isSystemContact ? "person.crop.circle" : "person.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(Color.accentColor)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(contact.name)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)

                                HStack(spacing: 4) {
                                    Text(contact.primaryNumber)
                                        .font(.system(size: 11).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    if let company = contact.company, !company.isEmpty {
                                        Text("• \(company)")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(.tertiary)
                                            .lineLimit(1)
                                    }
                                }
                            }

                            Spacer(minLength: 4)

                            Image(systemName: "phone.arrow.up.right.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.green)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(SnappyButtonStyle())
                }

                if index < matchingSuggestions.count - 1 {
                    Divider()
                        .padding(.leading, 30)
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
        )
    }

    // MARK: - T9 Keypad

    private var keypadGrid: some View {
        VStack(spacing: 8) {
            ForEach(0..<keypadRows.count, id: \.self) { rowIndex in
                HStack(spacing: 10) {
                    ForEach(keypadRows[rowIndex]) { item in
                        keypadButton(for: item)
                    }
                }
            }
        }
    }

    private func keypadButton(for item: KeypadItem) -> some View {
        Button {
            handleKeypadPress(item.character)
        } label: {
            VStack(spacing: 1) {
                Text(item.primary)
                    .font(.system(size: 19, weight: .medium, design: .rounded))
                    .foregroundStyle(.primary)

                if !item.secondary.isEmpty {
                    Text(item.secondary)
                        .font(.system(size: item.primary == "0" ? 11 : 8.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .tracking(0.8)
                        .frame(height: 11)
                } else {
                    Spacer()
                        .frame(height: 11)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: container.callManager.activeCalls.isEmpty ? 48 : 42)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
            )
        }
        .buttonStyle(SnappyButtonStyle())
        .contextMenu {
            if item.primary == "0" {
                Button(container.t("Insert +", vi: "Nhập +")) {
                    handleKeypadPress("+")
                }
            }
        }
        .help(item.primary == "0"
            ? container.t("Click for 0 (use + button above for +)", vi: "Bấm để nhập 0 (dùng nút + bên trên để nhập +)")
            : container.t("Key \(item.primary)", vi: "Phím \(item.primary)"))
        .accessibilityLabel(item.primary == "0" ? container.t("0 or plus", vi: "0 hoặc cộng") : item.primary)
    }

    // MARK: - Call Button

    private var callActionButton: some View {
        Button {
            placeCall(rawInput: container.dialInput)
        } label: {
            HStack(spacing: 7) {
                if isDialing {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                } else {
                    Image(systemName: "phone.fill")
                        .font(.system(size: 14, weight: .semibold))
                }

                Text(isDialing ? container.t("Dialing...", vi: "Đang quay số...") : container.t("Call", vi: "Gọi ngay"))
                    .font(.system(size: 14, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .foregroundStyle(.white)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(canPlaceCall ? Color.green : Color.green.opacity(0.4))
            )
        }
        .buttonStyle(SnappyButtonStyle())
        .disabled(!canPlaceCall)
        .help(hasCallableAccount
            ? container.t("Place call (Enter)", vi: "Thực hiện cuộc gọi (Enter)")
            : container.t("Enable or select a SIP account first", vi: "Hãy bật hoặc chọn một tài khoản SIP trước khi gọi"))
    }

    // MARK: - Actions

    private func handleKeypadPress(_ character: Character) {
        if let active = confirmedCall {
            container.dialInput.append(character)
            dtmfFeedbackText = container.t("Sent DTMF: \(character)", vi: "Đã gửi DTMF: \(character)")
            Task { @MainActor in
                do {
                    try await container.callManager.sendDTMF(digit: character, callUUID: active.uuid)
                } catch {
                    container.statusBannerMessage = error.localizedDescription
                }
            }
        } else {
            container.dialInput.append(character)
        }
    }

    private func placeCall(rawInput: String) {
        guard canPlaceCall else { return }
        isDialing = true
        Task { @MainActor in
            defer { isDialing = false }
            do {
                _ = try await container.callManager.makeCall(rawInput: rawInput)
            } catch {
                container.statusBannerMessage = error.localizedDescription
            }
        }
    }
}

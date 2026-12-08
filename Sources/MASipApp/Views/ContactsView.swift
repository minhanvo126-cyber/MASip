import AppKit
import MASipCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct ContactsView: View {
    @ObservedObject var container: MASipContainer

    @State private var searchQuery = ""
    @State private var isCreatingNewContact = false
    @State private var editingContact: ContactEntry?
    @State private var isImportingSystemContacts = false
    @State private var showSystemContacts = true
    @State private var feedbackMessage: (text: String, isError: Bool)?

    private var filteredSystemContacts: [ContactEntry] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            return container.systemContacts
        }
        return container.systemContacts.filter { entry in
            entry.name.localizedCaseInsensitiveContains(query)
                || entry.primaryNumber.localizedCaseInsensitiveContains(query)
                || (entry.secondaryNumber?.localizedCaseInsensitiveContains(query) ?? false)
                || (entry.company?.localizedCaseInsensitiveContains(query) ?? false)
                || (entry.notes?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            headerControls

            if let feedbackMessage {
                feedbackBanner(text: feedbackMessage.text, isError: feedbackMessage.isError)
            }

            if container.contacts.isEmpty && filteredSystemContacts.isEmpty {
                emptyStateView
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(alignment: .leading, spacing: 7) {
                        if !container.contacts.isEmpty {
                            sectionHeader(
                                title: container.t("Local Contacts", vi: "Danh bạ nội bộ"),
                                count: container.contacts.count,
                                systemImage: "person.2.fill"
                            )

                            ForEach(container.contacts) { contact in
                                contactCard(for: contact)
                            }
                        }

                        if !container.systemContacts.isEmpty {
                            HStack(spacing: 6) {
                                sectionHeader(
                                    title: container.t("macOS Contacts", vi: "Danh bạ macOS"),
                                    count: filteredSystemContacts.count,
                                    systemImage: "person.crop.circle"
                                )

                                Spacer()

                                Button {
                                    showSystemContacts.toggle()
                                } label: {
                                    Text(showSystemContacts ? container.t("Hide", vi: "Ẩn") : container.t("Show", vi: "Hiện"))
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(Color.accentColor)
                                }
                                .buttonStyle(SnappyButtonStyle())
                            }
                            .padding(.top, container.contacts.isEmpty ? 0 : 6)

                            if showSystemContacts {
                                ForEach(filteredSystemContacts) { contact in
                                    contactCard(for: contact)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)
                }
            }
        }
        .padding(.top, 8)
        .onAppear {
            container.reloadContacts(query: searchQuery)
        }
        .onChange(of: searchQuery) { newValue in
            container.reloadContacts(query: newValue)
        }
        .sheet(isPresented: $isCreatingNewContact) {
            ContactEditorSheet(contact: nil, language: container.appLanguage) { newContact in
                container.saveContact(newContact)
                container.reloadContacts(query: searchQuery)
            }
        }
        .sheet(item: $editingContact) { contact in
            ContactEditorSheet(contact: contact, language: container.appLanguage) { updated in
                container.saveContact(updated)
                container.reloadContacts(query: searchQuery)
            }
        }
    }

    // MARK: - Header Controls

    private var headerControls: some View {
        VStack(spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)

                TextField(container.t("Search name, phone, company...", vi: "Tìm theo tên, số ĐT, công ty..."), text: $searchQuery)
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
                    .help(container.t("Clear search", vi: "Xóa tìm kiếm"))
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

            HStack(spacing: 6) {
                Button {
                    isCreatingNewContact = true
                } label: {
                    Label(container.t("Add", vi: "Thêm"), systemImage: "plus")
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .foregroundStyle(.white)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.accentColor))
                }
                .buttonStyle(SnappyButtonStyle())

                Menu {
                    Button {
                        importCSV()
                    } label: {
                        Label("Import CSV...", systemImage: "square.and.arrow.down")
                    }

                    Button {
                        exportCSV()
                    } label: {
                        Label("Export CSV...", systemImage: "square.and.arrow.up")
                    }
                    .disabled(container.contacts.isEmpty)
                } label: {
                    Label("CSV", systemImage: "tablecells")
                        .font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .foregroundStyle(.primary)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.primary.opacity(0.07))
                        )
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                Button {
                    syncSystemContacts()
                } label: {
                    HStack(spacing: 4) {
                        if isImportingSystemContacts {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "person.crop.circle.badge.checkmark")
                                .font(.system(size: 11.5))
                        }
                        Text("macOS Contacts")
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .foregroundStyle(.primary)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.primary.opacity(0.07))
                    )
                }
                .buttonStyle(SnappyButtonStyle())
                .disabled(isImportingSystemContacts)
                .help(container.t("Read contacts from macOS Contacts app", vi: "Đọc danh bạ từ ứng dụng Contacts của macOS"))

                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 10)
    }

    private func feedbackBanner(text: String, isError: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(isError ? .orange : .green)
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.primary)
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

    private func sectionHeader(title: String, count: Int, systemImage: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            Text("\(title) (\(count))")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 2)
    }

    private var emptyStateView: some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: "person.2.slash")
                .font(.system(size: 28))
                .foregroundStyle(.secondary)
            Text(searchQuery.isEmpty ? container.t("No contacts yet", vi: "Danh bạ đang trống") : container.t("No matching contacts", vi: "Không tìm thấy liên hệ"))
                .font(.system(size: 13, weight: .semibold))
            Text(searchQuery.isEmpty
                ? container.t("Click \"+ Add\", Import CSV, or sync macOS Contacts to begin.", vi: "Nhấn \"+ Thêm\", Import CSV hoặc đọc macOS Contacts để bắt đầu.")
                : container.t("Try searching another name, number, or company.", vi: "Thử tìm bằng tên, số điện thoại hoặc công ty khác."))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Contact Card

    private func contactCard(for contact: ContactEntry) -> some View {
        let secondary = contact.secondaryNumber?.trimmingCharacters(in: .whitespacesAndNewlines)
        let company = contact.company?.trimmingCharacters(in: .whitespacesAndNewlines)
        let notes = contact.notes?.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: contact.isSystemContact ? "person.crop.circle.fill" : "person.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(contact.isSystemContact ? Color.blue : Color.accentColor)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Color.accentColor.opacity(0.12)))

                VStack(alignment: .leading, spacing: 2) {
                    Text(contact.name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if let company, !company.isEmpty {
                        Text(company)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                if !contact.isSystemContact {
                    HStack(spacing: 4) {
                        Button {
                            editingContact = contact
                        } label: {
                            Image(systemName: "pencil")
                                .font(.system(size: 10.5))
                                .frame(width: 22, height: 22)
                                .foregroundStyle(.primary)
                                .background(Circle().fill(Color.primary.opacity(0.07)))
                        }
                        .buttonStyle(SnappyButtonStyle())
                        .help(container.t("Edit contact", vi: "Sửa liên hệ"))

                        Button {
                            container.deleteContact(id: contact.id)
                            container.reloadContacts(query: searchQuery)
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 10.5))
                                .frame(width: 22, height: 22)
                                .foregroundStyle(.red)
                                .background(Circle().fill(Color.red.opacity(0.1)))
                        }
                        .buttonStyle(SnappyButtonStyle())
                        .help(container.t("Delete contact", vi: "Xóa liên hệ"))
                    }
                }
            }

            numberCallRow(label: container.t("Primary", vi: "Số chính"), number: contact.primaryNumber)

            if let secondary, !secondary.isEmpty {
                numberCallRow(label: container.t("Alt", vi: "Số phụ"), number: secondary)
            }

            if let notes, !notes.isEmpty {
                Text(notes)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.primary.opacity(0.04))
                    )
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

    private func numberCallRow(label: String, number: String) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 48, alignment: .leading)

            Text(number)
                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)

            Spacer(minLength: 4)

            Button {
                dialContactNumber(number)
            } label: {
                Label(container.t("Call", vi: "Gọi"), systemImage: "phone.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .foregroundStyle(.white)
                    .background(Capsule().fill(Color.green))
            }
            .buttonStyle(SnappyButtonStyle())
            .help(container.t("Call \(number)", vi: "Gọi \(number)"))
        }
    }

    // MARK: - Actions

    private func dialContactNumber(_ number: String) {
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

    private func importCSV() {
        let panel = NSOpenPanel()
        panel.title = container.t("Import Contacts CSV", vi: "Import danh bạ CSV")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.commaSeparatedText]

        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }

        do {
            let csv = try String(contentsOf: url, encoding: .utf8)
            let count = try container.importContactsFromCSV(csv)
            container.reloadContacts(query: searchQuery)
            feedbackMessage = (container.t("Imported \(count) contacts from CSV.", vi: "Đã import \(count) liên hệ từ tệp CSV."), false)
        } catch {
            feedbackMessage = (error.localizedDescription, true)
        }
    }

    private func exportCSV() {
        let panel = NSSavePanel()
        panel.title = container.t("Export Contacts CSV", vi: "Export danh bạ CSV")
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "MASip-Contacts.csv"
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }

        let csv = container.exportContactsToCSV()
        do {
            try csv.write(to: url, atomically: true, encoding: .utf8)
            feedbackMessage = (container.t("Exported \(container.contacts.count) contacts to CSV.", vi: "Đã xuất \(container.contacts.count) liên hệ ra tệp CSV."), false)
        } catch {
            feedbackMessage = (container.t("Failed to save CSV: \(error.localizedDescription)", vi: "Không thể lưu tệp CSV: \(error.localizedDescription)"), true)
        }
    }

    private func syncSystemContacts() {
        isImportingSystemContacts = true
        feedbackMessage = nil
        Task { @MainActor in
            defer { isImportingSystemContacts = false }
            do {
                let count = try await container.importSystemContacts()
                showSystemContacts = true
                feedbackMessage = (container.t("Synced \(count) contacts from macOS Contacts.", vi: "Đã đọc \(count) liên hệ từ Danh bạ macOS."), false)
            } catch {
                feedbackMessage = (error.localizedDescription, true)
            }
        }
    }
}

// MARK: - Contact Editor Sheet

@MainActor
private struct ContactEditorSheet: View {
    let existingContact: ContactEntry?
    let language: AppLanguage
    let onSave: (ContactEntry) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var primaryNumber: String
    @State private var secondaryNumber: String
    @State private var company: String
    @State private var notes: String
    @State private var validationError: String?

    init(contact: ContactEntry?, language: AppLanguage = .system, onSave: @escaping (ContactEntry) -> Void) {
        self.existingContact = contact
        self.language = language
        self.onSave = onSave
        self._name = State(initialValue: contact?.name ?? "")
        self._primaryNumber = State(initialValue: contact?.primaryNumber ?? "")
        self._secondaryNumber = State(initialValue: contact?.secondaryNumber ?? "")
        self._company = State(initialValue: contact?.company ?? "")
        self._notes = State(initialValue: contact?.notes ?? "")
    }

    private func t(_ en: String, vi: String) -> String {
        L10n.t(en, vi: vi, language: language)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text(existingContact == nil ? t("New Contact", vi: "Thêm liên hệ mới") : t("Edit Contact", vi: "Chỉnh sửa liên hệ"))
                    .font(.headline)
                Spacer()
                Button(t("Close", vi: "Đóng")) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }

            VStack(alignment: .leading, spacing: 8) {
                labeledField(t("Name *", vi: "Tên liên hệ *"), placeholder: t("e.g. Jane Doe", vi: "VD: Nguyễn Văn A"), text: $name)
                labeledField(t("Primary Number *", vi: "Số chính *"), placeholder: t("e.g. +14155550100 or 101", vi: "VD: 0901234567 hoặc 101"), text: $primaryNumber)
                labeledField(t("Secondary Number", vi: "Số phụ"), placeholder: t("Optional extension or mobile", vi: "Số máy lẻ hoặc di động"), text: $secondaryNumber)
                labeledField(t("Company / Team", vi: "Công ty / Nhóm"), placeholder: t("e.g. Support Team", vi: "VD: Phòng CSKH"), text: $company)

                VStack(alignment: .leading, spacing: 3) {
                    Text(t("Notes", vi: "Ghi chú"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    TextField(t("Additional contact info", vi: "Thông tin thêm về khách hàng"), text: $notes)
                        .textFieldStyle(.roundedBorder)
                }
            }

            if let validationError {
                Text(validationError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button(t("Cancel", vi: "Hủy")) {
                    dismiss()
                }
                .buttonStyle(.bordered)

                Button(t("Save Contact", vi: "Lưu liên hệ")) {
                    save()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .padding(16)
        .frame(width: 310)
    }

    private func labeledField(_ title: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            TextField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
        }
    }

    private func save() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPrimary = primaryNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            validationError = t("Please enter a contact name.", vi: "Vui lòng nhập tên liên hệ.")
            return
        }
        guard !trimmedPrimary.isEmpty else {
            validationError = t("Please enter a primary phone number.", vi: "Vui lòng nhập số điện thoại chính.")
            return
        }

        let trimmedSecondary = secondaryNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedCompany = company.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)

        let entry = ContactEntry(
            id: existingContact?.id ?? UUID(),
            name: trimmedName,
            primaryNumber: trimmedPrimary,
            secondaryNumber: trimmedSecondary.isEmpty ? nil : trimmedSecondary,
            company: trimmedCompany.isEmpty ? nil : trimmedCompany,
            notes: trimmedNotes.isEmpty ? nil : trimmedNotes,
            isSystemContact: false
        )
        onSave(entry)
        dismiss()
    }
}

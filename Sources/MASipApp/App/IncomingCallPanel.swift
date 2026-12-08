import AppKit
import MASipCore
import SwiftUI

private final class NonActivatingIncomingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}

private struct IncomingCallCardView: View {
    let callerTitle: String
    let callerSubtitle: String
    let accountLabel: String
    let isCallWaiting: Bool
    let language: AppLanguage
    let onAnswer: () -> Void
    let onReject: () -> Void
    let onSilence: () -> Void

    private func t(_ en: String, vi: String) -> String {
        L10n.t(en, vi: vi, language: language)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "phone.arrow.down.left.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.green)

                Text(isCallWaiting
                    ? t("Call Waiting • \(accountLabel)", vi: "Cuộc gọi chờ • \(accountLabel)")
                    : t("Incoming Call • \(accountLabel)", vi: "Cuộc gọi đến • \(accountLabel)"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer(minLength: 4)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(callerTitle)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                if !callerSubtitle.isEmpty {
                    Text(callerSubtitle)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            HStack(spacing: 8) {
                Button(action: onAnswer) {
                    Label(t("Answer", vi: "Trả lời"), systemImage: "phone.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .background(Color.green, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                Button(action: onReject) {
                    Label(t("Decline", vi: "Từ chối"), systemImage: "phone.down.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .background(Color.red, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                Button(action: onSilence) {
                    Image(systemName: "speaker.slash.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 36, height: 32)
                        .help(t("Silence ringtone", vi: "Im lặng (tắt chuông)"))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.primary)
                .background(Color.secondary.opacity(0.18), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityLabel(t("Silence", vi: "Im lặng"))
            }
        }
        .padding(14)
        .frame(width: 328)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        )
        .padding(8)
    }
}

@MainActor
final class IncomingCallPanelController {
    private var panel: NonActivatingIncomingPanel?
    private var currentCallUUID: UUID?

    func show(
        call: CallSession,
        accountLabel: String,
        isCallWaiting: Bool,
        language: AppLanguage = .system,
        onAnswer: @escaping (UUID) -> Void,
        onReject: @escaping (UUID) -> Void,
        onSilence: @escaping (UUID) -> Void
    ) {
        let displayNumber = Self.cleanDisplayNumber(from: call.remoteURI)
        let trimmedName = call.remoteName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let callerTitle: String
        let callerSubtitle: String
        if let trimmedName, !trimmedName.isEmpty, trimmedName != displayNumber {
            callerTitle = trimmedName
            callerSubtitle = displayNumber
        } else {
            callerTitle = displayNumber.isEmpty ? call.remoteURI : displayNumber
            callerSubtitle = call.remoteURI == callerTitle ? "" : call.remoteURI
        }

        let cardView = IncomingCallCardView(
            callerTitle: callerTitle,
            callerSubtitle: callerSubtitle,
            accountLabel: accountLabel,
            isCallWaiting: isCallWaiting,
            language: language,
            onAnswer: { onAnswer(call.uuid) },
            onReject: { onReject(call.uuid) },
            onSilence: { onSilence(call.uuid) }
        )

        let hostingView = FirstMouseHostingView(rootView: cardView)
        let fittingSize = hostingView.fittingSize
        let panelSize = NSSize(
            width: max(344, fittingSize.width),
            height: max(142, fittingSize.height)
        )
        hostingView.frame = NSRect(origin: .zero, size: panelSize)

        let activePanel: NonActivatingIncomingPanel
        if let existing = panel {
            activePanel = existing
        } else {
            let created = NonActivatingIncomingPanel(
                contentRect: NSRect(origin: .zero, size: panelSize),
                styleMask: [.nonactivatingPanel, .borderless],
                backing: .buffered,
                defer: false
            )
            created.isFloatingPanel = true
            created.level = .floating
            created.backgroundColor = .clear
            created.isOpaque = false
            created.hasShadow = true
            created.hidesOnDeactivate = false
            created.isMovableByWindowBackground = true
            created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel = created
            activePanel = created
        }

        currentCallUUID = call.uuid
        activePanel.contentView = hostingView
        activePanel.setContentSize(panelSize)
        positionAtTopRight(activePanel, size: panelSize)
        activePanel.orderFrontRegardless()
    }

    func hide(callUUID: UUID) {
        guard currentCallUUID == callUUID else { return }
        hideAll()
    }

    func hideAll() {
        currentCallUUID = nil
        panel?.orderOut(nil)
    }

    private func positionAtTopRight(_ panel: NSPanel, size: NSSize) {
        let visibleFrame = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let margin: CGFloat = 16
        let origin = NSPoint(
            x: visibleFrame.maxX - size.width - margin,
            y: visibleFrame.maxY - size.height - margin
        )
        panel.setFrameOrigin(origin)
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

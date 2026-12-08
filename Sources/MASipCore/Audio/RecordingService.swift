import AVFoundation
import Combine
import Foundation

public enum RecordingFilenameFormatter {
    private static let unsafeCharacters: CharacterSet = {
        var set = CharacterSet(charactersIn: "/\\:@*?\"<>|")
        set.formUnion(.whitespacesAndNewlines)
        set.formUnion(.controlCharacters)
        return set
    }()

    public static func sanitize(_ raw: String) -> String {
        var working = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = working.lowercased()
        if lower.hasPrefix("sips:") {
            working = String(working.dropFirst(5))
        } else if lower.hasPrefix("sip:") {
            working = String(working.dropFirst(4))
        } else if lower.hasPrefix("tel:") {
            working = String(working.dropFirst(4))
        }

        var replaced = String()
        replaced.reserveCapacity(working.count)
        var previousWasUnderscore = false

        for scalar in working.unicodeScalars {
            if unsafeCharacters.contains(scalar) {
                if !previousWasUnderscore {
                    replaced.append("_")
                    previousWasUnderscore = true
                }
            } else {
                replaced.unicodeScalars.append(scalar)
                previousWasUnderscore = (scalar == "_")
            }
        }

        var cleaned = replaced.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        if cleaned.count > 48 {
            cleaned = String(cleaned.prefix(48)).trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        }

        return cleaned.isEmpty ? "unknown" : cleaned
    }

    public static func makeRelativePath(date: Date, direction: CallDirection, remoteNumber: String) -> String {
        let dayFormatter = DateFormatter()
        dayFormatter.locale = Locale(identifier: "en_US_POSIX")
        dayFormatter.timeZone = .current
        dayFormatter.dateFormat = "yyyy-MM-dd"

        let stampFormatter = DateFormatter()
        stampFormatter.locale = Locale(identifier: "en_US_POSIX")
        stampFormatter.timeZone = .current
        stampFormatter.dateFormat = "yyyyMMdd_HHmmss"

        let directionTag: String
        switch direction {
        case .incoming:
            directionTag = "in"
        case .outgoing:
            directionTag = "out"
        case .missed:
            directionTag = "missed"
        }

        let dayFolder = dayFormatter.string(from: date)
        let timestamp = stampFormatter.string(from: date)
        let sanitizedNumber = sanitize(remoteNumber)

        return "\(dayFolder)/\(timestamp)_\(directionTag)_\(sanitizedNumber).m4a"
    }
}

@MainActor
public final class RecordingService: ObservableObject {
    @Published public private(set) var activeRecorderCallUUIDs: Set<UUID> = []
    @Published public private(set) var lastRecordingError: String?

    private struct ActiveRecorder {
        let recorderId: Int32
        let callId: Int32
        let wavURL: URL
        let finalM4AURL: URL
    }

    private let driver: SIPTransportDriver
    private let database: DatabaseService?
    private let tempDirectory: URL?

    private var activeRecorders: [UUID: ActiveRecorder] = [:]
    private var completedM4APaths: [UUID: String] = [:]

    public init(
        driver: SIPTransportDriver,
        database: DatabaseService? = nil,
        tempDirectory: URL? = nil
    ) {
        self.driver = driver
        self.database = database
        self.tempDirectory = tempDirectory
    }

    public func toggleRecording(for call: CallSession, settings: AppSettings) async throws {
        if activeRecorders[call.uuid] != nil {
            await stopRecording(for: call.uuid, keepOriginalWav: settings.keepOriginalWav)
        } else {
            try await startRecording(for: call, settings: settings)
        }
    }

    public func startIfAutoRecordEnabled(for call: CallSession, settings: AppSettings) async throws {
        guard settings.autoRecordEnabled else { return }
        try await startRecording(for: call, settings: settings)
    }

    public func startRecording(for call: CallSession, settings: AppSettings) async throws {
        guard activeRecorders[call.uuid] == nil else {
            return
        }

        let basePath = settings.recordingsDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedBasePath = basePath.isEmpty ? AppSettings.defaultRecordingsDirectory : basePath
        let baseURL = URL(fileURLWithPath: resolvedBasePath, isDirectory: true)

        let relativePath = RecordingFilenameFormatter.makeRelativePath(
            date: Date(),
            direction: call.direction,
            remoteNumber: call.remoteURI
        )
        let finalM4AURL = baseURL.appendingPathComponent(relativePath)
        let finalFolder = finalM4AURL.deletingLastPathComponent()

        let resolvedTempDir = tempDirectory ?? baseURL.appendingPathComponent("TempRec", isDirectory: true)

        do {
            try FileManager.default.createDirectory(at: finalFolder, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: resolvedTempDir, withIntermediateDirectories: true)

            let uniqueSuffix = String(call.uuid.uuidString.prefix(8))
            let wavFilename = "\(finalM4AURL.deletingPathExtension().lastPathComponent)_\(uniqueSuffix).wav"
            let wavURL = resolvedTempDir.appendingPathComponent(wavFilename)

            let recorderId = try await driver.startCallRecording(callId: call.callId, filePath: wavURL.path)
            activeRecorders[call.uuid] = ActiveRecorder(
                recorderId: recorderId,
                callId: call.callId,
                wavURL: wavURL,
                finalM4AURL: finalM4AURL
            )
            activeRecorderCallUUIDs.insert(call.uuid)
            lastRecordingError = nil
        } catch {
            lastRecordingError = error.localizedDescription
            throw error
        }
    }

    public func stopRecording(for callUUID: UUID, keepOriginalWav: Bool) async {
        await finalizeRecording(for: callUUID, dbCallLogId: nil, keepOriginalWav: keepOriginalWav)
    }

    public func finalizeRecording(for callUUID: UUID, dbCallLogId: UUID?, keepOriginalWav: Bool) async {
        guard let active = activeRecorders.removeValue(forKey: callUUID) else {
            if let dbCallLogId, let savedPath = completedM4APaths.removeValue(forKey: callUUID) {
                try? database?.updateRecordingPath(callId: dbCallLogId, path: savedPath)
            }
            return
        }

        activeRecorderCallUUIDs.remove(callUUID)
        try? await driver.stopCallRecording(recorderId: active.recorderId, callId: active.callId)

        guard FileManager.default.fileExists(atPath: active.wavURL.path) else {
            return
        }

        do {
            let finalPath = try await Self.exportWavToM4A(
                wavURL: active.wavURL,
                finalM4AURL: active.finalM4AURL,
                keepOriginalWav: keepOriginalWav
            )
            if let dbCallLogId {
                try? database?.updateRecordingPath(callId: dbCallLogId, path: finalPath)
            } else {
                completedM4APaths[callUUID] = finalPath
            }
            lastRecordingError = nil
        } catch {
            lastRecordingError = error.localizedDescription
        }
    }

    private static func exportWavToM4A(
        wavURL: URL,
        finalM4AURL: URL,
        keepOriginalWav: Bool
    ) async throws -> String {
        try await Task.detached(priority: .utility) {
            let fm = FileManager.default
            try fm.createDirectory(
                at: finalM4AURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if fm.fileExists(atPath: finalM4AURL.path) {
                try fm.removeItem(at: finalM4AURL)
            }

            let asset = AVURLAsset(url: wavURL)
            guard let exportSession = AVAssetExportSession(
                asset: asset,
                presetName: AVAssetExportPresetAppleM4A
            ) else {
                throw NSError(
                    domain: "com.ma.masip.recording",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: CoreL10n.t("Unable to create M4A audio export session.", vi: "Không thể tạo phiên nén âm thanh M4A.")]
                )
            }

            exportSession.outputURL = finalM4AURL
            exportSession.outputFileType = .m4a
            exportSession.shouldOptimizeForNetworkUse = true

            await exportSession.export()

            guard exportSession.status == .completed else {
                throw exportSession.error ?? NSError(
                    domain: "com.ma.masip.recording",
                    code: -2,
                    userInfo: [NSLocalizedDescriptionKey: CoreL10n.t("M4A audio compression failed.", vi: "Nén file ghi âm M4A thất bại.")]
                )
            }

            if !keepOriginalWav {
                try? fm.removeItem(at: wavURL)
            }

            return finalM4AURL.path
        }.value
    }
}

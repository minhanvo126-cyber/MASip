import Foundation

public enum CallDirection: String, Codable, CaseIterable, Sendable {
    case incoming
    case outgoing
    case missed
}

public enum CallState: String, Codable, Equatable, Hashable, Sendable {
    case incoming
    case calling
    case early
    case confirmed
    case localHold
    case remoteHold
    case disconnected
}

public struct CallSession: Identifiable, Equatable, Sendable {
    public var id: UUID { uuid }
    public let uuid: UUID
    public var callId: Int32
    public let accountId: UUID
    public let direction: CallDirection
    public let remoteURI: String
    public var remoteName: String?
    public var state: CallState
    public var isMuted: Bool
    public var isRecording: Bool
    public let startTime: Date
    public var connectTime: Date?
    public var mediaSlot: Int32?
    public var autoAnswerRequested: Bool
    public var isConsultationCall: Bool
    public var consultingForCallUUID: UUID?

    public init(
        uuid: UUID = UUID(),
        callId: Int32,
        accountId: UUID,
        direction: CallDirection,
        remoteURI: String,
        remoteName: String? = nil,
        state: CallState,
        isMuted: Bool = false,
        isRecording: Bool = false,
        startTime: Date = Date(),
        connectTime: Date? = nil,
        mediaSlot: Int32? = nil,
        autoAnswerRequested: Bool = false,
        isConsultationCall: Bool = false,
        consultingForCallUUID: UUID? = nil
    ) {
        self.uuid = uuid
        self.callId = callId
        self.accountId = accountId
        self.direction = direction
        self.remoteURI = remoteURI
        self.remoteName = remoteName
        self.state = state
        self.isMuted = isMuted
        self.isRecording = isRecording
        self.startTime = startTime
        self.connectTime = connectTime
        self.mediaSlot = mediaSlot
        self.autoAnswerRequested = autoAnswerRequested
        self.isConsultationCall = isConsultationCall
        self.consultingForCallUUID = consultingForCallUUID
    }
}

public enum CallOutcome: String, Codable, Sendable {
    case answered
    case missed
    case rejected
    case failed
}

public struct CallLogEntry: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let accountId: UUID
    public let direction: CallDirection
    public let outcome: CallOutcome
    public let remoteURI: String
    public let remoteName: String?
    public let startedAt: Date
    public let durationSec: Int
    public let sipStatusCode: Int
    public var note: String
    public var recordingPath: String?

    public init(
        id: UUID = UUID(),
        accountId: UUID,
        direction: CallDirection,
        outcome: CallOutcome? = nil,
        remoteURI: String,
        remoteName: String? = nil,
        startedAt: Date = Date(),
        durationSec: Int = 0,
        sipStatusCode: Int = 200,
        note: String = "",
        recordingPath: String? = nil
    ) {
        self.id = id
        self.accountId = accountId
        self.direction = direction
        if let outcome {
            self.outcome = outcome
        } else if direction == .missed {
            self.outcome = .missed
        } else if durationSec > 0 || (200..<300).contains(sipStatusCode) {
            self.outcome = .answered
        } else if sipStatusCode == 486 || sipStatusCode == 603 {
            self.outcome = .rejected
        } else {
            self.outcome = .failed
        }
        self.remoteURI = remoteURI
        self.remoteName = remoteName
        self.startedAt = startedAt
        self.durationSec = durationSec
        self.sipStatusCode = sipStatusCode
        self.note = note
        self.recordingPath = recordingPath
    }
}

public struct ContactEntry: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var primaryNumber: String
    public var secondaryNumber: String?
    public var company: String?
    public var notes: String?
    public var isSystemContact: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        primaryNumber: String,
        secondaryNumber: String? = nil,
        company: String? = nil,
        notes: String? = nil,
        isSystemContact: Bool = false
    ) {
        self.id = id
        self.name = name
        self.primaryNumber = primaryNumber
        self.secondaryNumber = secondaryNumber
        self.company = company
        self.notes = notes
        self.isSystemContact = isSystemContact
    }
}

public struct QuickTransferQueue: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }

    public static let defaultVXRQueues: [QuickTransferQueue] = [
        QuickTransferQueue(id: "99001", name: "VXR Booking"),
        QuickTransferQueue(id: "99006", name: "VXR Incident"),
        QuickTransferQueue(id: "99003", name: "VXR Platform"),
        QuickTransferQueue(id: "90071", name: "VXR Services"),
        QuickTransferQueue(id: "90072", name: "VXR Goyolo"),
        QuickTransferQueue(id: "90075", name: "VXR Booking BPO")
    ]
}

public struct AppSettings: Codable, Equatable, Sendable {
    public static let defaultCodecOrder: [String] = [
        "PCMA/8000",
        "PCMU/8000",
        "opus/48000",
        "G729/8000",
        "G722/8000",
        "GSM/8000",
        "iLBC/8000"
    ]

    public static var defaultRecordingsDirectory: String {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        if let documents {
            return documents.appendingPathComponent("MASip/Recordings", isDirectory: true).path
        }
        return (NSHomeDirectory() as NSString).appendingPathComponent("Documents/MASip/Recordings")
    }

    public var autoRecordEnabled: Bool
    public var keepOriginalWav: Bool
    public var recordingsDirectory: String
    public var customRingtonePath: String?
    public var selectedInputDeviceUID: String?
    public var selectedOutputDeviceUID: String?
    public var selectedRingDeviceUID: String?
    public var aecEnabled: Bool
    public var singleCallBeepEnabled: Bool
    public var alwaysOnTop: Bool
    public var codecOrder: [String]
    public var disabledCodecs: Set<String>
    public var quickTransferQueues: [QuickTransferQueue]
    public var micLevel: Float
    public var speakerLevel: Float

    public init(
        autoRecordEnabled: Bool = false,
        keepOriginalWav: Bool = false,
        recordingsDirectory: String = AppSettings.defaultRecordingsDirectory,
        customRingtonePath: String? = nil,
        selectedInputDeviceUID: String? = nil,
        selectedOutputDeviceUID: String? = nil,
        selectedRingDeviceUID: String? = nil,
        aecEnabled: Bool = true,
        singleCallBeepEnabled: Bool = true,
        alwaysOnTop: Bool = false,
        codecOrder: [String] = AppSettings.defaultCodecOrder,
        disabledCodecs: Set<String> = [],
        quickTransferQueues: [QuickTransferQueue] = QuickTransferQueue.defaultVXRQueues,
        micLevel: Float = 1.0,
        speakerLevel: Float = 1.0
    ) {
        self.autoRecordEnabled = autoRecordEnabled
        self.keepOriginalWav = keepOriginalWav
        self.recordingsDirectory = recordingsDirectory
        self.customRingtonePath = customRingtonePath
        self.selectedInputDeviceUID = selectedInputDeviceUID
        self.selectedOutputDeviceUID = selectedOutputDeviceUID
        self.selectedRingDeviceUID = selectedRingDeviceUID
        self.aecEnabled = aecEnabled
        self.singleCallBeepEnabled = singleCallBeepEnabled
        self.alwaysOnTop = alwaysOnTop
        self.codecOrder = codecOrder
        self.disabledCodecs = disabledCodecs
        self.quickTransferQueues = quickTransferQueues
        self.micLevel = micLevel
        self.speakerLevel = speakerLevel
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        autoRecordEnabled = try c.decodeIfPresent(Bool.self, forKey: .autoRecordEnabled) ?? false
        keepOriginalWav = try c.decodeIfPresent(Bool.self, forKey: .keepOriginalWav) ?? false
        recordingsDirectory = try c.decodeIfPresent(String.self, forKey: .recordingsDirectory) ?? AppSettings.defaultRecordingsDirectory
        customRingtonePath = try c.decodeIfPresent(String.self, forKey: .customRingtonePath)
        selectedInputDeviceUID = try c.decodeIfPresent(String.self, forKey: .selectedInputDeviceUID)
        selectedOutputDeviceUID = try c.decodeIfPresent(String.self, forKey: .selectedOutputDeviceUID)
        selectedRingDeviceUID = try c.decodeIfPresent(String.self, forKey: .selectedRingDeviceUID)
        aecEnabled = try c.decodeIfPresent(Bool.self, forKey: .aecEnabled) ?? true
        singleCallBeepEnabled = try c.decodeIfPresent(Bool.self, forKey: .singleCallBeepEnabled) ?? true
        alwaysOnTop = try c.decodeIfPresent(Bool.self, forKey: .alwaysOnTop) ?? false
        codecOrder = try c.decodeIfPresent([String].self, forKey: .codecOrder) ?? AppSettings.defaultCodecOrder
        disabledCodecs = try c.decodeIfPresent(Set<String>.self, forKey: .disabledCodecs) ?? []
        quickTransferQueues = try c.decodeIfPresent([QuickTransferQueue].self, forKey: .quickTransferQueues) ?? QuickTransferQueue.defaultVXRQueues
        micLevel = try c.decodeIfPresent(Float.self, forKey: .micLevel) ?? 1.0
        speakerLevel = try c.decodeIfPresent(Float.self, forKey: .speakerLevel) ?? 1.0
    }
}

public struct AudioDeviceInfo: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { uid }
    public let deviceId: UInt32
    public let uid: String
    public let name: String
    public let hasInput: Bool
    public let hasOutput: Bool
    public let isDefaultInput: Bool
    public let isDefaultOutput: Bool

    public init(
        deviceId: UInt32,
        uid: String,
        name: String,
        hasInput: Bool,
        hasOutput: Bool,
        isDefaultInput: Bool = false,
        isDefaultOutput: Bool = false
    ) {
        self.deviceId = deviceId
        self.uid = uid
        self.name = name
        self.hasInput = hasInput
        self.hasOutput = hasOutput
        self.isDefaultInput = isDefaultInput
        self.isDefaultOutput = isDefaultOutput
    }
}

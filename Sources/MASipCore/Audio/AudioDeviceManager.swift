import AudioToolbox
import AVFoundation
import Combine
import CoreAudio
import Foundation

@MainActor
public final class AudioDeviceManager: ObservableObject {
    @Published public private(set) var inputDevices: [AudioDeviceInfo] = []
    @Published public private(set) var outputDevices: [AudioDeviceInfo] = []
    @Published public var selectedInputUID: String?
    @Published public var selectedOutputUID: String?
    @Published public var selectedRingUID: String?

    private let driver: SIPTransportDriver
    private let listenerStorage = CoreAudioListenerStorage()
    private let ringController = RingAudioController()

    public init(driver: SIPTransportDriver) {
        self.driver = driver
        refreshDevices()
    }

    deinit {
        listenerStorage.stop()
        ringController.stopRinging()
        ringController.stopBeep()
    }

    public func refreshDevices() {
        let defaultInputId = Self.readDefaultDeviceID(selector: kAudioHardwarePropertyDefaultInputDevice)
        let defaultOutputId = Self.readDefaultDeviceID(selector: kAudioHardwarePropertyDefaultOutputDevice)
        let deviceIds = Self.readAllAudioDeviceIDs()

        var inputs: [AudioDeviceInfo] = []
        var outputs: [AudioDeviceInfo] = []

        for id in deviceIds {
            guard let uid = Self.readStringProperty(deviceId: id, selector: kAudioDevicePropertyDeviceUID),
                  !uid.isEmpty,
                  let name = Self.readStringProperty(deviceId: id, selector: kAudioObjectPropertyName),
                  !name.isEmpty else {
                continue
            }

            let inputChannels = Self.readChannelCount(deviceId: id, scope: kAudioDevicePropertyScopeInput)
            let outputChannels = Self.readChannelCount(deviceId: id, scope: kAudioDevicePropertyScopeOutput)

            let hasInput = inputChannels > 0
            let hasOutput = outputChannels > 0

            guard hasInput || hasOutput else {
                continue
            }

            let info = AudioDeviceInfo(
                deviceId: id,
                uid: uid,
                name: name,
                hasInput: hasInput,
                hasOutput: hasOutput,
                isDefaultInput: id == defaultInputId,
                isDefaultOutput: id == defaultOutputId
            )

            if hasInput {
                inputs.append(info)
            }
            if hasOutput {
                outputs.append(info)
            }
        }

        inputs.sort { lhs, rhs in
            if lhs.isDefaultInput != rhs.isDefaultInput {
                return lhs.isDefaultInput
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        outputs.sort { lhs, rhs in
            if lhs.isDefaultOutput != rhs.isDefaultOutput {
                return lhs.isDefaultOutput
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        inputDevices = inputs
        outputDevices = outputs
    }

    public func startHotPlugMonitoring() {
        refreshDevices()
        listenerStorage.start { [weak self] in
            Task { @MainActor [weak self] in
                self?.handleHotPlugEvent()
            }
        }
    }

    public func stopHotPlugMonitoring() {
        listenerStorage.stop()
    }

    public func applyConversationDevices() async {
        let captureName = resolveDeviceName(
            uid: selectedInputUID,
            devices: inputDevices,
            defaultPredicate: \.isDefaultInput
        )
        let playbackName = resolveDeviceName(
            uid: selectedOutputUID,
            devices: outputDevices,
            defaultPredicate: \.isDefaultOutput
        )
        try? await driver.setSoundDevices(captureName: captureName, playbackName: playbackName)
    }

    public func startRinging(customSoundURL: URL?) {
        stopRinging()
        let ringDeviceId = resolveOutputAudioDeviceID(preferredUID: selectedRingUID)
        ringController.startRinging(customSoundURL: customSoundURL, outputDeviceId: ringDeviceId)
    }

    public func stopRinging() {
        ringController.stopRinging()
    }

    public func playSingleCallBeep() {
        let outputDeviceId = resolveOutputAudioDeviceID(preferredUID: selectedOutputUID ?? selectedRingUID)
        ringController.playSingleCallBeep(outputDeviceId: outputDeviceId)
    }

    public func setOutputGain(_ uiLevel: Float) {
        ringController.setOutputGain(uiLevel)
    }

    // MARK: - Hot-Plug & Resolution Helpers

    private func handleHotPlugEvent() {
        refreshDevices()

        if let currentInputUID = selectedInputUID,
           !inputDevices.contains(where: { $0.uid == currentInputUID }) {
            selectedInputUID = inputDevices.first(where: \.isDefaultInput)?.uid ?? inputDevices.first?.uid
        }

        if let currentOutputUID = selectedOutputUID,
           !outputDevices.contains(where: { $0.uid == currentOutputUID }) {
            selectedOutputUID = outputDevices.first(where: \.isDefaultOutput)?.uid ?? outputDevices.first?.uid
        }

        if let currentRingUID = selectedRingUID,
           !outputDevices.contains(where: { $0.uid == currentRingUID }) {
            selectedRingUID = outputDevices.first(where: \.isDefaultOutput)?.uid ?? outputDevices.first?.uid
        }

        Task { [weak self] in
            await self?.applyConversationDevices()
        }
    }

    private func resolveDeviceName(
        uid: String?,
        devices: [AudioDeviceInfo],
        defaultPredicate: (AudioDeviceInfo) -> Bool
    ) -> String? {
        if let uid, let match = devices.first(where: { $0.uid == uid }) {
            return match.name
        }
        return devices.first(where: defaultPredicate)?.name
    }

    private func resolveOutputAudioDeviceID(preferredUID: String?) -> AudioDeviceID? {
        if let preferredUID,
           let match = outputDevices.first(where: { $0.uid == preferredUID }) {
            return AudioDeviceID(match.deviceId)
        }
        if let defaultOut = outputDevices.first(where: \.isDefaultOutput) {
            return AudioDeviceID(defaultOut.deviceId)
        }
        return nil
    }

    // MARK: - CoreAudio Queries

    private static func readDefaultDeviceID(selector: AudioObjectPropertySelector) -> AudioDeviceID {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceId = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceId
        )
        return status == noErr ? deviceId : 0
    }

    private static func readAllAudioDeviceIDs() -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        let sizeStatus = AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size
        )
        guard sizeStatus == noErr, size > 0 else {
            return []
        }

        let count = Int(size) / MemoryLayout<AudioDeviceID>.stride
        guard count > 0 else { return [] }

        var deviceIds = [AudioDeviceID](repeating: 0, count: count)
        let dataStatus = deviceIds.withUnsafeMutableBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else {
                return kAudioHardwareUnspecifiedError
            }
            return AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                0,
                nil,
                &size,
                baseAddress
            )
        }
        guard dataStatus == noErr else {
            return []
        }
        return deviceIds
    }

    private static func readStringProperty(
        deviceId: AudioDeviceID,
        selector: AudioObjectPropertySelector
    ) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfValue: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &cfValue) { ptr in
            AudioObjectGetPropertyData(deviceId, &address, 0, nil, &size, ptr)
        }
        guard status == noErr, let value = cfValue?.takeRetainedValue() else {
            return nil
        }
        return value as String
    }

    private static func readChannelCount(
        deviceId: AudioDeviceID,
        scope: AudioObjectPropertyScope
    ) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        let sizeStatus = AudioObjectGetPropertyDataSize(deviceId, &address, 0, nil, &size)
        guard sizeStatus == noErr, size >= UInt32(MemoryLayout<AudioBufferList>.size) else {
            return 0
        }

        let rawPointer = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { rawPointer.deallocate() }

        let status = AudioObjectGetPropertyData(deviceId, &address, 0, nil, &size, rawPointer)
        guard status == noErr else {
            return 0
        }

        let bufferList = UnsafeMutableAudioBufferListPointer(
            rawPointer.assumingMemoryBound(to: AudioBufferList.self)
        )
        return bufferList.reduce(0) { partial, buffer in
            partial + Int(buffer.mNumberChannels)
        }
    }
}

// MARK: - CoreAudio Listener Storage

private final class CoreAudioListenerStorage: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.ma.masip.coreaudio.hotplug")
    private let lock = NSLock()
    private var registrations: [(address: AudioObjectPropertyAddress, block: AudioObjectPropertyListenerBlock)] = []

    func start(onChange: @escaping @Sendable () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        guard registrations.isEmpty else { return }

        let selectors: [AudioObjectPropertySelector] = [
            kAudioHardwarePropertyDevices,
            kAudioHardwarePropertyDefaultInputDevice,
            kAudioHardwarePropertyDefaultOutputDevice
        ]

        for selector in selectors {
            var address = AudioObjectPropertyAddress(
                mSelector: selector,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            let block: AudioObjectPropertyListenerBlock = { _, _ in
                onChange()
            }
            let status = AudioObjectAddPropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                queue,
                block
            )
            if status == noErr {
                registrations.append((address, block))
            }
        }
    }

    func stop() {
        lock.lock()
        let current = registrations
        registrations.removeAll()
        lock.unlock()

        for entry in current {
            var address = entry.address
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                queue,
                entry.block
            )
        }
    }
}

// MARK: - Ring & Beep Playback Controller

private final class RingAudioController: @unchecked Sendable {
    private let lock = NSLock()
    private var outputGain: Float = 1.0
    private var ringEngine: AVAudioEngine?
    private var ringPlayer: AVAudioPlayerNode?
    private var ringAudioFile: AVAudioFile?
    private var ringSessionToken: UUID?

    private var beepEngine: AVAudioEngine?
    private var beepPlayer: AVAudioPlayerNode?
    private var beepStopWorkItem: DispatchWorkItem?

    private static func mappedPlaybackVolume(for uiLevel: Float) -> (mixer: Float, player: Float) {
        let clamped = max(0.0, min(2.0, uiLevel))
        if clamped <= 0.005 {
            return (0.0, 0.0)
        }
        if clamped <= 1.0 {
            return (powf(clamped, 2.2), 1.0)
        }
        return (1.0, min(2.5, powf(clamped, 1.5)))
    }

    func setOutputGain(_ uiLevel: Float) {
        let clamped = max(0.0, min(2.0, uiLevel))
        let volumes = Self.mappedPlaybackVolume(for: clamped)

        lock.lock()
        outputGain = clamped
        let activeRingEngine = ringEngine
        let activeRingPlayer = ringPlayer
        let activeBeepEngine = beepEngine
        let activeBeepPlayer = beepPlayer
        lock.unlock()

        activeRingEngine?.mainMixerNode.outputVolume = volumes.mixer
        activeRingPlayer?.volume = volumes.player
        activeBeepEngine?.mainMixerNode.outputVolume = volumes.mixer
        activeBeepPlayer?.volume = volumes.player
    }

    func startRinging(customSoundURL: URL?, outputDeviceId: AudioDeviceID?) {
        stopRinging()

        lock.lock()
        let currentGain = outputGain
        lock.unlock()
        let volumes = Self.mappedPlaybackVolume(for: currentGain)

        let sessionToken = UUID()
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)
        engine.mainMixerNode.outputVolume = volumes.mixer
        player.volume = volumes.player

        Self.configureOutputDevice(outputDeviceId, on: engine)

        if let customSoundURL,
           FileManager.default.fileExists(atPath: customSoundURL.path),
           let audioFile = try? AVAudioFile(forReading: customSoundURL) {
            let format = audioFile.processingFormat
            engine.connect(player, to: engine.mainMixerNode, format: format)
            do {
                try engine.start()
                lock.lock()
                ringEngine = engine
                ringPlayer = player
                ringAudioFile = audioFile
                ringSessionToken = sessionToken
                lock.unlock()

                scheduleRepeatingFile(audioFile, on: player, sessionToken: sessionToken)
                player.play()
                return
            } catch {
                engine.stop()
            }
        }

        let outputFormat = engine.outputNode.outputFormat(forBus: 0)
        let format: AVAudioFormat
        if outputFormat.sampleRate > 0 && outputFormat.channelCount > 0 {
            format = outputFormat
        } else {
            format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
        }

        guard let buffer = Self.makeRingtoneBuffer(format: format) else {
            return
        }

        engine.connect(player, to: engine.mainMixerNode, format: format)
        do {
            try engine.start()
            lock.lock()
            ringEngine = engine
            ringPlayer = player
            ringSessionToken = sessionToken
            lock.unlock()

            player.scheduleBuffer(buffer, at: nil, options: .loops, completionHandler: nil)
            player.play()
        } catch {
            engine.stop()
        }
    }

    func stopRinging() {
        lock.lock()
        ringSessionToken = nil
        let player = ringPlayer
        let engine = ringEngine
        ringPlayer = nil
        ringEngine = nil
        ringAudioFile = nil
        lock.unlock()

        player?.stop()
        engine?.stop()
    }

    func playSingleCallBeep(outputDeviceId: AudioDeviceID?) {
        stopBeep()

        lock.lock()
        let currentGain = outputGain
        lock.unlock()
        let volumes = Self.mappedPlaybackVolume(for: currentGain)

        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)
        engine.mainMixerNode.outputVolume = volumes.mixer
        player.volume = volumes.player

        Self.configureOutputDevice(outputDeviceId, on: engine)

        let outputFormat = engine.outputNode.outputFormat(forBus: 0)
        let format: AVAudioFormat
        if outputFormat.sampleRate > 0 && outputFormat.channelCount > 0 {
            format = outputFormat
        } else {
            format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
        }

        guard let buffer = Self.makeBeepBuffer(format: format) else {
            return
        }

        engine.connect(player, to: engine.mainMixerNode, format: format)
        do {
            try engine.start()
            let workItem = DispatchWorkItem { [weak self] in
                self?.stopBeep()
            }

            lock.lock()
            beepEngine = engine
            beepPlayer = player
            beepStopWorkItem = workItem
            lock.unlock()

            player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
            player.play()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: workItem)
        } catch {
            engine.stop()
        }
    }

    func stopBeep() {
        lock.lock()
        let workItem = beepStopWorkItem
        let player = beepPlayer
        let engine = beepEngine
        beepStopWorkItem = nil
        beepPlayer = nil
        beepEngine = nil
        lock.unlock()

        workItem?.cancel()
        player?.stop()
        engine?.stop()
    }

    private func scheduleRepeatingFile(
        _ audioFile: AVAudioFile,
        on player: AVAudioPlayerNode,
        sessionToken: UUID
    ) {
        audioFile.framePosition = 0
        player.scheduleFile(audioFile, at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            guard let self else { return }
            self.lock.lock()
            let isStillActive = (self.ringSessionToken == sessionToken)
            let activePlayer = self.ringPlayer
            let activeFile = self.ringAudioFile
            self.lock.unlock()

            guard isStillActive, let activePlayer, let activeFile else { return }
            self.scheduleRepeatingFile(activeFile, on: activePlayer, sessionToken: sessionToken)
        }
    }

    private static func configureOutputDevice(_ deviceId: AudioDeviceID?, on engine: AVAudioEngine) {
        guard let deviceId,
              deviceId != 0,
              let audioUnit = engine.outputNode.audioUnit else {
            return
        }
        var mutableId = deviceId
        AudioUnitSetProperty(
            audioUnit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &mutableId,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        )
    }

    private static func makeRingtoneBuffer(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let sampleRate = format.sampleRate
        let ringDuration = 1.2
        let silenceDuration = 2.0
        let totalDuration = ringDuration + silenceDuration

        let ringFrames = AVAudioFrameCount(ringDuration * sampleRate)
        let totalFrames = AVAudioFrameCount(totalDuration * sampleRate)

        guard totalFrames > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: totalFrames),
              let channelData = buffer.floatChannelData else {
            return nil
        }

        buffer.frameLength = totalFrames
        let channelCount = Int(format.channelCount)
        let fadeFrames = min(Int(0.015 * sampleRate), Int(ringFrames) / 4)

        for frame in 0..<Int(totalFrames) {
            let sample: Float
            if frame < Int(ringFrames) {
                let t = Double(frame) / sampleRate
                let tone = (sin(2.0 * .pi * 440.0 * t) + sin(2.0 * .pi * 480.0 * t)) * 0.5
                let envelope: Double
                if fadeFrames > 0 && frame < fadeFrames {
                    envelope = Double(frame) / Double(fadeFrames)
                } else if fadeFrames > 0 && frame > (Int(ringFrames) - fadeFrames) {
                    envelope = Double(Int(ringFrames) - frame) / Double(fadeFrames)
                } else {
                    envelope = 1.0
                }
                sample = Float(0.18 * tone * envelope)
            } else {
                sample = 0.0
            }

            for channel in 0..<channelCount {
                channelData[channel][frame] = sample
            }
        }

        return buffer
    }

    private static func makeBeepBuffer(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let sampleRate = format.sampleRate
        let duration = 0.16
        let totalFrames = AVAudioFrameCount(duration * sampleRate)

        guard totalFrames > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: totalFrames),
              let channelData = buffer.floatChannelData else {
            return nil
        }

        buffer.frameLength = totalFrames
        let channelCount = Int(format.channelCount)
        let fadeFrames = min(Int(0.015 * sampleRate), Int(totalFrames) / 3)

        for frame in 0..<Int(totalFrames) {
            let t = Double(frame) / sampleRate
            let tone = sin(2.0 * .pi * 880.0 * t)
            let envelope: Double
            if fadeFrames > 0 && frame < fadeFrames {
                envelope = Double(frame) / Double(fadeFrames)
            } else if fadeFrames > 0 && frame > (Int(totalFrames) - fadeFrames) {
                envelope = Double(Int(totalFrames) - frame) / Double(fadeFrames)
            } else {
                envelope = 1.0
            }
            let sample = Float(0.16 * tone * envelope)

            for channel in 0..<channelCount {
                channelData[channel][frame] = sample
            }
        }

        return buffer
    }
}

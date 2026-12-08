import AppKit
import Foundation
import Network

public final class NetworkResilienceMonitor: @unchecked Sendable {
    private let lock = NSLock()
    private let monitorQueue = DispatchQueue(label: "com.ma.masip.network.monitor")
    private let debounceQueue = DispatchQueue(label: "com.ma.masip.network.debounce")
    private let debounceInterval: TimeInterval = 1.5

    private var monitor: NWPathMonitor?
    private var wakeObserver: NSObjectProtocol?
    private var pendingWorkItem: DispatchWorkItem?
    private var onNetworkReady: (@Sendable () -> Void)?
    private var isRunning = false
    private var hasSeenInitialPath = false
    private var lastPathSignature: String?

    public init() {}

    deinit {
        stop()
    }

    public func start(onNetworkReady: @escaping @Sendable () -> Void) {
        stop()

        let newMonitor = NWPathMonitor()
        newMonitor.pathUpdateHandler = { [weak self] path in
            self?.handlePathUpdate(path)
        }

        let observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.scheduleDebouncedCallback()
        }

        lock.lock()
        self.onNetworkReady = onNetworkReady
        self.monitor = newMonitor
        self.wakeObserver = observer
        self.hasSeenInitialPath = false
        self.lastPathSignature = nil
        self.isRunning = true
        lock.unlock()

        newMonitor.start(queue: monitorQueue)
    }

    public func stop() {
        lock.lock()
        isRunning = false
        onNetworkReady = nil
        let workItem = pendingWorkItem
        pendingWorkItem = nil
        let currentMonitor = monitor
        monitor = nil
        let currentObserver = wakeObserver
        wakeObserver = nil
        hasSeenInitialPath = false
        lastPathSignature = nil
        lock.unlock()

        workItem?.cancel()
        currentMonitor?.cancel()
        if let currentObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(currentObserver)
        }
    }

    private func handlePathUpdate(_ path: NWPath) {
        let interfaceNames = path.availableInterfaces.map(\.name).joined(separator: ",")
        let signature = "\(Self.statusLabel(path.status))|\(interfaceNames)|\(path.isExpensive)|\(path.isConstrained)"

        lock.lock()
        let shouldTrigger: Bool
        if !hasSeenInitialPath {
            hasSeenInitialPath = true
            lastPathSignature = signature
            shouldTrigger = false
        } else if path.status == .satisfied && signature != lastPathSignature {
            lastPathSignature = signature
            shouldTrigger = true
        } else {
            lastPathSignature = signature
            shouldTrigger = false
        }
        lock.unlock()

        if shouldTrigger {
            scheduleDebouncedCallback()
        }
    }

    private func scheduleDebouncedCallback() {
        lock.lock()
        guard isRunning, onNetworkReady != nil else {
            lock.unlock()
            return
        }

        pendingWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let active = self.isRunning
            let callback = self.onNetworkReady
            self.lock.unlock()

            if active {
                callback?()
            }
        }
        pendingWorkItem = workItem
        lock.unlock()

        debounceQueue.asyncAfter(deadline: .now() + debounceInterval, execute: workItem)
    }

    private static func statusLabel(_ status: NWPath.Status) -> String {
        switch status {
        case .satisfied:
            return "satisfied"
        case .unsatisfied:
            return "unsatisfied"
        case .requiresConnection:
            return "requiresConnection"
        @unknown default:
            return "unknown"
        }
    }
}

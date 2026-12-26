import Foundation

@MainActor final class LidSession {
    static var sleepDisabled: Bool? { PowerState.disabled }
    static var closed: Bool { PowerState.property("AppleClamshellState") == true }

    private let connection: NSXPCConnection
    private var nextPulse = ContinuousClock.now
    private var timeout = ContinuousClock.now
    private var ending = false
    private(set) var running = false
    private(set) var acknowledged = false

    init(connection: NSXPCConnection = NSXPCConnection(machServiceName: powerService, options: .privileged)) {
        self.connection = connection
    }

    func start() {
        running = true
        connection.remoteObjectInterface = NSXPCInterface(with: PowerProtocol.self)
        connection.invalidationHandler = { @Sendable [weak self] in
            Task { @MainActor in self?.disconnect() }
        }
        connection.interruptionHandler = connection.invalidationHandler
        connection.resume()
        timeout = .now + .seconds(12)
        poll()
    }

    func poll() {
        guard running else { return }
        guard ContinuousClock.now < timeout else { disconnect(); return }
        guard !ending, ContinuousClock.now >= nextPulse else { return }
        nextPulse = .now + .seconds(5)
        proxy()?.renew { @Sendable [weak self] success in
            Task { @MainActor in
                guard let self, self.running, !self.ending else { return }
                guard success else { self.disconnect(); return }
                self.acknowledged = true
                self.timeout = .now + .seconds(12)
            }
        }
    }

    private func proxy() -> PowerProtocol? {
        connection.remoteObjectProxyWithErrorHandler { @Sendable [weak self] _ in
            Task { @MainActor in self?.disconnect() }
        } as? PowerProtocol
    }

    func stop() {
        guard running, !ending else { return }
        ending = true
        timeout = .now + .seconds(8)
        proxy()?.end { @Sendable [weak self] _ in
            Task { @MainActor in self?.disconnect() }
        }
    }

    private func disconnect() {
        guard running else { return }
        running = false
        connection.invalidate()
    }
}

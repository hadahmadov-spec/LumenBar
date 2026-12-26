import Foundation

/// Keeps system sleep off until it is stopped or lost.
@MainActor protocol SleepLock: AnyObject {
    /// False once the lock is released or lost. It never becomes true again.
    var running: Bool { get }
    /// True after the helper confirmed that sleep is off.
    var acknowledged: Bool { get }
    func start()
    func poll()
    func stop()
}

/// The app's side of the connection to the root helper.
///
/// XPC calls back on its own queue. Every callback is `@Sendable` and hops to the
/// main actor, otherwise Swift stops the app when the helper is unreachable.
@MainActor final class LidSession: SleepLock {
    private static let renewal = Duration.seconds(5)
    private static let patience = Duration.seconds(12)
    private static let stopPatience = Duration.seconds(8)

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
        timeout = .now + Self.patience
        poll()
    }

    func poll() {
        guard running else { return }
        guard ContinuousClock.now < timeout else { return disconnect() }
        guard !ending, ContinuousClock.now >= nextPulse else { return }
        nextPulse = .now + Self.renewal
        helper()?.renew { @Sendable [weak self] success in
            Task { @MainActor in self?.renewed(success) }
        }
    }

    private func renewed(_ success: Bool) {
        guard running, !ending else { return }
        guard success else { return disconnect() }
        acknowledged = true
        timeout = .now + Self.patience
    }

    func stop() {
        guard running, !ending else { return }
        ending = true
        timeout = .now + Self.stopPatience
        helper()?.end { @Sendable [weak self] _ in
            Task { @MainActor in self?.disconnect() }
        }
    }

    private func helper() -> PowerProtocol? {
        connection.remoteObjectProxyWithErrorHandler { @Sendable [weak self] _ in
            Task { @MainActor in self?.disconnect() }
        } as? PowerProtocol
    }

    private func disconnect() {
        guard running else { return }
        running = false
        connection.invalidate()
    }
}

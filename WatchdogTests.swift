import Foundation

@main struct WatchdogTests {
    static func main() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let marker = dir.appendingPathComponent("active").path
        var disabled = false
        var failRestore = false
        var writes = [Bool]()
        let lease = SleepLease(marker: marker, read: { disabled }) { target in
            writes.append(target)
            if !target && failRestore { return false }
            disabled = target
            return true
        }
        let a = UUID(), b = UUID()
        disabled = true
        precondition(!lease.renew(a) && writes.isEmpty)
        disabled = false
        precondition(lease.renew(a) && lease.renew(a) && disabled)
        precondition(!lease.renew(b) && !lease.end(b) && disabled)
        precondition(lease.end(a) && !disabled && !lease.marked)
        precondition(writes == [true, false])
        precondition(lease.renew(b))
        lease.expiry = .now
        lease.check()
        precondition(!disabled && !lease.marked)
        precondition(lease.renew(a))
        failRestore = true
        precondition(!lease.end(a) && lease.marked && !lease.renew(b))
        failRestore = false
        lease.check()
        precondition(!disabled && !lease.marked)
        precondition(lease.renew(b))
        let restarted = SleepLease(marker: marker, read: { disabled }) { disabled = $0; return true }
        restarted.check()
        precondition(!disabled && !restarted.marked)
        print("PASS: existing settings, owner, renewal, stop, expiry, retry, crash recovery")
    }
}

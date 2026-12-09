import Foundation
import os

struct SocketAddress: @unchecked Sendable {
    var storage = sockaddr_storage()
    var length: socklen_t = 0
    var family: Int32 { Int32(storage.ss_family) }

    private struct CacheEntry {
        let address: SocketAddress
        let expiresAt: UInt64
    }

    private static let cacheTTLNs: UInt64 = 60 * 1_000_000_000
    private static let addressCache = OSAllocatedUnfairLock<[String: CacheEntry]>(initialState: [:])

    static func clearCache() {
        addressCache.withLock { $0.removeAll() }
    }

    /// Resolves `host` (a numeric IPv4/IPv6 address or a hostname) to its first address.
    /// Numeric addresses are parsed in-memory; hostname lookups are cached for 60s.
    static func resolve(_ host: String, port: UInt16 = 0, numericOnly: Bool = false) -> SocketAddress? {
        if let numeric = resolveAddress(host, port: port, flags: AI_NUMERICHOST) {
            return numeric
        }
        guard !numericOnly else { return nil }

        let key = port == 0 ? host : "\(host):\(port)"
        let now = DispatchTime.now().uptimeNanoseconds
        if let cached = addressCache.withLock({ $0[key] }), cached.expiresAt > now {
            return cached.address
        }

        guard let resolved = resolveAddress(host, port: port, flags: AI_ADDRCONFIG) else {
            return nil
        }
        addressCache.withLock { $0[key] = CacheEntry(address: resolved, expiresAt: now + cacheTTLNs) }
        return resolved
    }

    private static func resolveAddress(_ host: String, port: UInt16, flags: Int32) -> SocketAddress? {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_DGRAM
        hints.ai_flags = flags

        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, port == 0 ? nil : String(port), &hints, &result) == 0, let info = result else {
            return nil
        }
        defer { freeaddrinfo(result) }

        let addrLen = Int(info.pointee.ai_addrlen)
        guard addrLen > 0, addrLen <= MemoryLayout<sockaddr_storage>.size else { return nil }

        var address = SocketAddress()
        address.length = info.pointee.ai_addrlen
        withUnsafeMutableBytes(of: &address.storage) { buffer in
            buffer.copyMemory(from: UnsafeRawBufferPointer(start: info.pointee.ai_addr, count: addrLen))
        }
        return address
    }
}

enum ReplyMatch {
    case matched
    case failed
    case ignore
}

/// Sends `packet` from a new socket and waits for a datagram that `matchReply` accepts.
/// Returns the round-trip time in milliseconds, or nil on error, rejection, or timeout.
func socketRoundTrip(
    to address: SocketAddress,
    type: Int32,
    protocol proto: Int32,
    packet: [UInt8],
    timeout: TimeInterval,
    connectSocket: Bool = false,
    matchReply: (UnsafeBufferPointer<UInt8>) -> ReplyMatch
) -> Double? {
    guard timeout.isFinite, timeout > 0 else { return nil }

    let fd = socket(address.family, type, proto)
    guard fd >= 0 else { return nil }
    defer { close(fd) }

    var destination = address.storage
    if connectSocket {
        let connected = withUnsafePointer(to: &destination) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, address.length)
            }
        }
        guard connected == 0 else { return nil }
    }

    let startNs = DispatchTime.now().uptimeNanoseconds
    let deadlineNs = startNs + UInt64(timeout * 1_000_000_000)

    let sent: Int
    if connectSocket {
        sent = send(fd, packet, packet.count, 0)
    } else {
        sent = withUnsafePointer(to: &destination) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                sendto(fd, packet, packet.count, 0, $0, address.length)
            }
        }
    }
    guard sent == packet.count else { return nil }

    // The socket can also receive unrelated datagrams (other pings, ICMPv6 neighbor discovery), so poll
    // against the exact remaining deadline until our matching reply arrives.
    return withUnsafeTemporaryAllocation(of: UInt8.self, capacity: 2048) { buffer in
        guard let baseAddress = buffer.baseAddress else { return nil }

        while true {
            let nowNs = DispatchTime.now().uptimeNanoseconds
            guard nowNs < deadlineNs else { return nil }

            let remainingMs = max(1, Int32(min(UInt64(Int32.max), (deadlineNs - nowNs + 999_999) / 1_000_000)))
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&pfd, 1, remainingMs)
            if ready < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if ready == 0 { return nil }
            if (pfd.revents & Int16(POLLERR | POLLHUP | POLLNVAL)) != 0 { return nil }

            let count = recv(fd, baseAddress, buffer.count, MSG_DONTWAIT)
            let receivedNs = DispatchTime.now().uptimeNanoseconds
            if count < 0 {
                if errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK { continue }
                return nil
            }

            switch matchReply(UnsafeBufferPointer(start: baseAddress, count: count)) {
            case .matched:
                return Double(receivedNs &- startNs) / 1_000_000
            case .failed:
                return nil
            case .ignore:
                continue
            }
        }
    }
}

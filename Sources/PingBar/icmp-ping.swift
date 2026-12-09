import Foundation
import os

/// Pings over an unprivileged ICMP datagram socket, so no `/sbin/ping` process is spawned.
enum ICMPPing {
    /// Stable per-process identifier avoids creating a new NAT conntrack entry on every ping.
    private static let identifier = UInt16.random(in: .min ... .max)
    private static let sequenceCounter = OSAllocatedUnfairLock<UInt16>(initialState: 0)

    static func ping(_ host: String, timeout: TimeInterval = 2) -> Double? {
        guard let address = SocketAddress.resolve(host) else { return nil }
        let isIPv6 = address.family == AF_INET6
        let sequence = sequenceCounter.withLock { value -> UInt16 in
            value &+= 1
            return value
        }

        return socketRoundTrip(
            to: address,
            type: SOCK_DGRAM,
            protocol: isIPv6 ? IPPROTO_ICMPV6 : IPPROTO_ICMP,
            packet: ICMPPacket.echoRequest(identifier: identifier, sequence: sequence, isIPv6: isIPv6),
            timeout: timeout
        ) { packet in
            ICMPPacket.isEchoReply(packet, identifier: identifier, sequence: sequence, isIPv6: isIPv6) ? .matched : .ignore
        }
    }
}

enum ICMPPacket {
    static func echoRequest(identifier: UInt16, sequence: UInt16, isIPv6: Bool) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 64)
        bytes[0] = isIPv6 ? 128 : 8
        bytes[4] = UInt8(identifier >> 8)
        bytes[5] = UInt8(identifier & 0xFF)
        bytes[6] = UInt8(sequence >> 8)
        bytes[7] = UInt8(sequence & 0xFF)
        // The kernel fills in the ICMPv6 checksum itself; ICMPv4 needs it computed here.
        if !isIPv6 {
            let sum = checksum(bytes)
            bytes[2] = UInt8(sum >> 8)
            bytes[3] = UInt8(sum & 0xFF)
        }
        return bytes
    }

    /// Datagram ICMPv4 sockets on macOS deliver the IP header too; ICMPv6 sockets don't.
    static func isEchoReply(_ packet: UnsafeBufferPointer<UInt8>, identifier: UInt16, sequence: UInt16, isIPv6: Bool) -> Bool {
        var offset = 0
        if !isIPv6 {
            guard packet.count >= 20 else { return false }
            let first = packet[0]
            guard (first >> 4) == 4 else { return false }
            offset = Int(first & 0x0F) * 4
            guard offset >= 20, packet[9] == UInt8(IPPROTO_ICMP) else { return false }
        }
        guard packet.count >= offset + 8 else { return false }
        return packet[offset] == (isIPv6 ? 129 : 0)
            && packet[offset + 1] == 0
            && packet[offset + 4] == UInt8(identifier >> 8)
            && packet[offset + 5] == UInt8(identifier & 0xFF)
            && packet[offset + 6] == UInt8(sequence >> 8)
            && packet[offset + 7] == UInt8(sequence & 0xFF)
    }

    static func isEchoReply(_ packet: [UInt8], identifier: UInt16, sequence: UInt16, isIPv6: Bool) -> Bool {
        packet.withUnsafeBufferPointer { isEchoReply($0, identifier: identifier, sequence: sequence, isIPv6: isIPv6) }
    }

    static func checksum(_ bytes: [UInt8]) -> UInt16 {
        var sum: UInt32 = 0
        var index = 0
        while index + 1 < bytes.count {
            sum += UInt32(bytes[index]) << 8 | UInt32(bytes[index + 1])
            index += 2
        }
        if index < bytes.count { sum += UInt32(bytes[index]) << 8 }
        while sum >> 16 != 0 { sum = (sum & 0xFFFF) + (sum >> 16) }
        return ~UInt16(sum)
    }
}

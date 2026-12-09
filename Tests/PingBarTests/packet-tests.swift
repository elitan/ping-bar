import Foundation
import Testing
@testable import PingBar

struct ICMPPacketTests {
    private func ipv4Header(ihlWords: UInt8 = 5, version: UInt8 = 4, proto: UInt8 = UInt8(IPPROTO_ICMP)) -> [UInt8] {
        var header = [UInt8](repeating: 0, count: max(Int(ihlWords) * 4, 20))
        header[0] = (version << 4) | (ihlWords & 0x0F)
        header[9] = proto
        return header
    }

    @Test func echoRequestHasAValidChecksum() {
        let packet = ICMPPacket.echoRequest(identifier: 0x1234, sequence: 0xABCD, isIPv6: false)
        #expect(packet[0] == 8)
        #expect(Array(packet[4..<8]) == [0x12, 0x34, 0xAB, 0xCD])
        // A packet including its own checksum sums to zero.
        #expect(ICMPPacket.checksum(packet) == 0)
    }

    @Test func ipv6EchoRequestLeavesChecksumToTheKernel() {
        let packet = ICMPPacket.echoRequest(identifier: 1, sequence: 2, isIPv6: true)
        #expect(packet[0] == 128)
        #expect(packet[2] == 0 && packet[3] == 0)
    }

    @Test func matchesIPv4ReplyAfterTheIPHeader() {
        let ipHeader = ipv4Header()
        let reply: [UInt8] = [0, 0, 0, 0, 0x12, 0x34, 0xAB, 0xCD]
        #expect(ICMPPacket.isEchoReply(ipHeader + reply, identifier: 0x1234, sequence: 0xABCD, isIPv6: false))
        #expect(!ICMPPacket.isEchoReply(ipHeader + reply, identifier: 0x1234, sequence: 0xABCE, isIPv6: false))
        #expect(!ICMPPacket.isEchoReply(reply, identifier: 0x1234, sequence: 0xABCD, isIPv6: false))
    }

    @Test func validatesIPv4HeaderOptionsVersionAndProtocol() {
        let reply: [UInt8] = [0, 0, 0, 0, 0x12, 0x34, 0xAB, 0xCD]
        // 24-byte IP header (IHL = 6, with IP options)
        #expect(ICMPPacket.isEchoReply(ipv4Header(ihlWords: 6) + reply, identifier: 0x1234, sequence: 0xABCD, isIPv6: false))
        // Wrong IP version
        #expect(!ICMPPacket.isEchoReply(ipv4Header(version: 6) + reply, identifier: 0x1234, sequence: 0xABCD, isIPv6: false))
        // Wrong protocol (UDP instead of ICMP)
        #expect(!ICMPPacket.isEchoReply(ipv4Header(proto: UInt8(IPPROTO_UDP)) + reply, identifier: 0x1234, sequence: 0xABCD, isIPv6: false))
        // Malformed IHL < 5
        #expect(!ICMPPacket.isEchoReply(ipv4Header(ihlWords: 4) + reply, identifier: 0x1234, sequence: 0xABCD, isIPv6: false))
        // Non-zero ICMP code
        let badCodeReply: [UInt8] = [0, 1, 0, 0, 0x12, 0x34, 0xAB, 0xCD]
        #expect(!ICMPPacket.isEchoReply(ipv4Header() + badCodeReply, identifier: 0x1234, sequence: 0xABCD, isIPv6: false))
    }

    @Test func matchesIPv6Reply() {
        let reply: [UInt8] = [129, 0, 0, 0, 0x00, 0x01, 0x00, 0x02]
        #expect(ICMPPacket.isEchoReply(reply, identifier: 1, sequence: 2, isIPv6: true))
        // Our own echo request looped back is not a reply.
        #expect(!ICMPPacket.isEchoReply([128] + reply.dropFirst(), identifier: 1, sequence: 2, isIPv6: true))
    }
}

struct DNSPacketTests {
    @Test func encodesAnAQueryAndHandlesTrailingDot() {
        let expected: [UInt8] = [
            0xBE, 0xEF, 0x01, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0,
            1, 0x61, 2, 0x62, 0x63, 0,
            0x00, 0x01, 0x00, 0x01,
        ]
        #expect(DNSPacket.query(id: 0xBEEF, hostname: "a.bc") == expected)
        #expect(DNSPacket.query(id: 0xBEEF, hostname: "a.bc.") == expected)
    }

    @Test func rejectsInvalidHostnames() {
        #expect(DNSPacket.query(id: 1, hostname: "") == nil)
        #expect(DNSPacket.query(id: 1, hostname: ".") == nil)
        #expect(DNSPacket.query(id: 1, hostname: "a..b") == nil)
        #expect(DNSPacket.query(id: 1, hostname: ".google.com") == nil)
        #expect(DNSPacket.query(id: 1, hostname: "google.com..") == nil)
        #expect(DNSPacket.query(id: 1, hostname: String(repeating: "a", count: 64) + ".com") == nil)
        // > 253 total characters
        let tooLong = (0..<5).map { _ in String(repeating: "a", count: 55) }.joined(separator: ".")
        #expect(DNSPacket.query(id: 1, hostname: tooLong) == nil)
    }

    @Test func classifiesResponsesIntoMatchedFailedAndIgnored() {
        var response: [UInt8] = [0xBE, 0xEF, 0x81, 0x80] + [UInt8](repeating: 0, count: 8)
        #expect(DNSPacket.isSuccessfulResponse(response, id: 0xBEEF))
        #expect(!DNSPacket.isSuccessfulResponse(response, id: 0xBEEE))

        // Different transaction ID is ignored so the probe keeps waiting.
        #expect(response.withUnsafeBufferPointer { DNSPacket.matchResponse($0, id: 0xBEEE) } == .ignore)

        // Matching ID with NXDOMAIN fails immediately instead of timing out.
        response[3] = 0x83
        #expect(response.withUnsafeBufferPointer { DNSPacket.matchResponse($0, id: 0xBEEF) } == .failed)
        #expect(!DNSPacket.isSuccessfulResponse(response, id: 0xBEEF))

        // Truncated packet or query (QR=0) is ignored.
        let queryPacket: [UInt8] = [0xBE, 0xEF, 0x01, 0x00] + [UInt8](repeating: 0, count: 8)
        #expect(queryPacket.withUnsafeBufferPointer { DNSPacket.matchResponse($0, id: 0xBEEF) } == .ignore)
        #expect([0xBE, 0xEF].withUnsafeBufferPointer { DNSPacket.matchResponse($0, id: 0xBEEF) } == .ignore)
    }
}

struct CaptivePortalTests {
    @Test func detectsHealthyAppleSuccessPage() {
        let body = "<HTML><HEAD><TITLE>Success</TITLE></HEAD><BODY>Success</BODY></HTML>"
        #expect(CaptivePortal.detectLoginURL(statusCode: 200, locationHeader: nil, body: body, finalURL: CaptivePortal.testURL) == nil)
    }

    @Test func returnsRedirectLocationWithoutFollowingIt() {
        let login = CaptivePortal.detectLoginURL(
            statusCode: 302,
            locationHeader: "https://wifi.hotel.local/login?next=1",
            body: "",
            finalURL: CaptivePortal.testURL
        )
        #expect(login == URL(string: "https://wifi.hotel.local/login?next=1"))
    }

    @Test func doesNotFalseNegativeOnBootstrapSuccessClass() {
        let body = "<html><head><title>Hotel WiFi</title></head><body><button class='btn-success'>Login</button></body></html>"
        let login = CaptivePortal.detectLoginURL(statusCode: 200, locationHeader: nil, body: body, finalURL: CaptivePortal.testURL)
        #expect(login == CaptivePortal.testURL)
    }
}

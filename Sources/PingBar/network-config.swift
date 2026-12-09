import Foundation
import SystemConfiguration

struct NetworkConfig: Equatable, Sendable {
    var gateway: String?
    var dnsServer: String?
}

/// Observes the default gateway and DNS server via configd notifications (zero steady-state polling).
final class NetworkConfigMonitor: @unchecked Sendable {
    nonisolated(unsafe) private static let ipv4Key = "State:/Network/Global/IPv4" as CFString
    nonisolated(unsafe) private static let ipv6Key = "State:/Network/Global/IPv6" as CFString
    nonisolated(unsafe) private static let dnsKey = "State:/Network/Global/DNS" as CFString
    nonisolated(unsafe) private static let observedKeys: CFArray = [ipv4Key, ipv6Key, dnsKey] as CFArray

    private let queue = DispatchQueue(label: "com.elitan.pingbar.network-config", qos: .utility)
    private let onChange: @Sendable (NetworkConfig) -> Void
    private var store: SCDynamicStore?

    init(onChange: @escaping @Sendable (NetworkConfig) -> Void) {
        self.onChange = onChange

        var context = SCDynamicStoreContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let callback: SCDynamicStoreCallBack = { _, _, info in
            guard let info else { return }
            let monitor = Unmanaged<NetworkConfigMonitor>.fromOpaque(info).takeUnretainedValue()
            monitor.notifyCurrent()
        }

        if let store = SCDynamicStoreCreate(nil, "PingBar" as CFString, callback, &context) {
            self.store = store
            SCDynamicStoreSetNotificationKeys(store, Self.observedKeys, nil)
            SCDynamicStoreSetDispatchQueue(store, queue)
        }
    }

    deinit {
        if let store {
            SCDynamicStoreSetDispatchQueue(store, nil)
        }
    }

    func refresh() {
        queue.async { [weak self] in
            self?.notifyCurrent()
        }
    }

    private func notifyCurrent() {
        let config = Self.read(from: store)
        onChange(config)
    }

    private static func read(from store: SCDynamicStore?) -> NetworkConfig {
        guard let values = SCDynamicStoreCopyMultiple(store, observedKeys, nil) as? [String: [String: Any]] else {
            return NetworkConfig()
        }

        let ipv4 = values["State:/Network/Global/IPv4"]
        let ipv6 = values["State:/Network/Global/IPv6"]
        let dns = values["State:/Network/Global/DNS"]

        let gateway = (ipv4?["Router"] as? String) ?? ipv6Gateway(from: ipv6)
        let dnsServer = (dns?["ServerAddresses"] as? [String])?.first
        return NetworkConfig(gateway: gateway, dnsServer: dnsServer)
    }

    /// Link-local IPv6 routers (`fe80::...`) require a `%interface` scope for `getaddrinfo`.
    private static func ipv6Gateway(from dict: [String: Any]?) -> String? {
        guard let router = dict?["Router"] as? String, !router.isEmpty else { return nil }
        if router.lowercased().hasPrefix("fe80:"), !router.contains("%"),
           let interface = dict?["PrimaryInterface"] as? String, !interface.isEmpty {
            return "\(router)%\(interface)"
        }
        return router
    }
}

import Foundation

enum SettingsKey {
    static let internetTarget = "internetTarget"
    static let dnsHostname = "dnsHostname"
    static let pingInterval = "pingInterval"
    static let showIconMode = "showIconMode"
}

struct AppSettings: Equatable, Sendable {
    static let defaultInternetTarget = "1.1.1.1"
    static let defaultDNSHostname = "google.com"
    static let defaultPingInterval = 1.0

    var internetTarget: String
    var dnsHostname: String
    var pingInterval: Double
    var showIconMode: Bool

    static func registerDefaults(_ defaults: UserDefaults = .standard) {
        defaults.register(defaults: [
            SettingsKey.internetTarget: defaultInternetTarget,
            SettingsKey.dnsHostname: defaultDNSHostname,
            SettingsKey.pingInterval: defaultPingInterval,
            SettingsKey.showIconMode: false,
        ])
    }

    static func sanitized(_ value: String?, fallback: String) -> String {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? fallback : trimmed
    }

    /// Accepts blank input (meaning "use the default"), hostnames, and IPv4/IPv6 literals.
    static func isValidHost(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count <= 253 else { return false }
        return trimmed.unicodeScalars.allSatisfy { hostCharacters.contains($0) }
            && !trimmed.hasPrefix(".") && !trimmed.hasPrefix("-")
    }

    private static let hostCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-:_%"))

    static var current: AppSettings { load(from: .standard) }

    static func load(from defaults: UserDefaults) -> AppSettings {
        let rawInterval = defaults.double(forKey: SettingsKey.pingInterval)
        let interval = rawInterval.isFinite && rawInterval >= 1 ? rawInterval : defaultPingInterval
        return AppSettings(
            internetTarget: sanitized(defaults.string(forKey: SettingsKey.internetTarget), fallback: defaultInternetTarget),
            dnsHostname: sanitized(defaults.string(forKey: SettingsKey.dnsHostname), fallback: defaultDNSHostname),
            pingInterval: interval,
            showIconMode: defaults.bool(forKey: SettingsKey.showIconMode)
        )
    }
}

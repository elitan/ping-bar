import AppKit
import Combine
import Foundation

@MainActor
final class Diagnostics: ObservableObject {
    private(set) var router = MetricHistory()
    private(set) var internet = MetricHistory()
    private(set) var dns = MetricHistory()
    private(set) var wifi: WiFiInfo?
    private(set) var gatewayIP: String?
    private(set) var dnsServerIP: String?
    private(set) var captivePortalURL: URL?
    private(set) var settings = AppSettings.current
    private(set) var isRunning = false

    /// Called when state visible in the menu bar (`internet`, `isRunning`, `settings.showIconMode`) changes.
    var onStatusBarUpdate: (() -> Void)?

    /// WiFi details and SwiftUI view updates only matter while the popover is visible.
    var isPopoverShown = false {
        didSet {
            guard isPopoverShown, !oldValue else { return }
            refreshWiFi()
            if isRunning && (captivePortalURL != nil || internet.latest == nil) {
                checkCaptivePortal()
            }
        }
    }

    private let locationManager = LocationManager()
    private var networkMonitor: NetworkConfigMonitor?
    private var probeTask: Task<Void, Never>?
    private var captiveTask: Task<Void, Never>?
    private var wakeTask: Task<Void, Never>?
    private var wifiTask: Task<Void, Never>?
    private var lastCaptiveCheck: ContinuousClock.Instant?
    private var isAsleep = false
    private var observers: [AnyCancellable] = []

    init() {
        locationManager.onAuthorizationChanged = { [weak self] in
            self?.refreshWiFi()
        }

        let monitor = NetworkConfigMonitor { [weak self] config in
            Task { @MainActor [weak self] in
                self?.applyNetworkConfig(config)
            }
        }
        networkMonitor = monitor
        monitor.refresh()

        observers = [
            NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.settingsDidChange() },
            NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.handleSleep() },
            NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.handleWake() },
        ]
    }

    deinit {
        probeTask?.cancel()
        captiveTask?.cancel()
        wakeTask?.cancel()
        wifiTask?.cancel()
    }

    func start() {
        guard !isRunning else { return }
        update(statusBar: true) {
            isRunning = true
        }
        networkMonitor?.refresh()
        if !isAsleep {
            startProbeLoop()
            checkCaptivePortal(force: true)
        }
    }

    func stop() {
        probeTask?.cancel()
        probeTask = nil
        captiveTask?.cancel()
        captiveTask = nil
        wakeTask?.cancel()
        wakeTask = nil
        lastCaptiveCheck = nil

        update(statusBar: true) {
            isRunning = false
            router = MetricHistory()
            internet = MetricHistory()
            dns = MetricHistory()
            captivePortalURL = nil
        }
    }

    func requestLocationPermission() {
        locationManager.requestPermission()
    }

    private func update(statusBar: Bool = false, _ changes: () -> Void) {
        if isPopoverShown { objectWillChange.send() }
        changes()
        if statusBar { onStatusBarUpdate?() }
    }

    private func startProbeLoop() {
        probeTask?.cancel()
        probeTask = Task { [weak self] in
            while !Task.isCancelled, let self {
                let started = SuspendingClock.now
                await self.probe()
                guard !Task.isCancelled else { return }
                try? await Task.sleep(until: started + .seconds(self.settings.pingInterval), clock: .suspending)
            }
        }
    }

    /// Runs one round of probes concurrently. The loop waits for it before scheduling the next one,
    /// so slow rounds on a bad network can't pile up.
    private func probe() async {
        let gateway = gatewayIP
        let dnsServer = dnsServerIP
        let target = settings.internetTarget
        let hostname = settings.dnsHostname
        let fetchWiFi = isPopoverShown

        async let routerLatency = offMainThread { gateway.flatMap { ICMPPing.ping($0) } }
        async let internetLatency = offMainThread { ICMPPing.ping(target) }
        async let dnsLatency = offMainThread { dnsServer.flatMap { DNSProbe.query(hostname, server: $0) } }
        async let wifiSnapshot: WiFiInfo? = fetchWiFi ? offMainThread { WiFiInfo.current() } : nil

        let (r, i, d, w) = await (routerLatency, internetLatency, dnsLatency, wifiSnapshot)
        guard !Task.isCancelled else { return }

        update(statusBar: true) {
            router.add(r)
            internet.add(i)
            dns.add(d)
            if fetchWiFi, w != wifi { wifi = w }
        }

        // Router reachable but internet blocked is the classic captive portal signature.
        if r != nil && i == nil {
            checkCaptivePortal()
        }
    }

    private func applyNetworkConfig(_ config: NetworkConfig) {
        let gatewayChanged = config.gateway != gatewayIP
        let dnsChanged = config.dnsServer != dnsServerIP
        guard gatewayChanged || dnsChanged else { return }

        SocketAddress.clearCache()
        update {
            if gatewayChanged {
                gatewayIP = config.gateway
                router = MetricHistory()
            }
            if dnsChanged {
                dnsServerIP = config.dnsServer
                dns = MetricHistory()
            }
        }

        if isPopoverShown { refreshWiFi() }
        if isRunning && !isAsleep { checkCaptivePortal(force: true) }
    }

    private func refreshWiFi() {
        wifiTask?.cancel()
        wifiTask = Task { [weak self] in
            let latest = await offMainThread { WiFiInfo.current() }
            guard !Task.isCancelled, let self, latest != self.wifi else { return }
            self.update { self.wifi = latest }
        }
    }

    /// Checks for a captive portal on demand, and only polls every 10s while a portal is active
    /// so the warning clears automatically once the user logs in.
    private func checkCaptivePortal(force: Bool = false) {
        guard isRunning, !isAsleep else { return }
        if !force, let last = lastCaptiveCheck, ContinuousClock.now - last < .seconds(10) {
            return
        }
        guard captiveTask == nil else { return }

        captiveTask = Task { [weak self] in
            defer { self?.captiveTask = nil }
            while !Task.isCancelled, let self {
                self.lastCaptiveCheck = .now
                let url = await CaptivePortal.loginURL()
                guard !Task.isCancelled else { return }
                if url != self.captivePortalURL {
                    self.update { self.captivePortalURL = url }
                }
                guard url != nil else { return }
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    private func handleSleep() {
        isAsleep = true
        wakeTask?.cancel()
        wakeTask = nil
        probeTask?.cancel()
        probeTask = nil
        captiveTask?.cancel()
        captiveTask = nil
    }

    private func handleWake() {
        isAsleep = false
        SocketAddress.clearCache()
        networkMonitor?.refresh()
        guard isRunning else { return }

        wakeTask?.cancel()
        wakeTask = Task { [weak self] in
            // Give Wi-Fi and DHCP a moment to reassociate before recording probes.
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self, self.isRunning, !self.isAsleep else { return }
            self.networkMonitor?.refresh()
            self.startProbeLoop()
            self.checkCaptivePortal(force: true)
        }
    }

    private func settingsDidChange() {
        let new = AppSettings.current
        guard new != settings else { return }

        let targetChanged = new.internetTarget != settings.internetTarget
        let dnsChanged = new.dnsHostname != settings.dnsHostname
        let intervalChanged = new.pingInterval != settings.pingInterval
        let iconModeChanged = new.showIconMode != settings.showIconMode

        update(statusBar: iconModeChanged || targetChanged) {
            if targetChanged { internet = MetricHistory() }
            if dnsChanged { dns = MetricHistory() }
            settings = new
        }

        if isRunning && !isAsleep && (intervalChanged || targetChanged || dnsChanged) {
            startProbeLoop()
        }
    }
}

/// The probes block for up to their timeout, so run them on a dispatch queue rather than the main
/// actor or Swift's cooperative thread pool.
private func offMainThread<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
    await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .utility).async { continuation.resume(returning: work()) }
    }
}

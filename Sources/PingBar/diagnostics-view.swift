import SwiftUI

struct DiagnosticsView: View {
    @ObservedObject var diagnostics: Diagnostics
    var onSettings: () -> Void
    var onQuit: () -> Void

    var body: some View {
        // No background: NSPopover supplies the native vibrant material in both appearances.
        VStack(spacing: 0) {
            connectionSection
                .padding(16)

            Divider()

            VStack(spacing: 16) {
                MetricRowView(title: "Router", detail: diagnostics.gatewayIP,
                              history: diagnostics.router, isRunning: diagnostics.isRunning)
                MetricRowView(title: "Internet", detail: diagnostics.settings.internetTarget,
                              history: diagnostics.internet, isRunning: diagnostics.isRunning)
                MetricRowView(title: "DNS", detail: diagnostics.dnsServerIP,
                              history: diagnostics.dns, isRunning: diagnostics.isRunning)
            }
            .padding(16)

            Divider()

            footer
        }
        .frame(width: 336)
    }

    // MARK: Connection

    private var connectionSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                connectionBadge
                VStack(alignment: .leading, spacing: 1) {
                    Text(connectionTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    connectionSubtitle
                        .font(.system(size: 11))
                }
                Spacer(minLength: 8)
                if let wifi = diagnostics.wifi {
                    Text(wifi.band == "?" ? wifi.wifiStandard : "\(wifi.wifiStandard) · \(wifi.band)")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(.quaternary))
                        .fixedSize()
                }
            }

            if let loginURL = diagnostics.captivePortalURL {
                captivePortalBanner(loginURL)
            }

            if let wifi = diagnostics.wifi {
                let snr = wifi.rssi - wifi.noise
                HStack(spacing: 0) {
                    wifiMetric("Signal", "\(wifi.rssi)", "dBm", Color(nsColor: signalColor(wifi.rssi)))
                    wifiMetric("Noise", "\(wifi.noise)", "dBm", .primary)
                    wifiMetric("SNR", "\(snr)", "dB", Color(nsColor: snrColor(snr)))
                    wifiMetric("Rate", "\(Int(wifi.linkRate))", "Mbps", .primary)
                }
            }
        }
    }

    private var connectionTitle: String {
        if let wifi = diagnostics.wifi { return wifi.ssid ?? "Wi-Fi" }
        return diagnostics.gatewayIP == nil ? "Not Connected" : "Connected"
    }

    @ViewBuilder
    private var connectionSubtitle: some View {
        if diagnostics.captivePortalURL != nil {
            Text("Login required").foregroundColor(.orange)
        } else if let wifi = diagnostics.wifi, wifi.ssid == nil {
            Button("Show network name…") {
                diagnostics.requestLocationPermission()
            }
            .buttonStyle(.link)
            .help("PingBar needs Location access for macOS to reveal the Wi-Fi network name.")
        } else if diagnostics.wifi != nil {
            Text("Connected").foregroundStyle(.secondary)
        } else {
            Text(diagnostics.gatewayIP == nil ? "No network available" : "Not using Wi-Fi")
                .foregroundStyle(.secondary)
        }
    }

    private var connectionBadge: some View {
        let connected = diagnostics.wifi != nil || diagnostics.gatewayIP != nil
        let symbol = diagnostics.wifi != nil ? "wifi" : (connected ? "network" : "wifi.slash")
        let tint: Color = diagnostics.captivePortalURL != nil ? .orange : .accentColor

        return Image(systemName: symbol)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(connected ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
            .frame(width: 28, height: 28)
            .background(Circle().fill(connected ? AnyShapeStyle(tint) : AnyShapeStyle(.quaternary)))
            .accessibilityHidden(true)
    }

    private func wifiMetric(_ label: String, _ value: String, _ unit: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            (Text(value).font(.system(size: 12.5, weight: .medium)).foregroundColor(color)
                + Text(" " + unit).font(.system(size: 10)).foregroundColor(.secondary))
                .monospacedDigit()
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func captivePortalBanner(_ loginURL: URL) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 15))
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 1) {
                Text("Network login required")
                    .font(.system(size: 12, weight: .semibold))
                Text("Sign in to reach the internet.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button("Log In…") { NSWorkspace.shared.open(loginURL) }
                .controlSize(.small)
                .help(loginURL.absoluteString)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.orange.opacity(0.12))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.35), lineWidth: 0.5)
                )
        )
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 2) {
            Button {
                diagnostics.isRunning ? diagnostics.stop() : diagnostics.start()
            } label: {
                Label(diagnostics.isRunning ? "Stop" : "Start",
                      systemImage: diagnostics.isRunning ? "stop.fill" : "play.fill")
            }
            .help(diagnostics.isRunning ? "Stop measuring and clear history" : "Start measuring")

            Spacer()

            Button(action: onSettings) {
                Image(systemName: "gearshape")
            }
            .keyboardShortcut(",", modifiers: .command)
            .help("Settings (⌘,)")
            .accessibilityLabel("Settings")

            Button(action: onQuit) {
                Image(systemName: "power")
            }
            .keyboardShortcut("q", modifiers: .command)
            .help("Quit PingBar (⌘Q)")
            .accessibilityLabel("Quit PingBar")
        }
        .buttonStyle(FooterButtonStyle())
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }
}

/// Borderless toolbar-style button with a subtle hover and pressed highlight.
private struct FooterButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverHighlight(configuration: configuration)
    }

    private struct HoverHighlight: View {
        let configuration: Configuration
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isHovered ? .primary : .secondary)
                .padding(.horizontal, 8)
                .frame(minWidth: 28, minHeight: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(configuration.isPressed ? 0.14 : isHovered ? 0.07 : 0))
                )
                .contentShape(Rectangle())
                .onHover { isHovered = $0 }
        }
    }
}

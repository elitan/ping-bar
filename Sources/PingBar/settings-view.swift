import SwiftUI
import ServiceManagement

struct SettingsView: View {
    var onClose: () -> Void = {}

    @AppStorage(SettingsKey.showIconMode) private var showIconMode = false
    @AppStorage(SettingsKey.pingInterval) private var pingInterval = AppSettings.defaultPingInterval
    @AppStorage(SettingsKey.internetTarget) private var internetTarget = AppSettings.defaultInternetTarget
    @AppStorage(SettingsKey.dnsHostname) private var dnsHostname = AppSettings.defaultDNSHostname
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var launchError: String?
    @State private var internetTargetDraft = ""
    @State private var dnsHostnameDraft = ""

    private static let intervals: [Double] = [1, 2, 5, 10, 30, 60]

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    Picker("Menu bar shows", selection: $showIconMode) {
                        Text("Latency").tag(false)
                        Text("Wi-Fi icon").tag(true)
                    }
                    .pickerStyle(.segmented)

                    Picker("Measure every", selection: $pingInterval) {
                        ForEach(Self.intervals, id: \.self) { seconds in
                            Text(seconds == 60 ? "1 minute" : seconds == 1 ? "1 second" : "\(Int(seconds)) seconds")
                                .tag(seconds)
                        }
                    }

                    Toggle("Launch at login", isOn: Binding(get: { launchAtLogin }, set: { setLaunchAtLogin($0) }))
                    if let launchError {
                        Text(launchError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    hostField("Internet target", text: $internetTargetDraft, placeholder: AppSettings.defaultInternetTarget)
                    hostField("DNS lookup", text: $dnsHostnameDraft, placeholder: AppSettings.defaultDNSHostname)
                } header: {
                    Text("Targets")
                } footer: {
                    Text("Leave a field empty to use its default. Changing a target clears its history.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)

            HStack {
                Button("Restore Defaults", action: restoreDefaults)
                    .disabled(isDefault)
                Spacer()
                if hasChanges {
                    Text("Unsaved changes")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button("Save", action: saveTargets)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!hasChanges || !isValid)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear(perform: loadDrafts)
    }

    private func hostField(_ title: String, text: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .trailing, spacing: 4) {
            TextField(title, text: text, prompt: Text(placeholder))
                .autocorrectionDisabled()
                .onSubmit { if hasChanges && isValid { saveTargets() } }
            if !AppSettings.isValidHost(text.wrappedValue) {
                Text("Enter a hostname or IP address.")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }

    private var cleanedTarget: String {
        AppSettings.sanitized(internetTargetDraft, fallback: AppSettings.defaultInternetTarget)
    }

    private var cleanedHostname: String {
        AppSettings.sanitized(dnsHostnameDraft, fallback: AppSettings.defaultDNSHostname)
    }

    private var hasChanges: Bool {
        cleanedTarget != internetTarget || cleanedHostname != dnsHostname
    }

    private var isValid: Bool {
        AppSettings.isValidHost(internetTargetDraft) && AppSettings.isValidHost(dnsHostnameDraft)
    }

    private var isDefault: Bool {
        !showIconMode
            && pingInterval == AppSettings.defaultPingInterval
            && cleanedTarget == AppSettings.defaultInternetTarget
            && cleanedHostname == AppSettings.defaultDNSHostname
            && internetTarget == AppSettings.defaultInternetTarget
            && dnsHostname == AppSettings.defaultDNSHostname
    }

    /// Shows defaults as placeholders rather than literal text, so the fields read as "using default".
    private func loadDrafts() {
        internetTargetDraft = internetTarget == AppSettings.defaultInternetTarget ? "" : internetTarget
        dnsHostnameDraft = dnsHostname == AppSettings.defaultDNSHostname ? "" : dnsHostname
    }

    private func saveTargets() {
        internetTarget = cleanedTarget
        dnsHostname = cleanedHostname
        loadDrafts()
        onClose()
    }

    private func restoreDefaults() {
        showIconMode = false
        pingInterval = AppSettings.defaultPingInterval
        internetTarget = AppSettings.defaultInternetTarget
        dnsHostname = AppSettings.defaultDNSHostname
        loadDrafts()
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = enabled
            launchError = nil
        } catch {
            launchError = "Couldn't update login item: \(error.localizedDescription)"
        }
    }
}

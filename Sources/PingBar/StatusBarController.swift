import Cocoa
import SwiftUI

@MainActor
final class StatusBarController: NSObject, NSPopoverDelegate, NSWindowDelegate {
    private enum ColorKey: Equatable {
        case idle
        case failed
        case latency(Int)
    }

    private struct ButtonState: Equatable {
        let iconMode: Bool
        let text: String
        let colorKey: ColorKey
    }

    private static let statusFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    private static let textItemLength: CGFloat = {
        let sample = NSAttributedString(string: "999ms", attributes: [.font: statusFont])
        return ceil(sample.size().width) + 12
    }()

    private let statusItem = NSStatusBar.system.statusItem(withLength: textItemLength)
    private let diagnostics = Diagnostics()
    private let popover = NSPopover()
    private let baseWifiSymbol = NSImage(systemSymbolName: "wifi", accessibilityDescription: "Ping status")?
        .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))

    private var settingsWindow: NSWindow?
    private var lastButtonState: ButtonState?
    private var cachedIconKey: ColorKey?
    private var cachedIconImage: NSImage?

    override init() {
        super.init()

        popover.behavior = .transient
        popover.delegate = self

        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePopover)

        diagnostics.onStatusBarUpdate = { [weak self] in
            self?.updateButton()
        }
        updateButton()
        diagnostics.start()
    }

    private func updateButton() {
        guard let button = statusItem.button else { return }

        let iconMode = diagnostics.settings.showIconMode
        let text = iconMode ? "" : (diagnostics.isRunning ? formatLatency(diagnostics.internet.latest) : "---")
        let colorKey = colorKey(for: diagnostics.internet, isRunning: diagnostics.isRunning)
        let state = ButtonState(iconMode: iconMode, text: text, colorKey: colorKey)
        guard state != lastButtonState else { return }
        lastButtonState = state

        let color = nsColor(for: colorKey)
        let summary = diagnostics.isRunning
            ? "Internet latency \(formatLatency(diagnostics.internet.latest))"
            : "Monitoring stopped"
        button.toolTip = "PingBar — \(summary)"
        button.setAccessibilityLabel("PingBar, \(summary)")
        if iconMode {
            statusItem.length = NSStatusItem.squareLength
            button.attributedTitle = NSAttributedString()
            button.image = tintedWifiSymbol(for: colorKey, color: color)
        } else {
            statusItem.length = Self.textItemLength
            button.image = nil
            button.attributedTitle = NSAttributedString(
                string: text,
                attributes: [
                    .foregroundColor: color,
                    .font: Self.statusFont,
                ]
            )
        }
    }

    private func colorKey(for history: MetricHistory, isRunning: Bool) -> ColorKey {
        guard isRunning, !history.values.isEmpty else { return .idle }
        guard history.latest != nil, let ms = history.smoothed else { return .failed }
        let ratio = min(1.0, max(0.0, ms / 200.0))
        return .latency(Int((ratio * 50).rounded()))
    }

    private func nsColor(for key: ColorKey) -> NSColor {
        switch key {
        case .idle:
            return .secondaryLabelColor
        case .failed:
            return .systemRed
        case .latency(let bucket):
            return latencyGradientColor(Double(bucket) / 50.0 * 200.0)
        }
    }

    /// Menu bar images are normally templated to black/white, so draw a non-template colored copy.
    private func tintedWifiSymbol(for key: ColorKey, color: NSColor) -> NSImage? {
        if cachedIconKey == key, let cachedIconImage {
            return cachedIconImage
        }
        guard let symbol = baseWifiSymbol else { return nil }
        let image = NSImage(size: symbol.size, flipped: false) { rect in
            symbol.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        image.isTemplate = false
        cachedIconKey = key
        cachedIconImage = image
        return image
    }

    @objc private func togglePopover() {
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        guard let button = statusItem.button else { return }

        let controller = NSHostingController(rootView: DiagnosticsView(
            diagnostics: diagnostics,
            onSettings: { [weak self] in self?.showSettings() },
            onQuit: { NSApp.terminate(nil) }
        ))
        controller.sizingOptions = .preferredContentSize
        popover.contentViewController = controller

        // Activating the app lets the transient popover close when the user clicks anywhere else.
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    func popoverWillShow(_ notification: Notification) {
        diagnostics.isPopoverShown = true
    }

    func popoverDidClose(_ notification: Notification) {
        diagnostics.isPopoverShown = false
        popover.contentViewController = nil
    }

    private func showSettings() {
        popover.performClose(nil)

        if let existing = settingsWindow {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let hostingView = NSHostingView(rootView: SettingsView(onClose: { [weak self] in
            self?.settingsWindow?.close()
        }))
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: hostingView.fittingSize),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "PingBar Settings"
        window.contentView = hostingView
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.center()
        settingsWindow = window

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if (notification.object as? NSWindow) === settingsWindow {
            settingsWindow = nil
        }
    }
}

import Cocoa

func formatLatency(_ ms: Double?) -> String {
    guard let ms, ms.isFinite, ms >= 0 else { return "---" }
    if ms >= 999.5 { return String(format: "%.1fs", ms / 1000) }
    return "\(Int(ms.rounded()))ms"
}

/// Gray when empty, red when the last probe failed, otherwise green-to-red over 0–200 ms of smoothed latency.
func latencyColor(_ history: MetricHistory) -> NSColor {
    guard !history.values.isEmpty else { return .secondaryLabelColor }
    guard history.latest != nil, let ms = history.smoothed else { return .systemRed }
    return latencyGradientColor(ms)
}

/// Green-to-red over 0–200 ms, darker in light appearances so it stays legible on light backgrounds.
func latencyGradientColor(_ ms: Double) -> NSColor {
    let hue = (1.0 - min(1.0, max(0.0, ms / 200.0))) * 0.33
    return NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return NSColor(hue: hue, saturation: isDark ? 0.8 : 0.9, brightness: isDark ? 0.9 : 0.7, alpha: 1.0)
    }
}

func signalColor(_ rssi: Int) -> NSColor {
    switch rssi {
    case (-50)...: return .systemGreen
    case (-70)...: return .systemOrange
    default: return .systemRed
    }
}

/// Signal-to-noise margin in dB: 25+ is solid, 15–24 usable, below that unreliable.
func snrColor(_ snr: Int) -> NSColor {
    switch snr {
    case 25...: return .systemGreen
    case 15...: return .systemOrange
    default: return .systemRed
    }
}

func lossColor(_ loss: Double) -> NSColor {
    switch loss {
    case ...0: return .systemGreen
    case ..<5: return .systemOrange
    default: return .systemRed
    }
}

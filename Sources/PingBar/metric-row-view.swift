import SwiftUI

struct MetricRowView: View {
    let title: String
    let detail: String?
    let history: MetricHistory
    let isRunning: Bool

    var body: some View {
        let color = Color(nsColor: latencyColor(history))
        let summary = history.summary

        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                SectionTitle(title)
                Spacer(minLength: 8)
                Text(detail ?? "Unavailable")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(Self.format(history.latest))
                        .font(.system(size: 20, weight: .semibold, design: .rounded))
                        .foregroundColor(color)
                    (Text("jitter ").foregroundColor(.secondary) + Text(Self.format(history.jitter)))
                        .font(.system(size: 10.5))
                }
                .monospacedDigit()
                .frame(width: 76, alignment: .leading)

                SparklineView(values: history.values, color: color)
                    .overlay {
                        if history.values.isEmpty {
                            Text(isRunning ? "Measuring…" : "Stopped")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.tertiary)
                        }
                    }
            }

            HStack(spacing: 10) {
                stat("min", summary?.min)
                stat("avg", summary?.average)
                stat("max", summary?.max)
                Spacer(minLength: 4)
                lossText
            }
            .font(.system(size: 10.5))
            .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private func stat(_ label: String, _ value: Double?) -> Text {
        Text(label + " ").foregroundColor(.secondary) + Text(Self.format(value))
    }

    private static func format(_ ms: Double?) -> String {
        ms == nil ? "—" : formatLatency(ms)
    }

    private var lossText: Text {
        guard !history.values.isEmpty else { return Text("— loss").foregroundColor(.secondary) }
        let loss = history.lossPercentage
        return Text("\(Int(loss.rounded()))%").foregroundColor(Color(nsColor: lossColor(loss)))
            + Text(" loss").foregroundColor(.secondary)
    }
}

/// Small uppercase heading used for popover sections.
struct SectionTitle: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
            .tracking(0.3)
    }
}

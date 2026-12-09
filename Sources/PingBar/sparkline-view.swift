import SwiftUI

/// Draws the last `MetricHistory.capacity` samples right-aligned, so new samples scroll in from the
/// right and the chart never rescales horizontally. The y-axis starts at zero so the fill area is honest.
/// Failed probes (`nil`) break the line and get a red tick on the baseline.
struct SparklineView: View {
    let values: [Double?]
    var color: Color = .accentColor
    var height: CGFloat = 30

    private static let lineStyle = StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
    private static let baselineStyle = StrokeStyle(lineWidth: 1, dash: [2, 3])

    var body: some View {
        let gradient = Gradient(colors: [color.opacity(0.3), color.opacity(0.02)])

        Canvas { context, size in
            let width = size.width, height = size.height
            guard width > 0, height > 0 else { return }

            let bottom = height - 0.5
            var baseline = Path()
            baseline.move(to: CGPoint(x: 0, y: bottom))
            baseline.addLine(to: CGPoint(x: width, y: bottom))
            context.stroke(baseline, with: .color(.secondary.opacity(0.4)), style: Self.baselineStyle)

            var peak = 0.0
            for case let value? in values where value > peak { peak = value }
            let top = max(peak * 1.15, 5)
            let plotHeight = height - 4
            // Leave room on the right for the endpoint halo.
            let stepX = (width - 4) / CGFloat(MetricHistory.capacity - 1)
            let offset = MetricHistory.capacity - values.count

            var line = Path(), area = Path(), dots = Path(), drops = Path()
            var runStart: CGPoint?
            var previous: CGPoint?

            for index in values.indices {
                let x = CGFloat(offset + index) * stepX
                guard let value = values[index] else {
                    if let start = runStart, let end = previous {
                        Self.closeRun(&area, &dots, start: start, end: end, bottom: bottom)
                    }
                    runStart = nil
                    previous = nil
                    drops.addRect(CGRect(x: x - 0.75, y: height - 5, width: 1.5, height: 5))
                    continue
                }
                let point = CGPoint(x: x, y: bottom - CGFloat(value / top) * plotHeight)
                if runStart == nil {
                    runStart = point
                    line.move(to: point)
                    area.move(to: CGPoint(x: x, y: bottom))
                } else {
                    line.addLine(to: point)
                }
                area.addLine(to: point)
                previous = point
            }
            if let start = runStart, let end = previous {
                Self.closeRun(&area, &dots, start: start, end: end, bottom: bottom)
            }

            context.fill(area, with: .linearGradient(gradient, startPoint: .zero, endPoint: CGPoint(x: 0, y: height)))
            context.stroke(line, with: .color(color), style: Self.lineStyle)
            context.fill(dots, with: .color(color))
            context.fill(drops, with: .color(.red.opacity(0.85)))

            // `previous` is only set here when the latest sample succeeded.
            if let end = previous {
                context.fill(Path(ellipseIn: CGRect(x: end.x - 4, y: end.y - 4, width: 8, height: 8)), with: .color(color.opacity(0.25)))
                context.fill(Path(ellipseIn: CGRect(x: end.x - 2.25, y: end.y - 2.25, width: 4.5, height: 4.5)), with: .color(color))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }

    /// Closes the fill under a contiguous run of samples; a lone sample has no line, so it gets a dot.
    private static func closeRun(_ area: inout Path, _ dots: inout Path, start: CGPoint, end: CGPoint, bottom: CGFloat) {
        area.addLine(to: CGPoint(x: end.x, y: bottom))
        area.closeSubpath()
        if start == end {
            dots.addEllipse(in: CGRect(x: end.x - 1.25, y: end.y - 1.25, width: 2.5, height: 2.5))
        }
    }
}

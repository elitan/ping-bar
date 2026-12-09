/// The last 60 samples of one metric; nil samples are failed probes.
struct MetricHistory: Equatable, Sendable {
    static let capacity = 60

    private(set) var values: [Double?] = []

    mutating func add(_ value: Double?) {
        let sanitized = value.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        if values.isEmpty {
            values.reserveCapacity(Self.capacity + 1)
        }
        values.append(sanitized)
        if values.count > Self.capacity {
            values.removeFirst()
        }
    }

    var latest: Double? { values.last ?? nil }

    var lossPercentage: Double {
        guard !values.isEmpty else { return 0 }
        var failed = 0
        for sample in values where sample == nil {
            failed += 1
        }
        return Double(failed) / Double(values.count) * 100
    }

    struct Summary: Equatable, Sendable {
        let min: Double
        let average: Double
        let max: Double
    }

    /// Min, mean and max of the successful samples, computed in one pass.
    var summary: Summary? {
        var low = Double.infinity, high = -Double.infinity, total = 0.0, count = 0
        for case let sample? in values {
            low = Swift.min(low, sample)
            high = Swift.max(high, sample)
            total += sample
            count += 1
        }
        return count > 0 ? Summary(min: low, average: total / Double(count), max: high) : nil
    }

    /// Mean difference between consecutive successful samples (RFC 3550-style jitter).
    var jitter: Double? {
        guard values.count >= 2 else { return nil }
        var total = 0.0
        var pairs = 0
        for index in 1..<values.count {
            if let previous = values[index - 1], let current = values[index] {
                total += abs(current - previous)
                pairs += 1
            }
        }
        return pairs > 0 ? total / Double(pairs) : nil
    }

    /// Exponentially weighted average of the last 10 samples, so colors don't flicker on single spikes.
    var smoothed: Double? {
        let alpha = 0.2
        var average: Double?
        for sample in values.suffix(10) {
            guard let sample else { continue }
            average = average.map { alpha * sample + (1 - alpha) * $0 } ?? sample
        }
        return average
    }
}

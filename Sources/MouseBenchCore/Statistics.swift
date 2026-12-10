import Foundation

/// Hyndman–Fan 第 7 型：h = (n − 1) · p，在相邻样本之间线性插值。
/// 与 Excel 的 PERCENTILE、R 的默认 quantile(type = 7) 相同。p 取 0...1。
public enum Percentile {
    public static func type7(_ sortedAscending: [Double], p: Double) -> Double {
        precondition(!sortedAscending.isEmpty, "percentile requires values")
        if sortedAscending.count == 1 { return sortedAscending[0] }
        let clamped = min(1, max(0, p))
        let h = Double(sortedAscending.count - 1) * clamped
        let lower = Int(h.rounded(.down))
        let upper = min(sortedAscending.count - 1, lower + 1)
        let weight = h - Double(lower)
        return sortedAscending[lower] * (1 - weight) + sortedAscending[upper] * weight
    }
}

public struct Distribution: Equatable, Sendable {
    public var count: Int
    public var minimum: Double
    public var maximum: Double
    public var mean: Double
    public var median: Double
    /// 样本标准差，除以 n − 1。不足两笔时为 0。
    public var standardDeviation: Double
    public var range: Double
    public var p1: Double
    public var p99: Double
    public var p999: Double
}

public enum DistributionMath {
    public static func summarize(_ values: [Double]) -> Distribution? {
        let finite = values.filter { $0.isFinite }
        guard !finite.isEmpty else { return nil }
        let sorted = finite.sorted()
        let count = sorted.count
        let sum = sorted.reduce(0, +)
        let mean = sum / Double(count)
        let standardDeviation: Double
        if count >= 2 {
            let square = sorted.reduce(0) { partial, value in
                let delta = value - mean
                return partial + delta * delta
            }
            standardDeviation = (square / Double(count - 1)).squareRoot()
        } else {
            standardDeviation = 0
        }
        return Distribution(
            count: count,
            minimum: sorted[0],
            maximum: sorted[count - 1],
            mean: mean,
            median: Percentile.type7(sorted, p: 0.5),
            standardDeviation: standardDeviation,
            range: sorted[count - 1] - sorted[0],
            p1: Percentile.type7(sorted, p: 0.01),
            p99: Percentile.type7(sorted, p: 0.99),
            p999: Percentile.type7(sorted, p: 0.999)
        )
    }
}

public enum NominalRate {
    public static let standards: [Double] = [125, 250, 500, 1000, 2000, 4000, 8000]

    /// 用户填了标称回报率就用它。否则取间隔里较快的一段（第 15 百分位），就近归到标准档。
    public static func resolve(userHz: Double?, intervalsMs: [Double]) -> (hertz: Double, periodMs: Double, fromUser: Bool) {
        if let userHz, userHz > 0 {
            return (userHz, 1000 / userHz, true)
        }
        let positive = intervalsMs.filter { $0 > 0.000_001 }.sorted()
        guard !positive.isEmpty else { return (1000, 1, false) }
        let fast = Percentile.type7(positive, p: 0.15)
        let hertz = standards.min { abs(1000 / $0 - fast) < abs(1000 / $1 - fast) } ?? 1000
        return (hertz, 1000 / hertz, false)
    }

    public static func bin(forHertz hertz: Double) -> Double {
        standards.min { abs($0 - hertz) < abs($1 - hertz) } ?? hertz
    }
}

public struct PlotPoint: Equatable, Sendable {
    public var timeMs: Double
    public var value: Double
    public init(timeMs: Double, value: Double) {
        self.timeMs = timeMs
        self.value = value
    }
}

public enum SeriesKind: String, Equatable, Sendable, CaseIterable {
    case x = "X"
    case y = "Y"
    case xy = "XY"
    case interval = "间隔"
    case frequency = "频率"
    case speed = "速度"
}

public enum SeriesBuilder {
    public static func points(reports: [HIDReport], kind: SeriesKind) -> [PlotPoint] {
        guard let first = reports.first else { return [] }
        let origin = first.timeNs
        var output: [PlotPoint] = []
        output.reserveCapacity(reports.count)
        for index in reports.indices {
            let report = reports[index]
            let time = ReportClock.milliseconds(report.timeNs, originNs: origin)
            switch kind {
            case .x:
                output.append(PlotPoint(timeMs: time, value: Double(report.dx)))
            case .y:
                output.append(PlotPoint(timeMs: time, value: Double(report.dy)))
            case .xy:
                output.append(PlotPoint(timeMs: time, value: hypot(Double(report.dx), Double(report.dy))))
            case .interval, .frequency, .speed:
                guard index > 0 else { continue }
                let intervalMs = Double(report.timeNs - reports[index - 1].timeNs) / 1_000_000
                switch kind {
                case .interval:
                    output.append(PlotPoint(timeMs: time, value: intervalMs))
                case .frequency:
                    output.append(PlotPoint(timeMs: time, value: intervalMs > 0 ? 1000 / intervalMs : 0))
                case .speed:
                    let seconds = intervalMs / 1000
                    let speed = seconds > 0 ? hypot(Double(report.dx), Double(report.dy)) / seconds : 0
                    output.append(PlotPoint(timeMs: time, value: speed))
                default:
                    break
                }
            }
        }
        return output
    }

    public static func trajectory(reports: [HIDReport]) -> [(x: Double, y: Double)] {
        var x = 0.0
        var y = 0.0
        return reports.map { report in
            x += Double(report.dx)
            y += Double(report.dy)
            return (x, y)
        }
    }

    public static func intervals(reports: [HIDReport], skipping indices: Set<Int> = []) -> [Double] {
        guard reports.count >= 2 else { return [] }
        var values: [Double] = []
        for index in 1..<reports.count where !indices.contains(index) {
            values.append(Double(reports[index].timeNs - reports[index - 1].timeNs) / 1_000_000)
        }
        return values
    }

    public static func inRange(_ points: [PlotPoint], _ range: ClosedRange<Double>?) -> [Double] {
        guard let range else { return points.map(\.value) }
        return points.filter { range.contains($0.timeMs) }.map(\.value)
    }
}

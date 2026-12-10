import Foundation

public enum DiagnosisLabel: String, Equatable, Sendable, CaseIterable {
    case longGapLargeMove = "长间隔后大位移"
    case shortGapElevatedMove = "短间隔后位移抬高"
    case late = "迟到"
    case batchArrival = "批量到达"
    case slowPause = "慢速停顿"
}

public struct DiagnosisEvent: Equatable, Sendable {
    public var index: Int
    public var timeNs: Int64
    public var label: DiagnosisLabel
    public var intervalMs: Double
    public var dx: Int32
    public var dy: Int32

    public init(index: Int, timeNs: Int64, label: DiagnosisLabel, intervalMs: Double, dx: Int32, dy: Int32) {
        self.index = index
        self.timeNs = timeNs
        self.label = label
        self.intervalMs = intervalMs
        self.dx = dx
        self.dy = dy
    }
}

public struct Diagnosis: Equatable, Sendable {
    public var hertz: Double
    public var periodMs: Double
    public var fromUser: Bool
    public var events: [DiagnosisEvent]
    /// 批量到达里接近 0 的主机间隔。这些下标不进入间隔统计，长间隔本身仍保留。
    public var batchNearZeroIndices: Set<Int>
}

public enum Analyzer {
    /// 主机把一批报告几乎同时递上来时，间隔小于这个值算「接近 0」。
    public static let batchNearZeroMs = 0.02

    public static func diagnose(reports: [HIDReport], userHz: Double?) -> Diagnosis {
        let rawIntervals = SeriesBuilder.intervals(reports: reports)
        let nominal = NominalRate.resolve(userHz: userHz, intervalsMs: rawIntervals)
        var events: [DiagnosisEvent] = []
        var batchIndices = Set<Int>()
        var claimed = Set<Int>()
        guard reports.count >= 2 else {
            return Diagnosis(hertz: nominal.hertz, periodMs: nominal.periodMs, fromUser: nominal.fromUser, events: [], batchNearZeroIndices: [])
        }

        for index in 1..<reports.count {
            guard moving(reports, index) else { continue }
            let gap = intervalMs(reports, index)
            if isSlowPause(reports, index, gap: gap, periodMs: nominal.periodMs) {
                events.append(make(reports, index, .slowPause, gap))
                continue
            }
            if let large = longGapLargeMove(reports, index, gap: gap, periodMs: nominal.periodMs), !claimed.contains(large.index) {
                events.append(large)
                claimed.insert(large.index)
                continue
            }
            if let burst = batchLength(reports, index, gap: gap, periodMs: nominal.periodMs) {
                events.append(make(reports, index, .batchArrival, gap))
                for offset in 1...burst {
                    batchIndices.insert(index + offset)
                }
                continue
            }
            if isLate(reports, index, gap: gap, periodMs: nominal.periodMs) {
                events.append(make(reports, index, .late, gap))
            }
        }

        for index in 1..<reports.count {
            guard moving(reports, index) else { continue }
            if let elevated = shortGapElevated(reports, index) {
                events.append(elevated)
            }
        }

        events.sort { lhs, rhs in
            if lhs.timeNs == rhs.timeNs { return lhs.label.rawValue < rhs.label.rawValue }
            return lhs.timeNs < rhs.timeNs
        }
        return Diagnosis(
            hertz: nominal.hertz,
            periodMs: nominal.periodMs,
            fromUser: nominal.fromUser,
            events: events,
            batchNearZeroIndices: batchIndices
        )
    }

    private static func make(_ reports: [HIDReport], _ index: Int, _ label: DiagnosisLabel, _ gap: Double) -> DiagnosisEvent {
        DiagnosisEvent(index: index, timeNs: reports[index].timeNs, label: label, intervalMs: gap, dx: reports[index].dx, dy: reports[index].dy)
    }

    private static func intervalMs(_ reports: [HIDReport], _ index: Int) -> Double {
        Double(reports[index].timeNs - reports[index - 1].timeNs) / 1_000_000
    }

    private static func moving(_ reports: [HIDReport], _ index: Int) -> Bool {
        if reports[index].magnitude >= 1 || reports[index - 1].magnitude >= 1 { return true }
        if index + 1 < reports.count && reports[index + 1].magnitude >= 1 { return true }
        return false
    }

    private static func component(_ report: HIDReport, axisX: Bool) -> Int {
        axisX ? Int(report.dx) : Int(report.dy)
    }

    private static func sign(of value: Int) -> Int {
        value > 0 ? 1 : (value < 0 ? -1 : 0)
    }

    private static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        return Percentile.type7(values.sorted(), p: 0.5)
    }

    /// 事件之前、同轴同向的单笔幅度中位数。
    private static func nearbyMedian(_ reports: [HIDReport], before index: Int, axisX: Bool, sign expected: Int) -> Double {
        var values: [Double] = []
        var cursor = index - 1
        while cursor >= 0 && values.count < 24 {
            let value = component(reports[cursor], axisX: axisX)
            if sign(of: value) == expected {
                values.append(Double(abs(value)))
            }
            cursor -= 1
        }
        if values.count >= 3 { return median(values) }
        values.removeAll(keepingCapacity: true)
        cursor = index - 1
        while cursor >= 0 && values.count < 24 {
            let value = component(reports[cursor], axisX: axisX)
            if value != 0 { values.append(Double(abs(value))) }
            cursor -= 1
        }
        return values.isEmpty ? 0 : median(values)
    }

    private static func directionAgrees(_ reports: [HIDReport], _ index: Int, axisX: Bool, sign expected: Int) -> Bool {
        var cursor = index - 1
        var previous: Int?
        while cursor >= 0 {
            let value = component(reports[cursor], axisX: axisX)
            if value != 0 {
                previous = sign(of: value)
                break
            }
            cursor -= 1
        }
        guard previous == expected else { return false }
        if index + 1 < reports.count {
            let next = component(reports[index + 1], axisX: axisX)
            if next != 0 && sign(of: next) != expected { return false }
        }
        return true
    }

    private static func longGapLargeMove(_ reports: [HIDReport], _ index: Int, gap: Double, periodMs: Double) -> DiagnosisEvent? {
        guard gap >= 1.5 * periodMs, gap >= 1.5 else { return nil }
        let openedAt = reports[index - 1].timeNs
        var cursor = index
        while cursor < reports.count {
            let elapsed = Double(reports[cursor].timeNs - openedAt) / 1_000_000
            if elapsed > 8 { break }
            if elapsed >= 0.8 {
                let dx = Int(reports[cursor].dx)
                let dy = Int(reports[cursor].dy)
                let axisX = abs(dx) >= abs(dy)
                let value = axisX ? dx : dy
                let expected = sign(of: value)
                if expected != 0 && directionAgrees(reports, cursor, axisX: axisX, sign: expected) {
                    let baseline = nearbyMedian(reports, before: cursor, axisX: axisX, sign: expected)
                    if baseline > 0 && Double(abs(value)) >= 6 * baseline {
                        return DiagnosisEvent(
                            index: cursor,
                            timeNs: reports[cursor].timeNs,
                            label: .longGapLargeMove,
                            intervalMs: gap,
                            dx: reports[cursor].dx,
                            dy: reports[cursor].dy
                        )
                    }
                }
            }
            cursor += 1
        }
        return nil
    }

    private static func shortGapElevated(_ reports: [HIDReport], _ index: Int) -> DiagnosisEvent? {
        let gap = intervalMs(reports, index)
        guard gap >= 0.37, gap <= 0.60 else { return nil }
        let last = min(reports.count - 1, index + 2)
        for cursor in index...last {
            let dx = Int(reports[cursor].dx)
            let dy = Int(reports[cursor].dy)
            let axisX = abs(dx) >= abs(dy)
            let value = axisX ? dx : dy
            let expected = sign(of: value)
            if expected == 0 { continue }
            let baseline = nearbyMedian(reports, before: cursor, axisX: axisX, sign: expected)
            if baseline <= 0 { continue }
            let ratio = Double(abs(value)) / baseline
            // 约 3 倍：锁住 22 / 7。6 倍及以上留给「长间隔后大位移」。
            if ratio >= 2.4 && ratio < 6 {
                return DiagnosisEvent(
                    index: cursor,
                    timeNs: reports[cursor].timeNs,
                    label: .shortGapElevatedMove,
                    intervalMs: gap,
                    dx: reports[cursor].dx,
                    dy: reports[cursor].dy
                )
            }
        }
        return nil
    }

    private static func isSlowPause(_ reports: [HIDReport], _ index: Int, gap: Double, periodMs: Double) -> Bool {
        guard gap >= 1.5 * periodMs || gap >= 1.5 else { return false }
        guard reports[index - 1].magnitude <= 1, reports[index].magnitude <= 1 else { return false }
        let openedAt = reports[index - 1].timeNs
        var cursor = index
        while cursor < reports.count {
            let elapsed = Double(reports[cursor].timeNs - openedAt) / 1_000_000
            if elapsed > 8 { break }
            if reports[cursor].magnitude > 1 { return false }
            cursor += 1
        }
        return true
    }

    private static func batchLength(_ reports: [HIDReport], _ index: Int, gap: Double, periodMs: Double) -> Int? {
        guard gap >= 1.5 * periodMs || gap >= 1.5 else { return nil }
        var count = 0
        var cursor = index + 1
        while cursor < reports.count && intervalMs(reports, cursor) < batchNearZeroMs {
            count += 1
            cursor += 1
        }
        return count >= 2 ? count : nil
    }

    private static func isLate(_ reports: [HIDReport], _ index: Int, gap: Double, periodMs: Double) -> Bool {
        guard gap > 1.5 * periodMs else { return false }
        let extra = gap - periodMs
        guard extra > 0 else { return false }
        let baseline = recentMagnitude(reports, index)
        guard displacementNearNormal(reports[index], baseline: baseline) else { return false }
        var saved = 0.0
        var steps = 1
        while index + steps < reports.count && steps <= 8 {
            let follow = intervalMs(reports, index + steps)
            if follow < batchNearZeroMs { return false }
            if !displacementNearNormal(reports[index + steps], baseline: baseline) { return false }
            if follow < periodMs {
                saved += periodMs - follow
            }
            if saved >= 0.5 * extra { return true }
            steps += 1
        }
        return false
    }

    private static func recentMagnitude(_ reports: [HIDReport], _ index: Int) -> Double {
        var values: [Double] = []
        var cursor = index - 1
        while cursor >= 0 && values.count < 24 {
            let magnitude = reports[cursor].magnitude
            if magnitude > 1 { values.append(Double(magnitude)) }
            cursor -= 1
        }
        if values.count >= 3 { return median(values) }
        return values.isEmpty ? 1 : median(values)
    }

    private static func displacementNearNormal(_ report: HIDReport, baseline: Double) -> Bool {
        let magnitude = Double(report.magnitude)
        if magnitude == 0 { return true }
        return magnitude <= max(2, 2 * baseline)
    }
}

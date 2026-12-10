import Foundation

public struct RatePoint: Equatable, Sendable {
    public var timeMs: Double
    public var hertz: Double
    public init(timeMs: Double, hertz: Double) {
        self.timeMs = timeMs
        self.hertz = hertz
    }
}

public struct RateWindow: Equatable, Sendable {
    public var currentHertz: Double
    public var emptyRatio: Double
    public var peakHertz: Double
    public var peakBinHertz: Double
    public var curve: [RatePoint]
    public var reportCount: Int
    public var emptyCount: Int
}

public enum RateMath {
    public static func snapshot(reports: [HIDReport], nowNs: Int64? = nil) -> RateWindow {
        guard let last = reports.last else {
            return RateWindow(currentHertz: 0, emptyRatio: 0, peakHertz: 0, peakBinHertz: 0, curve: [], reportCount: 0, emptyCount: 0)
        }
        let end = nowNs ?? last.timeNs
        let recent = reports.filter { $0.timeNs >= end - 1_000_000_000 && $0.timeNs <= end }
        let current = spanHertz(recent)
        let window = reports.filter { $0.timeNs >= end - 3_000_000_000 && $0.timeNs <= end }
        let empty = window.filter(\.isZeroDisplacement).count
        let ratio = window.isEmpty ? 0 : Double(empty) / Double(window.count)
        let peak = peakInstantaneous(window)
        return RateWindow(
            currentHertz: current,
            emptyRatio: ratio,
            peakHertz: peak,
            peakBinHertz: peak > 0 ? NominalRate.bin(forHertz: peak) : 0,
            curve: curve(window),
            reportCount: window.count,
            emptyCount: empty
        )
    }

    /// 用窗口里首尾时间去除以笔数，避免短记录被「除以整整 1 秒」压低。
    private static func spanHertz(_ reports: [HIDReport]) -> Double {
        guard reports.count >= 2 else { return 0 }
        let seconds = Double(reports[reports.count - 1].timeNs - reports[0].timeNs) / 1_000_000_000
        guard seconds > 0 else { return 0 }
        return Double(reports.count - 1) / seconds
    }

    private static func peakInstantaneous(_ reports: [HIDReport]) -> Double {
        var peak = 0.0
        for index in 1..<reports.count {
            let intervalMs = Double(reports[index].timeNs - reports[index - 1].timeNs) / 1_000_000
            guard intervalMs >= Analyzer.batchNearZeroMs else { continue }
            peak = max(peak, 1000 / intervalMs)
        }
        return peak
    }

    private static func curve(_ reports: [HIDReport]) -> [RatePoint] {
        guard let first = reports.first, let last = reports.last else { return [] }
        let origin = first.timeNs
        let start = last.timeNs - 3_000_000_000
        var points: [RatePoint] = []
        let bucketNs: Int64 = 100_000_000
        var bucketStart = start
        while bucketStart < last.timeNs {
            let bucketEnd = bucketStart + bucketNs
            let slice = reports.filter { $0.timeNs >= bucketStart && $0.timeNs < bucketEnd }
            if slice.count >= 2 {
                let hertz = spanHertz(slice)
                points.append(RatePoint(timeMs: ReportClock.milliseconds(bucketEnd, originNs: origin), hertz: hertz))
            }
            bucketStart = bucketEnd
        }
        if points.isEmpty, reports.count >= 2 {
            points.append(RatePoint(timeMs: ReportClock.milliseconds(last.timeNs, originNs: origin), hertz: spanHertz(reports)))
        }
        return points
    }
}

public struct CPIPass: Equatable, Sendable {
    public var index: Int
    public var counts: Double
    public var countsPerCentimeter: Double
    public var dpi: Double
    public var deviation: Double?
}

public enum CPIMath {
    public static func passes(reports: [HIDReport], distanceCentimeters: Double, nominalDPI: Double?) -> [CPIPass] {
        guard distanceCentimeters > 0 else { return [] }
        var results: [CPIPass] = []
        var active = false
        var counts = 0.0
        for report in reports {
            if report.buttonDown(0) {
                active = true
                counts += hypot(Double(report.dx), Double(report.dy))
            } else if active {
                if counts >= 1 {
                    results.append(make(results.count + 1, counts, distanceCentimeters, nominalDPI))
                }
                active = false
                counts = 0
            }
        }
        if active && counts >= 1 {
            results.append(make(results.count + 1, counts, distanceCentimeters, nominalDPI))
        }
        return results
    }

    private static func make(_ index: Int, _ counts: Double, _ centimeters: Double, _ nominal: Double?) -> CPIPass {
        let perCm = counts / centimeters
        let dpi = perCm * 2.54
        let deviation = (nominal != nil && nominal! > 0) ? (dpi - nominal!) / nominal! : nil
        return CPIPass(index: index, counts: counts, countsPerCentimeter: perCm, dpi: dpi, deviation: deviation)
    }
}

public struct SweepResult: Equatable, Sendable {
    public var strokeCount: Int
    public var meanDeviationDegrees: Double
    public var rightMeanDegrees: Double?
    public var leftMeanDegrees: Double?
    public var leftRightDifference: Double?
    public var spreadDegrees: Double
}

public enum AngleMath {
    public static func sweep(reports: [HIDReport]) -> SweepResult {
        var strokes: [(dx: Double, dy: Double)] = []
        var dx = 0.0
        var dy = 0.0
        var previous: Int64?
        func flush() {
            if abs(dx) >= 40 && abs(dx) > 2 * abs(dy) {
                strokes.append((dx, dy))
            }
            dx = 0
            dy = 0
        }
        for report in reports {
            if let previous, Double(report.timeNs - previous) / 1_000_000 > 15 {
                flush()
            }
            if dx != 0 && report.dx != 0 && sign(dx) != sign(Double(report.dx)) && abs(dx) >= 20 {
                flush()
            }
            dx += Double(report.dx)
            dy += Double(report.dy)
            previous = report.timeNs
        }
        flush()
        return summarize(strokes)
    }

    private static func sign(_ value: Double) -> Int {
        value > 0 ? 1 : (value < 0 ? -1 : 0)
    }

    /// 偏离该笔前进方向的水平轴，单位度。向右接近 0；向左先折回 ±180 再得到小角度。
    static func deviationDegrees(dx: Double, dy: Double) -> Double {
        let raw = atan2(dy, dx) * 180 / .pi
        if dx >= 0 { return raw }
        return raw > 0 ? raw - 180 : raw + 180
    }

    private static func summarize(_ strokes: [(dx: Double, dy: Double)]) -> SweepResult {
        let deviations = strokes.map { deviationDegrees(dx: $0.dx, dy: $0.dy) }
        let mean = deviations.isEmpty ? 0 : deviations.reduce(0, +) / Double(deviations.count)
        let rights = strokes.filter { $0.dx > 0 }.map { deviationDegrees(dx: $0.dx, dy: $0.dy) }
        let lefts = strokes.filter { $0.dx < 0 }.map { deviationDegrees(dx: $0.dx, dy: $0.dy) }
        let rightMean = rights.isEmpty ? nil : rights.reduce(0, +) / Double(rights.count)
        let leftMean = lefts.isEmpty ? nil : lefts.reduce(0, +) / Double(lefts.count)
        let difference: Double?
        if let leftMean, let rightMean { difference = leftMean - rightMean } else { difference = nil }
        let spread: Double
        if deviations.count >= 2, let summary = DistributionMath.summarize(deviations) {
            spread = summary.standardDeviation
        } else {
            spread = 0
        }
        return SweepResult(
            strokeCount: strokes.count,
            meanDeviationDegrees: mean,
            rightMeanDegrees: rightMean,
            leftMeanDegrees: leftMean,
            leftRightDifference: difference,
            spreadDegrees: spread
        )
    }
}

public struct ButtonSummary: Equatable, Sendable {
    public var name: String
    public var presses: Int
    public var releases: Int
    public var durationsMs: [Double]
    public var chatterCount: Int
}

public struct WheelSummary: Equatable, Sendable {
    public var signedNotches: Int
    public var absoluteNotches: Int
    public var bounceCount: Int
}

public enum ButtonMath {
    public static let names = ["左键", "右键", "中键", "后退", "前进"]

    public static func buttons(reports: [HIDReport], chatterThresholdMs: Double) -> [ButtonSummary] {
        (0..<5).map { bit in
            var presses = 0
            var releases = 0
            var durations: [Double] = []
            var downAt: Int64?
            var lastPress: Int64?
            var chatter = 0
            var wasDown = false
            for report in reports {
                let down = report.buttonDown(bit)
                if down && !wasDown {
                    presses += 1
                    downAt = report.timeNs
                    if let lastPress {
                        let gap = Double(report.timeNs - lastPress) / 1_000_000
                        if gap < chatterThresholdMs { chatter += 1 }
                    }
                    lastPress = report.timeNs
                } else if !down && wasDown {
                    releases += 1
                    if let downAt {
                        durations.append(Double(report.timeNs - downAt) / 1_000_000)
                    }
                    downAt = nil
                }
                wasDown = down
            }
            return ButtonSummary(name: names[bit], presses: presses, releases: releases, durationsMs: durations, chatterCount: chatter)
        }
    }

    /// 方向在不超过 3 格的短距离里反过来，记一次回跳。
    public static func wheel(reports: [HIDReport], shortRunNotches: Int = 3) -> WheelSummary {
        var signed = 0
        var absolute = 0
        var bounce = 0
        var runSign = 0
        var runNotches = 0
        for report in reports where report.wheel != 0 {
            let notches = Int(report.wheel)
            signed += notches
            absolute += abs(notches)
            let current = notches > 0 ? 1 : -1
            if runSign == 0 {
                runSign = current
                runNotches = abs(notches)
            } else if current == runSign {
                runNotches += abs(notches)
            } else {
                if runNotches <= shortRunNotches { bounce += 1 }
                runSign = current
                runNotches = abs(notches)
            }
        }
        return WheelSummary(signedNotches: signed, absoluteNotches: absolute, bounceCount: bounce)
    }
}

public struct DualResult: Equatable, Sendable {
    public var referencePath: Double
    public var targetPath: Double
    public var pathRatio: Double?
    public var suggestedTargetDPI: Double?
}

public enum DualMath {
    public static func pathLength(_ reports: [HIDReport]) -> Double {
        reports.reduce(0) { $0 + hypot(Double($1.dx), Double($1.dy)) }
    }

    /// 同一段物理距离上，把目标鼠的计数调到和参考鼠一样：建议 DPI = 目标当前 DPI × 参考路径 / 目标路径。
    public static func compare(reference: [HIDReport], target: [HIDReport], targetNominalDPI: Double?) -> DualResult {
        let referencePath = pathLength(reference)
        let targetPath = pathLength(target)
        let ratio = referencePath > 0 ? targetPath / referencePath : nil
        let suggested: Double?
        if let targetNominalDPI, targetNominalDPI > 0, targetPath > 0 {
            suggested = targetNominalDPI * referencePath / targetPath
        } else {
            suggested = nil
        }
        return DualResult(referencePath: referencePath, targetPath: targetPath, pathRatio: ratio, suggestedTargetDPI: suggested)
    }

    public static func shifted(_ reports: [HIDReport], offsetMs: Double) -> [HIDReport] {
        let delta = Int64((offsetMs * 1_000_000).rounded())
        return reports.map { report in
            var copy = report
            copy.timeNs += delta
            return copy
        }
    }
}

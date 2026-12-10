import Foundation
import MouseBenchCore

struct Check {
    static var failures = 0

    static func ok(_ condition: Bool, _ message: String, file: StaticString = #file, line: UInt = #line) {
        if !condition {
            failures += 1
            print("FAIL \(file):\(line) \(message)")
        }
    }

    static func eq<T: Equatable>(_ actual: T, _ expected: T, _ message: String = "", file: StaticString = #file, line: UInt = #line) {
        if actual != expected {
            failures += 1
            print("FAIL \(file):\(line) \(actual) != \(expected) \(message)")
        }
    }

    static func near(_ actual: Double, _ expected: Double, _ accuracy: Double, file: StaticString = #file, line: UInt = #line) {
        if abs(actual - expected) > accuracy {
            failures += 1
            print("FAIL \(file):\(line) \(actual) != \(expected) ± \(accuracy)")
        }
    }
}

func sequence(_ steps: [(Int64, Int32)]) -> [HIDReport] {
    var time: Int64 = 0
    var reports: [HIDReport] = []
    for (offset, step) in steps.enumerated() {
        if offset > 0 { time += step.0 }
        reports.append(HIDReport(timeNs: time, dx: step.1, dy: 0, deviceName: "fixture", deviceKey: "fixture"))
    }
    return reports
}

func testPercentileType7IsLocked() {
    let values = [1.0, 2, 3, 4, 5, 6, 7, 8, 9, 10]
    Check.eq(Percentile.type7(values, p: 0), 1)
    Check.eq(Percentile.type7(values, p: 1), 10)
    Check.eq(Percentile.type7(values, p: 0.5), 5.5)
    Check.near(Percentile.type7(values, p: 0.01), 1.09, 1e-12)
    Check.near(Percentile.type7(values, p: 0.99), 9.91, 1e-12)
    Check.near(Percentile.type7(values, p: 0.999), 9.991, 1e-12)
    let summary = DistributionMath.summarize([2, 4, 4, 4, 5, 5, 7, 9])!
    Check.eq(summary.minimum, 2)
    Check.eq(summary.maximum, 9)
    Check.eq(summary.mean, 5)
    Check.eq(summary.range, 7)
    Check.eq(summary.median, 4.5)
    Check.near(summary.standardDeviation, (32.0 / 7.0).squareRoot(), 1e-12)
    Check.near(summary.p99, Percentile.type7([2, 4, 4, 4, 5, 5, 7, 9], p: 0.99), 1e-12)
}

func testLongGapThenLargeMoveLockPoint() {
    let reports = sequence([
        (125_000, 13), (125_000, 13), (125_000, 13), (125_000, 13),
        (125_000, 13), (125_000, 13), (125_000, 13), (125_000, 13),
        (7_397_500, 701),
        (125_000, 13),
    ])
    let diagnosis = Analyzer.diagnose(reports: reports, userHz: 8000)
    let hits = diagnosis.events.filter { $0.label == .longGapLargeMove }
    Check.eq(hits.count, 1)
    Check.eq(hits[0].dx, 701)
    Check.eq(hits[0].dy, 0)
    Check.near(hits[0].intervalMs, Double(7_397_500) / 1_000_000, 1e-9)
    Check.ok(!diagnosis.events.contains { $0.dx == 701 && $0.label != .longGapLargeMove }, "701 只能是长间隔后大位移")
}

func testShortGapElevatedMoveIsNotTheLargeMoveClass() {
    let reports = sequence([
        (125_000, -7), (125_000, -7), (125_000, -7), (125_000, -7),
        (125_000, -7), (125_000, -7), (125_000, -7), (125_000, -7),
        (524_000, -22),
        (125_000, -7),
    ])
    let diagnosis = Analyzer.diagnose(reports: reports, userHz: 8000)
    let hits = diagnosis.events.filter { $0.label == .shortGapElevatedMove }
    Check.eq(hits.count, 1)
    Check.eq(hits[0].dx, -22)
    Check.near(hits[0].intervalMs, 0.524, 1e-9)
    Check.ok(!diagnosis.events.contains { $0.label == .longGapLargeMove }, "短间隔抬高不能标成第 1 类")
    Check.ok(!diagnosis.events.contains { $0.dx == -22 && $0.label != .shortGapElevatedMove }, "-22 只能是短间隔后位移抬高")
}

func testLateCatchesUpWithoutBeingCalledLost() {
    let reports = sequence([
        (125_000, 13), (125_000, 13), (125_000, 13), (125_000, 13),
        (125_000, 13), (125_000, 13), (125_000, 13), (125_000, 13),
        (500_000, 13),
        (60_000, 13), (60_000, 13), (60_000, 13),
    ])
    let diagnosis = Analyzer.diagnose(reports: reports, userHz: 8000)
    let hits = diagnosis.events.filter { $0.label == .late }
    Check.eq(hits.count, 1)
    Check.near(hits[0].intervalMs, 0.5, 1e-9)
    Check.eq(hits[0].dx, 13)
    Check.ok(!diagnosis.events.contains { $0.label == .longGapLargeMove || $0.label == .batchArrival }, "迟到不是丢失或批量")
}

func testBatchArrivalAfterLongGap() {
    let reports = sequence([
        (125_000, 13), (125_000, 13), (125_000, 13), (125_000, 13),
        (3_000_000, 13),
        (5_000, 13), (5_000, 13), (5_000, 13),
    ])
    let diagnosis = Analyzer.diagnose(reports: reports, userHz: 8000)
    Check.eq(diagnosis.events.map(\.label), [.batchArrival])
    Check.eq(diagnosis.batchNearZeroIndices.count, 3)
    let kept = SeriesBuilder.intervals(reports: reports, skipping: diagnosis.batchNearZeroIndices)
    Check.ok(!kept.contains { abs($0 - 0.005) < 1e-9 }, "近零批量间隔要离开统计")
    Check.ok(kept.contains { abs($0 - 3) < 1e-9 }, "长间隔本身还在")
}

func testSlowPauseKeepsTheWiredMicroGap() {
    let reports = sequence([
        (125_000, 1), (125_000, 1), (125_000, 1), (125_000, 1),
        (1_993_000, 1),
        (125_000, 1),
    ])
    let diagnosis = Analyzer.diagnose(reports: reports, userHz: 1000)
    let hits = diagnosis.events.filter { $0.label == .slowPause }
    Check.eq(hits.count, 1)
    Check.near(hits[0].intervalMs, 1.993, 1e-9)
    Check.eq(hits[0].dx, 1)
    Check.ok(!diagnosis.events.contains { $0.label == .late || $0.label == .longGapLargeMove }, "微动空档不是迟到")
}

func testIdleGapAndEmptyPacketsStayDifferent() {
    let idle = sequence([(10_000_000, 0), (10_000_000, 0)])
    Check.ok(Analyzer.diagnose(reports: idle, userHz: 1000).events.isEmpty, "静止长间隔不是异常")
    let gapWithoutEmpty = sequence([(125_000, 5), (10_000_000, 5)])
    Check.eq(RateMath.snapshot(reports: gapWithoutEmpty).emptyRatio, 0)
    let empties = sequence([(125_000, 5), (125_000, 0), (125_000, 5)])
    Check.eq(empties.filter(\.isZeroDisplacement).count, 1)
    Check.near(RateMath.snapshot(reports: empties).emptyRatio, 1.0 / 3.0, 1e-12)
    Check.ok(RateMath.snapshot(reports: empties).emptyRatio != RateMath.snapshot(reports: gapWithoutEmpty).emptyRatio, "空包率和长间隔不是同一个数")
}

func testSyntheticRecordHitsEveryLabelAndKeepsZeros() {
    let (info, reports) = Synthetic.session()
    Check.ok(info.synthetic, "合成标记")
    Check.eq(info.nominalHertz, 8000)
    Check.ok(reports.filter(\.isZeroDisplacement).count > 0, "零位移要留下")
    let diagnosis = Analyzer.diagnose(reports: reports, userHz: info.nominalHertz)
    let labels = Set(diagnosis.events.map(\.label))
    Check.ok(labels.isSuperset(of: Set(DiagnosisLabel.allCases)), "五类标签都要出现，实际 \(labels)")
    let large = diagnosis.events.filter { $0.label == .longGapLargeMove }
    Check.eq(large.count, 1)
    Check.eq(large[0].dx, 701)
    Check.near(large[0].intervalMs, 7.3975, 1e-6)
    let raised = diagnosis.events.filter { $0.dx == -22 }
    Check.eq(raised.map(\.label), [.shortGapElevatedMove])
    Check.near(raised[0].intervalMs, 0.524, 1e-6)
    let intervals = SeriesBuilder.points(reports: reports, kind: .interval)
    Check.near(intervals.map(\.value).max() ?? 0, 7.3975, 1e-6)
    let nominal = NominalRate.resolve(userHz: 8000, intervalsMs: [8, 8, 8])
    Check.eq(nominal.hertz, 8000)
    Check.ok(nominal.fromUser, "填写值优先")
    let snapped = NominalRate.resolve(userHz: nil, intervalsMs: [0.5, 0.5, 0.5, 0.52, 8, 9])
    Check.eq(snapped.hertz, 2000)
    Check.ok(!snapped.fromUser, "未填写才归档")
}

func testNominalSnapUsesTheFasterStretch() {
    let fast = NominalRate.resolve(userHz: nil, intervalsMs: Array(repeating: 0.125, count: 20) + [20, 20, 20])
    Check.eq(fast.hertz, 8000)
    let slow = NominalRate.resolve(userHz: nil, intervalsMs: Array(repeating: 8.0, count: 12))
    Check.eq(slow.hertz, 125)
}

func testCPIAngleButtonsWheelAndDual() {
    var held: [HIDReport] = []
    var time: Int64 = 0
    for _ in 0..<2 {
        held.append(HIDReport(timeNs: time, dx: 30, dy: 40, buttons: 0x01))
        time += 1_000_000
    }
    held.append(HIDReport(timeNs: time, dx: 0, dy: 0, buttons: 0))
    let passes = CPIMath.passes(reports: held, distanceCentimeters: 10, nominalDPI: 20)
    Check.eq(passes.count, 1)
    Check.near(passes[0].counts, 100, 1e-9)
    Check.near(passes[0].countsPerCentimeter, 10, 1e-9)
    Check.near(passes[0].dpi, 25.4, 1e-9)
    Check.near(passes[0].deviation!, (25.4 - 20) / 20, 1e-9)

    let angled = [
        HIDReport(timeNs: 0, dx: 100, dy: 10),
        HIDReport(timeNs: 1_000_000, dx: -100, dy: 0),
    ]
    let sweep = AngleMath.sweep(reports: angled)
    Check.eq(sweep.strokeCount, 2)
    let expected = atan2(10.0, 100.0) * 180 / .pi
    Check.near(sweep.rightMeanDegrees!, expected, 1e-9)
    Check.near(sweep.leftMeanDegrees!, 0, 1e-9)
    Check.near(sweep.leftRightDifference!, -expected, 1e-9)

    let edges: [(Int64, UInt8)] = [
        (0, 0),
        (1_000_000, 0x01),
        (6_000_000, 0),
        (20_000_000, 0x01),
        (25_000_000, 0),
        (200_000_000, 0x01),
        (210_000_000, 0),
    ]
    let clicks = edges.map { HIDReport(timeNs: $0.0, dx: 0, buttons: $0.1) }
    let buttons = ButtonMath.buttons(reports: clicks, chatterThresholdMs: 80)
    Check.eq(buttons[0].presses, 3)
    Check.eq(buttons[0].releases, 3)
    Check.eq(buttons[0].chatterCount, 1)
    Check.near(buttons[0].durationsMs[0], 5, 1e-9)

    let wheelReports = [1, 1, -1].enumerated().map { index, notch in
        HIDReport(timeNs: Int64(index) * 1_000_000, dx: 0, wheel: Int32(notch))
    }
    let wheel = ButtonMath.wheel(reports: wheelReports)
    Check.eq(wheel.signedNotches, 1)
    Check.eq(wheel.absoluteNotches, 3)
    Check.eq(wheel.bounceCount, 1)
    let longRun = [1, 1, 1, 1, 1, -1].enumerated().map { index, notch in
        HIDReport(timeNs: Int64(index) * 1_000_000, dx: 0, wheel: Int32(notch))
    }
    Check.eq(ButtonMath.wheel(reports: longRun).bounceCount, 0)

    let reference = (0..<10).map { HIDReport(timeNs: Int64($0), dx: 10) }
    let target = (0..<10).map { HIDReport(timeNs: Int64($0), dx: 5) }
    let dual = DualMath.compare(reference: reference, target: target, targetNominalDPI: 800)
    Check.near(dual.pathRatio!, 0.5, 1e-12)
    Check.near(dual.suggestedTargetDPI!, 1600, 1e-9)
}

func testImportsAndExport() {
    let csv = """
    xCount,yCount,Time (ms),buttonflags
    1,-2,0,1
    0,0,0.125,1
    4,0,1.5,0
    """
    let imported = Importers.mouseTesterCSV(csv)
    Check.ok(imported.succeeded, imported.failureReason ?? "csv")
    Check.eq(imported.reports.map(\.dx), [1, 0, 4])
    Check.eq(imported.reports[0].buttons, 1)
    Check.ok(imported.reports[1].isZeroDisplacement, "csv 零位移")

    let log = """
    [    1.000000 ms] Delta -> X: +3, Y: -2 | Trajectory -> X: +3, Y: -2 | Report: 1 | Interval ms: —
    [    2.500000 ms] Delta -> X: +0, Y: +0 | Trajectory -> X: +3, Y: -2 | Report: 2 | Interval ms: 1.500000000
    """
    let lab = Importers.mouseLabLog(log)
    Check.eq(lab.reports.count, 2)
    Check.eq(lab.reports[0].dx, 3)
    Check.eq(lab.reports[0].dy, -2)
    Check.ok(lab.reports[1].isZeroDisplacement, "日志零位移")

    let html = """
    <html><script>Plotly.newPlot("id", [{"name":"ΔX","x":[0,1.5],"y":[1,-4]},{"name":"ΔY","x":[0,1.5],"y":[2,0]}], {});</script></html>
    """
    let drawn = Importers.windowsHTML(html)
    Check.ok(drawn.succeeded, drawn.failureReason ?? "html")
    Check.eq(drawn.reports.map(\.dx), [1, -4])
    Check.eq(drawn.reports.map(\.dy), [2, 0])
    let missing = Importers.windowsHTML("<html><p>只有一张图</p></html>")
    Check.ok(!missing.succeeded, "失败的 HTML 不能装成成功")
    Check.ok(!(missing.failureReason ?? "").isEmpty, "要说明原因")
    Check.ok(missing.reports.isEmpty, "失败时没有报告")

    let (info, reports) = Synthetic.session()
    let diagnosis = Analyzer.diagnose(reports: reports, userHz: 8000)
    let csvOut = Exporters.csv(reports: reports)
    Check.ok(csvOut.contains("zero_displacement"), "csv 头")
    Check.ok(csvOut.contains(",1,"), "有零位移标记")
    let page = Exporters.html(info: info, reports: reports, diagnosis: diagnosis, range: nil)
    Check.ok(page.contains("合成数据"), "html 标明合成")
    Check.ok(page.contains("长间隔后大位移"), "html 事件")
    Check.ok(page.contains("短间隔后位移抬高"), "html 第二类")
    Check.ok(page.contains("不能单独证明"), "html 限制")
    Check.ok(!page.contains("http://") && !page.contains("https://"), "html 不联网")
}

func testBootMouseDescriptorAndWindowsFileIfPresent() {
    let descriptor: [UInt8] = [
        0x05, 0x01, 0x09, 0x02, 0xA1, 0x01, 0x09, 0x01, 0xA1, 0x00,
        0x05, 0x09, 0x19, 0x01, 0x29, 0x05, 0x15, 0x00, 0x25, 0x01,
        0x95, 0x05, 0x75, 0x01, 0x81, 0x02, 0x95, 0x01, 0x75, 0x03, 0x81, 0x01,
        0x05, 0x01, 0x09, 0x30, 0x09, 0x31, 0x09, 0x38,
        0x15, 0x81, 0x25, 0x7F, 0x75, 0x08, 0x95, 0x03, 0x81, 0x06,
        0xC0, 0xC0,
    ]
    let layouts = HIDDescriptorDecoder.layouts(from: descriptor)
    Check.eq(layouts.count, 1)
    let parsed = layouts[0].parse([0x01, 0x05, 0xFE, 0xFF])
    Check.eq(parsed, ParsedMouseReport(dx: 5, dy: -2, wheel: -1, buttons: 0x01))

    let path = "/Users/keychron/Downloads/mouse_trajectory.html"
    guard FileManager.default.fileExists(atPath: path),
          let text = try? String(contentsOfFile: path, encoding: .utf8)
    else { return }
    let outcome = Importers.windowsHTML(text)
    Check.ok(outcome.succeeded, outcome.failureReason ?? "真实 HTML")
    Check.ok(outcome.reports.count > 10_000, "真实 HTML 点数 \(outcome.reports.count)")
    Check.ok(outcome.reports.contains { $0.dx != 0 || $0.dy != 0 }, "真实 HTML 有位移")
}

testPercentileType7IsLocked()
testLongGapThenLargeMoveLockPoint()
testShortGapElevatedMoveIsNotTheLargeMoveClass()
testLateCatchesUpWithoutBeingCalledLost()
testBatchArrivalAfterLongGap()
testSlowPauseKeepsTheWiredMicroGap()
testIdleGapAndEmptyPacketsStayDifferent()
testSyntheticRecordHitsEveryLabelAndKeepsZeros()
testNominalSnapUsesTheFasterStretch()
testCPIAngleButtonsWheelAndDual()
testImportsAndExport()
testBootMouseDescriptorAndWindowsFileIfPresent()

if Check.failures == 0 {
    print("MouseBenchCore tests passed")
    exit(0)
}
print("\(Check.failures) failed")
exit(1)

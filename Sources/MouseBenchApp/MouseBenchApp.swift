import SwiftUI
import MouseBenchCore

@main
struct MouseBenchApp: App {
    @StateObject private var model = BenchModel()

    var body: some Scene {
        WindowGroup("MouseBench") {
            RootView()
                .environmentObject(model)
                .frame(minWidth: 1080, minHeight: 700)
                .background(Theme.bg)
                .preferredColorScheme(.dark)
        }
        .commands {
            CommandMenu("开发") {
                Button("载入合成记录") { model.loadSynthetic() }
                    .keyboardShortcut("l", modifiers: [.command, .shift])
            }
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var model: BenchModel

    var body: some View {
        HStack(spacing: 0) {
            rail
            Rectangle().fill(Theme.line).frame(width: 1)
            VStack(spacing: 0) {
                sessionBar
                Rectangle().fill(Theme.line).frame(height: 1)
                page
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                Rectangle().fill(Theme.line).frame(height: 1)
                footer
            }
            .background(Theme.panel)
        }
        .background(Theme.bg)
        .foregroundStyle(Theme.paper)
    }

    private var rail: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("MOUSEBENCH")
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundStyle(Theme.brass)
                .padding(.horizontal, 14)
                .padding(.top, 16)
                .padding(.bottom, 18)
            ForEach(Page.allCases) { page in
                Button {
                    model.page = page
                } label: {
                    HStack(spacing: 0) {
                        Rectangle()
                            .fill(model.page == page ? Theme.brass : Color.clear)
                            .frame(width: 2)
                        Text(page.rawValue)
                            .font(.system(size: 13))
                            .foregroundStyle(model.page == page ? Theme.paper : Theme.muted)
                            .padding(.vertical, 8)
                            .padding(.horizontal, 12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .frame(width: 148)
        .background(Theme.bg)
    }

    private var sessionBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                HStack(spacing: 6) {
                    Text("连接").foregroundStyle(Theme.muted).font(.system(size: 12))
                    Picker("连接", selection: $model.connection) {
                        ForEach(LinkKind.allCases, id: \.self) { kind in
                            Text(kind.rawValue).tag(kind)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(width: 88)
                }
                labeledField("回报率 Hz", text: $model.nominalHertzText, width: 72)
                labeledField("DPI", text: $model.nominalDPIText, width: 72)
                labeledField("备注", text: $model.note, width: 220)
                Spacer(minLength: 8)
                Button(model.capturing ? "停止采集" : "开始采集") {
                    if model.capturing { model.stopCapture() } else { model.startCapture() }
                }
                .buttonStyle(InstrumentButton())
                Button("载入合成记录") { model.loadSynthetic() }
                    .buttonStyle(InstrumentButton())
                    .accessibilityIdentifier("load-synthetic")
            }
            if model.deviceKeys.count > 1 {
                HStack(spacing: 8) {
                    Text("设备").foregroundStyle(Theme.muted).font(.system(size: 12))
                    ForEach(model.deviceKeys, id: \.self) { key in
                        Button(deviceTitle(key)) { model.selectDevice(key) }
                            .buttonStyle(.plain)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(model.selectedDeviceKey == key ? Theme.brass : Theme.muted)
                    }
                }
            }
            if model.synthetic {
                Text("合成数据。这不是物理鼠标采到的记录。")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.brass)
                    .accessibilityIdentifier("synthetic-banner")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                switch model.page {
                case .rate: RatePage()
                case .charts: ChartPage()
                case .events: EventsPage()
                case .cpi: CPIPage()
                case .angle: AnglePage()
                case .buttons: ButtonsPage()
                case .dual: DualPage()
                case .io: ImportPage()
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var footer: some View {
        HStack(spacing: 16) {
            Text(model.status)
                .lineLimit(1)
            Spacer()
            Text("\(model.reports.count) 笔")
                .font(.system(size: 11, design: .monospaced))
            if model.unparsedCount > 0 {
                Text("未解析 \(model.unparsedCount)")
                    .font(.system(size: 11, design: .monospaced))
            }
            Text(model.source.isEmpty ? "尚未标明来源" : model.source)
            Text("时间是 Mac 收到报告的时刻，不是点击到画面的延迟。")
        }
        .font(.system(size: 11))
        .foregroundStyle(Theme.muted)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func deviceTitle(_ key: String) -> String {
        let name = model.reports.first { $0.deviceKey == key }?.deviceName
            ?? model.referenceReports.first { $0.deviceKey == key }?.deviceName
            ?? key
        return name.isEmpty ? key : name
    }
}

struct RatePage: View {
    @EnvironmentObject private var model: BenchModel

    var body: some View {
        PageIntro(
            title: "实时回报率",
            copy: "当前 Hz 是最近这段到达的报告数除以首尾时间，空包也算进去。空包率是其中 dx 和 dy 都为 0 的比例。间隔变长表示中间没有报告，不要把它和空包率看成同一个数。8K 时建议传感器在 1600 DPI 以上，接收器直连主机。这是建议，不是合格判限。"
        )
        let rate = model.rateWindow
        HStack(alignment: .firstTextBaseline, spacing: 28) {
            readout("当前 Hz", Format.hz(rate.currentHertz))
            readout("空包率", Format.percent(rate.emptyRatio))
            readout("峰值 Hz", Format.hz(rate.peakHertz))
            readout("峰值档位", rate.peakBinHertz > 0 ? Format.hz(rate.peakBinHertz) : "—")
            readout("窗口内报告", "\(rate.reportCount)")
            readout("空包", "\(rate.emptyCount)")
        }
        let nominal = model.diagnosis
        Text(nominal.fromUser
             ? String(format: "标称 %.0f Hz 来自填写，周期 %.4f ms。", nominal.hertz, nominal.periodMs)
             : String(format: "没有填写回报率，已从较快的间隔就近归到 %.0f Hz。", nominal.hertz))
            .font(.system(size: 12, design: .monospaced))
            .foregroundStyle(Theme.muted)
        Text("最近 3 秒。短于一个分桶时只画一个点。批量到达里接近 0 的间隔不拿来当峰值。")
            .font(.system(size: 12))
            .foregroundStyle(Theme.muted)
        chart(points: rate.curve.map { PlotPoint(timeMs: $0.timeMs, value: $0.hertz) }, trajectory: false)
            .frame(height: 240)
    }
}

struct ChartPage: View {
    @EnvironmentObject private var model: BenchModel
    @State private var startText = ""
    @State private var endText = ""

    var body: some View {
        PageIntro(
            title: "记录图表",
            copy: "横轴是主机收到这份报告的时刻。纵轴是计数、间隔、频率或速度。平移和缩放只改变窗口。间隔统计会拿掉批量到达里接近 0 的那些间隔，图上仍然画出来。"
        )
        HStack(spacing: 4) {
            ForEach(ChartChoice.allCases) { choice in
                Button(choice.title) { model.chart = choice }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(model.chart == choice ? Theme.brass : Theme.muted)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .overlay(alignment: .bottom) {
                        Rectangle()
                            .fill(model.chart == choice ? Theme.brass : Color.clear)
                            .frame(height: 1)
                    }
            }
            Spacer()
            Text(String(format: "窗口 %.3f – %.3f ms", model.viewStart, model.viewEnd))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Theme.muted)
            TextField("起点", text: $startText)
                .textFieldStyle(.plain)
                .frame(width: 64)
                .font(.system(size: 12, design: .monospaced))
            TextField("终点", text: $endText)
                .textFieldStyle(.plain)
                .frame(width: 64)
                .font(.system(size: 12, design: .monospaced))
            Button("应用范围") { model.applyTypedRange(start: startText, end: endText) }
                .buttonStyle(InstrumentButton())
            Button("复位") { model.resetRange() }
                .buttonStyle(InstrumentButton())
        }
        if model.chart == .interval, let peak = model.intervalPeak {
            Text(String(format: "间隔峰值 %.4f ms", peak.value))
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(Theme.brass)
                .accessibilityIdentifier("interval-peak")
        }
        chart(points: seriesPoints, trajectory: model.chart == .trajectory)
            .frame(minHeight: 320, maxHeight: 420)
        StatStrip(distribution: model.stats(), caption: model.chart == .trajectory || model.chart == .interval ? "当前窗口的间隔" : "当前窗口的 \(model.chart.title)")
        if let focus = model.focusTimeMs {
            Text(String(format: "定位 %.4f ms", focus))
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Theme.brass)
        }
    }

    private var seriesPoints: [PlotPoint] {
        guard let series = model.chart.series else { return [] }
        return SeriesBuilder.points(reports: model.reports, kind: series)
    }
}

struct EventsPage: View {
    @EnvironmentObject private var model: BenchModel

    var body: some View {
        PageIntro(
            title: "事件",
            copy: "这些标签描述的是主机收到的报告形态。它们不能单独证明无线掉包、USB 断连或某一颗主控的固件缺陷。点一行，间隔图会移到那个时刻。"
        )
        let events = model.diagnosis.events
        if events.isEmpty {
            Text(model.reports.isEmpty ? "没有记录。" : "这段记录里没有命中这五类标签。")
                .foregroundStyle(Theme.muted)
        } else {
            VStack(spacing: 0) {
                eventHeader
                ForEach(Array(events.enumerated()), id: \.offset) { _, event in
                    Button {
                        model.focus(event: event)
                    } label: {
                        HStack(spacing: 0) {
                            cell(time(event), 120)
                            cell(event.label.rawValue, 180, brass: event.label == .longGapLargeMove)
                            cell(Format.ms(event.intervalMs), 110)
                            cell(String(format: "%+d, %+d", event.dx, event.dy), 120)
                            Spacer()
                            Text("定位")
                                .foregroundStyle(Theme.brass)
                                .frame(width: 48, alignment: .trailing)
                        }
                        .font(.system(size: 12, design: .monospaced))
                        .padding(.vertical, 6)
                        .padding(.horizontal, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Rectangle().fill(Theme.line).frame(height: 1)
                }
            }
            .overlay(Rectangle().stroke(Theme.line, lineWidth: 1))
        }
        Text(String(format: "判定用的周期 %.4f ms（%@）。", model.diagnosis.periodMs, model.diagnosis.fromUser ? "来自填写的回报率" : "由较快间隔归档"))
            .font(.system(size: 12))
            .foregroundStyle(Theme.muted)
    }

    private var eventHeader: some View {
        HStack(spacing: 0) {
            cell("时刻 ms", 120)
            cell("标签", 180)
            cell("间隔 ms", 110)
            cell("ΔX, ΔY", 120)
            Spacer()
        }
        .font(.system(size: 11))
        .foregroundStyle(Theme.muted)
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    private func time(_ event: DiagnosisEvent) -> String {
        let origin = ReportClock.origin(of: model.reports)
        return Format.ms(ReportClock.milliseconds(event.timeNs, originNs: origin))
    }
}

struct CPIPage: View {
    @EnvironmentObject private var model: BenchModel

    var body: some View {
        PageIntro(
            title: "CPI",
            copy: "按住左键沿直线移动，松开后按你填的距离换算。默认 10 cm。应用只看见计数，不知道尺子上的真实距离，偏差是相对你填的标称 DPI。"
        )
        HStack(spacing: 12) {
            Text("实测距离 cm").foregroundStyle(Theme.muted).font(.system(size: 12))
            TextField("10", text: $model.cpiDistanceText)
                .textFieldStyle(.plain)
                .font(.system(size: 13, design: .monospaced))
                .frame(width: 64)
                .padding(4)
                .overlay(Rectangle().stroke(Theme.line, lineWidth: 1))
        }
        let distance = Double(model.cpiDistanceText) ?? 0
        let passes = CPIMath.passes(reports: model.reports, distanceCentimeters: distance, nominalDPI: model.nominalDPI)
        if passes.isEmpty {
            Text("还没有一趟按住左键的移动。")
                .foregroundStyle(Theme.muted)
        } else {
            VStack(spacing: 0) {
                row(["趟", "counts", "count/cm", "DPI", "相对标称"], muted: true)
                ForEach(passes, id: \.index) { pass in
                    row([
                        "\(pass.index)",
                        Format.num(pass.counts),
                        Format.num(pass.countsPerCentimeter),
                        Format.num(pass.dpi),
                        pass.deviation.map { String(format: "%+.2f%%", $0 * 100) } ?? "—",
                    ], muted: false)
                }
            }
            .overlay(Rectangle().stroke(Theme.line, lineWidth: 1))
        }
    }
}

struct AnglePage: View {
    @EnvironmentObject private var model: BenchModel

    var body: some View {
        PageIntro(
            title: "横扫角度",
            copy: "对大致水平的笔画计算平均偏角和左右差。请在鼠标软件里把旋转角设为 0，并关掉直线修正。应用无法替你确认这项设置。"
        )
        let sweep = AngleMath.sweep(reports: model.reports)
        HStack(spacing: 22) {
            readout("笔画", "\(sweep.strokeCount)")
            readout("平均偏角 °", Format.num(sweep.meanDeviationDegrees))
            readout("向右 °", Format.optional(sweep.rightMeanDegrees))
            readout("向左 °", Format.optional(sweep.leftMeanDegrees))
            readout("左减右 °", Format.optional(sweep.leftRightDifference))
            readout("笔间波动 °", Format.num(sweep.spreadDegrees))
        }
    }
}

struct ButtonsPage: View {
    @EnvironmentObject private var model: BenchModel

    var body: some View {
        PageIntro(
            title: "按键和滚轮",
            copy: "五个键各自的按下、抬起和按下时长。两次按下相隔短于阈值，记一次连击。滚轮给出格数，以及短距离内方向来回变的次数。时刻仍是主机收到报告的时刻。"
        )
        HStack(spacing: 12) {
            Text("连击阈值 ms").foregroundStyle(Theme.muted).font(.system(size: 12))
            TextField("80", text: $model.chatterText)
                .textFieldStyle(.plain)
                .font(.system(size: 13, design: .monospaced))
                .frame(width: 64)
                .padding(4)
                .overlay(Rectangle().stroke(Theme.line, lineWidth: 1))
        }
        let threshold = Double(model.chatterText) ?? 80
        let buttons = ButtonMath.buttons(reports: model.reports, chatterThresholdMs: threshold)
        VStack(spacing: 0) {
            row(["键", "按下", "抬起", "连击", "按下时长 ms"], muted: true)
            ForEach(buttons, id: \.name) { button in
                let durations = button.durationsMs.map { Format.ms($0) }.joined(separator: "  ")
                row([
                    button.name,
                    "\(button.presses)",
                    "\(button.releases)",
                    "\(button.chatterCount)",
                    durations.isEmpty ? "—" : durations,
                ], muted: false)
            }
        }
        .overlay(Rectangle().stroke(Theme.line, lineWidth: 1))
        let wheel = ButtonMath.wheel(reports: model.reports)
        HStack(spacing: 22) {
            readout("滚轮合计", "\(wheel.signedNotches)")
            readout("绝对格数", "\(wheel.absoluteNotches)")
            readout("回跳", "\(wheel.bounceCount)")
        }
        .padding(.top, 8)
    }
}

struct DualPage: View {
    @EnvironmentObject private var model: BenchModel
    @State private var intervalRange = ClosedRange<Double>(uncheckedBounds: (0, 1))

    var body: some View {
        PageIntro(
            title: "双设备",
            copy: "可以同时录两只鼠标，也可以导入两段再对齐。时间平移是手动的，不是测出来的点击延迟。两只鼠标如果不能稳定地同时采到，就用导入对齐，不要把两条时间轴当成同一次硬件事件。"
        )
        let pair = model.dualPair
        let shifted = DualMath.shifted(pair.reference, offsetMs: model.dualOffsetMs)
        let origin = min(pair.target.first?.timeNs ?? 0, shifted.first?.timeNs ?? 0)
        let span = sharedSpan(pair.target + shifted, origin: origin)
        HStack(spacing: 12) {
            Text("时间平移 ms").foregroundStyle(Theme.muted).font(.system(size: 12))
            TextField("0", text: $model.dualOffsetText)
                .textFieldStyle(.plain)
                .font(.system(size: 13, design: .monospaced))
                .frame(width: 72)
                .padding(4)
                .overlay(Rectangle().stroke(Theme.line, lineWidth: 1))
            Text("正数把参考鼠的时间往后移。黄线是目标，灰线是参考。")
                .foregroundStyle(Theme.muted)
                .font(.system(size: 12))
            Button("对齐窗口") { intervalRange = span }
                .buttonStyle(InstrumentButton())
        }
        let compared = DualMath.compare(reference: pair.reference, target: pair.target, targetNominalDPI: model.nominalDPI)
        HStack(spacing: 22) {
            readout("参考路径", Format.num(compared.referencePath))
            readout("目标路径", Format.num(compared.targetPath))
            readout("长度比", compared.pathRatio.map { Format.num($0) } ?? "—")
            readout("建议目标 DPI", compared.suggestedTargetDPI.map { String(format: "%.0f", $0) } ?? "—")
        }
        Text("长度比是目标路径除以参考路径。建议 DPI 让目标鼠的计数接近参考鼠，用的是你填的目标标称 DPI。两条间隔用同一个时间原点，所以手动平移能看出来。")
            .font(.system(size: 12))
            .foregroundStyle(Theme.muted)
        Text("间隔")
            .font(.system(size: 12))
            .foregroundStyle(Theme.muted)
        InstrumentChart(
            points: intervals(pair.target, origin: origin),
            secondary: intervals(shifted, origin: origin),
            trajectory: [],
            secondaryTrajectory: [],
            isTrajectory: false,
            markers: [],
            fullRange: span,
            range: $intervalRange,
            resetToken: 0
        )
        .frame(height: 220)
        .onAppear { intervalRange = span }
        .onChange(of: model.dualOffsetText) { intervalRange = span }
        Text("轨迹")
            .font(.system(size: 12))
            .foregroundStyle(Theme.muted)
        InstrumentChart(
            points: [],
            secondary: [],
            trajectory: SeriesBuilder.trajectory(reports: pair.target),
            secondaryTrajectory: SeriesBuilder.trajectory(reports: shifted),
            isTrajectory: true,
            markers: [],
            fullRange: 0...1,
            range: .constant(0...1),
            resetToken: model.rangeReset
        )
        .frame(height: 240)
        if pair.reference.isEmpty {
            Text("还没有参考鼠。载入合成记录会附带一只较短的合成参考鼠，也可以在导入页把文件读成参考。")
                .foregroundStyle(Theme.muted)
                .font(.system(size: 12))
        }
    }

    private func sharedSpan(_ reports: [HIDReport], origin: Int64) -> ClosedRange<Double> {
        let times = reports.map { ReportClock.milliseconds($0.timeNs, originNs: origin) }
        guard let low = times.min(), let high = times.max(), high > low else { return 0...1 }
        return low...high
    }

    private func intervals(_ reports: [HIDReport], origin: Int64) -> [PlotPoint] {
        guard reports.count >= 2 else { return [] }
        return (1..<reports.count).map { index in
            let time = ReportClock.milliseconds(reports[index].timeNs, originNs: origin)
            let gap = Double(reports[index].timeNs - reports[index - 1].timeNs) / 1_000_000
            return PlotPoint(timeMs: time, value: gap)
        }
    }
}

struct ImportPage: View {
    @EnvironmentObject private var model: BenchModel

    var body: some View {
        PageIntro(
            title: "导入导出",
            copy: "导入只读，不改原来的文件。抽不出原始序列时会写明原因，不会装成已经导入。导出的 HTML 自包含，不联网。CSV 里的 xCount、yCount 按每一笔位移读取。"
        )
        HStack(spacing: 8) {
            Button("打开文件为目标") { model.openImportPanel(asReference: false) }
                .buttonStyle(InstrumentButton())
            Button("打开文件为参考") { model.openImportPanel(asReference: true) }
                .buttonStyle(InstrumentButton())
            Button("导出 CSV") { model.export(csv: true) }
                .buttonStyle(InstrumentButton())
            Button("导出 HTML") { model.export(csv: false) }
                .buttonStyle(InstrumentButton())
        }
        if !model.message.isEmpty {
            Text(model.message)
                .font(.system(size: 12))
                .foregroundStyle(Theme.paper)
                .textSelection(.enabled)
        }
        Text("Windows HTML")
            .font(.system(size: 13))
        ForEach(BenchModel.windowsFiles()) { file in
            fileRow(file)
        }
        Text("MouseLab 会话日志")
            .font(.system(size: 13))
            .padding(.top, 6)
        let logs = BenchModel.mouseLabLogs()
        if logs.isEmpty {
            Text("没有找到 ~/Library/Application Support/MouseLab/Sessions 里的 mouse-log.txt。")
                .foregroundStyle(Theme.muted)
                .font(.system(size: 12))
        } else {
            ForEach(logs) { file in
                fileRow(file)
            }
        }
    }

    private func fileRow(_ file: KnownFile) -> some View {
        HStack(spacing: 10) {
            Text(file.title)
                .font(.system(size: 12, design: .monospaced))
                .lineLimit(1)
                .foregroundStyle(FileManager.default.fileExists(atPath: file.path) ? Theme.paper : Theme.muted)
            Spacer()
            Button("导入") { model.importURL(URL(fileURLWithPath: file.path), asReference: false) }
                .buttonStyle(InstrumentButton())
            Button("作参考") { model.importURL(URL(fileURLWithPath: file.path), asReference: true) }
                .buttonStyle(InstrumentButton())
        }
    }
}

struct PageIntro: View {
    var title: String
    var copy: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 18, weight: .medium))
            Text(copy)
                .font(.system(size: 13))
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 760, alignment: .leading)
        }
    }
}

struct StatStrip: View {
    var distribution: Distribution?
    var caption: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(caption).font(.system(size: 12)).foregroundStyle(Theme.muted)
            HStack(spacing: 0) {
                stat("最小", distribution?.minimum)
                stat("最大", distribution?.maximum)
                stat("平均", distribution?.mean)
                stat("中位", distribution?.median)
                stat("标准差", distribution?.standardDeviation)
                stat("极差", distribution?.range)
                stat("P1", distribution?.p1)
                stat("P99", distribution?.p99)
                stat("P99.9", distribution?.p999)
            }
            .overlay(Rectangle().stroke(Theme.line, lineWidth: 1))
        }
    }

    private func stat(_ name: String, _ value: Double?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).font(.system(size: 10)).foregroundStyle(Theme.muted)
            Text(Format.optional(value))
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Theme.paper)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct InstrumentButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12))
            .foregroundStyle(Theme.paper)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(configuration.isPressed ? Theme.inset : Theme.bg)
            .overlay(Rectangle().stroke(Theme.line, lineWidth: 1))
    }
}

private struct ChartHost: View {
    @EnvironmentObject private var model: BenchModel
    var points: [PlotPoint]
    var trajectory: Bool

    var body: some View {
        let path = SeriesBuilder.trajectory(reports: model.reports)
        let markers = model.diagnosis.events.map { event in
            let origin = ReportClock.origin(of: model.reports)
            let time = ReportClock.milliseconds(event.timeNs, originNs: origin)
            let strong = event.label == .longGapLargeMove
            let text = strong
                ? String(format: "%.4f ms  ΔX=%+d", event.intervalMs, event.dx)
                : event.label.rawValue
            return ChartMarker(timeMs: time, text: text, strong: strong)
        }
        InstrumentChart(
            points: points,
            secondary: [],
            trajectory: trajectory ? path : [],
            secondaryTrajectory: [],
            isTrajectory: trajectory,
            markers: trajectory ? [] : markers,
            fullRange: model.fullSpan,
            range: Binding(get: { model.viewRange }, set: { model.userSetRange($0) }),
            resetToken: model.rangeReset
        )
        .accessibilityIdentifier(trajectory ? "trajectory-chart" : "series-chart")
    }
}

private func chart(points: [PlotPoint], trajectory: Bool) -> some View {
    ChartHost(points: points, trajectory: trajectory)
}

private func readout(_ title: String, _ value: String) -> some View {
    VStack(alignment: .leading, spacing: 3) {
        Text(title).font(.system(size: 11)).foregroundStyle(Theme.muted)
        Text(value)
            .font(.system(size: title == "当前 Hz" ? 36 : 18, weight: .regular, design: .monospaced))
            .foregroundStyle(Theme.brass)
    }
}

private func labeledField(_ title: String, text: Binding<String>, width: CGFloat) -> some View {
    HStack(spacing: 6) {
        Text(title).font(.system(size: 12)).foregroundStyle(Theme.muted)
        TextField("", text: text)
            .textFieldStyle(.plain)
            .font(.system(size: 12, design: .monospaced))
            .foregroundStyle(Theme.paper)
            .frame(width: width)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(Theme.inset)
            .overlay(Rectangle().stroke(Theme.line, lineWidth: 1))
    }
}

private func cell(_ text: String, _ width: CGFloat, brass: Bool = false) -> some View {
    Text(text)
        .foregroundStyle(brass ? Theme.brass : Theme.paper)
        .frame(width: width, alignment: .leading)
        .lineLimit(1)
}

private func row(_ cells: [String], muted: Bool) -> some View {
    HStack(spacing: 0) {
        ForEach(Array(cells.enumerated()), id: \.offset) { _, text in
            Text(text)
                .font(.system(size: 12, design: muted ? .default : .monospaced))
                .foregroundStyle(muted ? Theme.muted : Theme.paper)
                .frame(maxWidth: .infinity, alignment: .leading)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
        }
    }
    .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
}

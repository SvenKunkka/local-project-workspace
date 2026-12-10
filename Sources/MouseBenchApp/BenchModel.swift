import AppKit
import Combine
import Foundation
import MouseBenchCore

enum Page: String, CaseIterable, Identifiable {
    case rate = "实时回报率"
    case charts = "记录图表"
    case events = "事件"
    case cpi = "CPI"
    case angle = "角度"
    case buttons = "按键滚轮"
    case dual = "双设备"
    case io = "导入导出"

    var id: String { rawValue }
}

enum ChartChoice: String, CaseIterable, Identifiable {
    case x, y, xy, interval, frequency, speed, trajectory

    var id: String { rawValue }

    var title: String {
        switch self {
        case .x: return "X"
        case .y: return "Y"
        case .xy: return "XY"
        case .interval: return "间隔"
        case .frequency: return "频率"
        case .speed: return "速度"
        case .trajectory: return "轨迹"
        }
    }

    var series: SeriesKind? {
        switch self {
        case .x: return .x
        case .y: return .y
        case .xy: return .xy
        case .interval: return .interval
        case .frequency: return .frequency
        case .speed: return .speed
        case .trajectory: return nil
        }
    }
}

struct KnownFile: Identifiable {
    var id: String { path }
    var title: String
    var path: String
}

final class BenchModel: ObservableObject {
    @Published var page: Page = .rate
    @Published var connection: LinkKind = .unset
    @Published var nominalHertzText = ""
    @Published var nominalDPIText = ""
    @Published var note = ""
    @Published var synthetic = false
    @Published var source = ""
    @Published var reports: [HIDReport] = []
    @Published var referenceReports: [HIDReport] = []
    @Published var capturing = false
    @Published var status = "还没有记录。可以载入合成记录，或开始采集。"
    @Published var unparsedCount = 0
    @Published var deviceKeys: [String] = []
    @Published var selectedDeviceKey = ""
    @Published var chart: ChartChoice = .interval
    @Published var viewStart = 0.0
    @Published var viewEnd = 1.0
    @Published var rangeReset = 0
    @Published var focusTimeMs: Double?
    @Published var cpiDistanceText = "10"
    @Published var chatterText = "80"
    @Published var dualOffsetText = "0"
    @Published var message = ""
    @Published var revision = 0

    private var allReports: [HIDReport] = []
    private let capture = HIDCapture()
    private var timer: Timer?
    private var pinnedToFull = true
    private var savePanel: NSSavePanel?
    private var diagRevision = -1
    private var diagHz = Double.nan
    private var diagCache: Diagnosis?

    var nominalHertz: Double? {
        let value = Double(nominalHertzText.trimmingCharacters(in: .whitespaces))
        return (value ?? 0) > 0 ? value : nil
    }

    var nominalDPI: Double? {
        let value = Double(nominalDPIText.trimmingCharacters(in: .whitespaces))
        return (value ?? 0) > 0 ? value : nil
    }

    var session: SessionInfo {
        SessionInfo(
            connection: connection,
            nominalHertz: nominalHertz,
            nominalDPI: nominalDPI,
            note: note,
            synthetic: synthetic,
            source: source
        )
    }

    var diagnosis: Diagnosis {
        let hz = nominalHertz ?? -1
        if diagCache == nil || diagRevision != revision || diagHz != hz {
            diagCache = Analyzer.diagnose(reports: reports, userHz: nominalHertz)
            diagRevision = revision
            diagHz = hz
        }
        return diagCache!
    }

    var fullSpan: ClosedRange<Double> {
        guard let first = reports.first, let last = reports.last, reports.count >= 2 else { return 0...1 }
        let end = ReportClock.milliseconds(last.timeNs, originNs: first.timeNs)
        return 0...max(end, 0.001)
    }

    var viewRange: ClosedRange<Double> {
        let upper = max(viewEnd, viewStart + 0.0001)
        return viewStart...upper
    }

    var intervalPeak: PlotPoint? {
        SeriesBuilder.points(reports: reports, kind: .interval).max { $0.value < $1.value }
    }

    var rateWindow: RateWindow {
        RateMath.snapshot(reports: reports)
    }

    func loadSynthetic() {
        stopCapture()
        let (info, samples) = Synthetic.session()
        connection = info.connection
        if let hz = info.nominalHertz { nominalHertzText = String(format: "%.0f", hz) }
        if let dpi = info.nominalDPI { nominalDPIText = String(format: "%.0f", dpi) }
        note = info.note
        synthetic = true
        source = info.source
        referenceReports = Synthetic.companion()
        replaceAll(samples)
        page = .charts
        chart = .interval
        pinnedToFull = true
        resetRange()
        message = "这是合成数据，不是物理鼠标。"
        status = "已载入合成记录。间隔图上应能看到约 7.4 ms 的空档，以及随后 ΔX=+701。"
    }

    func startCapture() {
        if capturing { return }
        if let problem = capture.start() {
            status = problem
            capturing = false
            return
        }
        capturing = true
        synthetic = false
        if source == "内置合成" { source = "" }
        status = "正在采集。时间打在 HID 回调里。"
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            self?.pull()
        }
    }

    func stopCapture() {
        timer?.invalidate()
        timer = nil
        if capturing {
            capture.stop()
            pull()
            capturing = false
            status = "采集已停止。共 \(reports.count) 笔。"
        }
    }

    func pull() {
        let batch = capture.drain()
        if batch.unparsed > 0 { unparsedCount += batch.unparsed }
        guard !batch.reports.isEmpty else { return }
        allReports.append(contentsOf: batch.reports)
        publishFiltered(keepPin: true)
    }

    func selectDevice(_ key: String) {
        selectedDeviceKey = key
        publishFiltered(keepPin: false)
    }

    func userSetRange(_ range: ClosedRange<Double>) {
        pinnedToFull = false
        viewStart = range.lowerBound
        viewEnd = range.upperBound
    }

    func applyTypedRange(start: String, end: String) {
        guard let a = Double(start), let b = Double(end), b > a else {
            status = "范围要是两个数字，右端大于左端，单位毫秒。"
            return
        }
        pinnedToFull = false
        viewStart = a
        viewEnd = b
    }

    func resetRange() {
        let span = fullSpan
        viewStart = span.lowerBound
        viewEnd = span.upperBound
        pinnedToFull = true
        focusTimeMs = nil
        rangeReset += 1
    }

    func focus(event: DiagnosisEvent) {
        let origin = ReportClock.origin(of: reports)
        let time = ReportClock.milliseconds(event.timeNs, originNs: origin)
        page = .charts
        chart = .interval
        pinnedToFull = false
        viewStart = max(0, time - 4)
        viewEnd = time + 4
        focusTimeMs = time
        status = String(format: "已定位到 %.4f ms 的「%@」。", time, event.label.rawValue)
    }

    func stats() -> Distribution? {
        DistributionMath.summarize(statValues())
    }

    func statValues() -> [Double] {
        let origin = ReportClock.origin(of: reports)
        let range = viewRange
        if chart == .interval || chart == .trajectory {
            var values: [Double] = []
            let skip = diagnosis.batchNearZeroIndices
            for index in 1..<reports.count where !skip.contains(index) {
                let time = ReportClock.milliseconds(reports[index].timeNs, originNs: origin)
                guard range.contains(time) else { continue }
                values.append(Double(reports[index].timeNs - reports[index - 1].timeNs) / 1_000_000)
            }
            return values
        }
        guard let series = chart.series else { return [] }
        return SeriesBuilder.inRange(SeriesBuilder.points(reports: reports, kind: series), range)
    }

    func importURL(_ url: URL, asReference: Bool) {
        let path = url.path
        let name = url.lastPathComponent
        status = "正在读取 \(name)"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let data = (try? Data(contentsOf: URL(fileURLWithPath: path))) ?? Data()
            let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
            let outcome = BenchModel.parse(text: text, name: name)
            DispatchQueue.main.async {
                self?.apply(outcome, name: name, asReference: asReference)
            }
        }
    }

    func openImportPanel(asReference: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "选择 MouseTester CSV、MouseLab 的 mouse-log.txt，或 Windows 轨迹 HTML。"
        savePanel = nil
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.importURL(url, asReference: asReference)
        }
    }

    func export(csv: Bool) {
        let text: String
        if csv {
            text = Exporters.csv(reports: reports)
        } else {
            text = Exporters.html(info: session, reports: reports, diagnosis: diagnosis, range: viewRange)
        }
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = csv ? "mousebench.csv" : "mousebench.html"
        savePanel = panel
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try text.write(to: url, atomically: true, encoding: .utf8)
                self?.status = "已写出 \(url.path)"
            } catch {
                self?.status = "没有写出文件。"
            }
        }
    }

    static func parse(text: String, name: String) -> ImportOutcome {
        let lower = name.lowercased()
        if lower.hasSuffix(".csv") || text.contains("xCount") {
            return Importers.mouseTesterCSV(text)
        }
        if lower.contains("mouse-log") || text.contains("Delta ->") {
            return Importers.mouseLabLog(text)
        }
        if lower.hasSuffix(".html") || lower.hasSuffix(".htm") || text.contains("Plotly") {
            return Importers.windowsHTML(text)
        }
        return .failure("认不出这是 MouseTester CSV、MouseLab 日志，还是带 ΔX/ΔY 的 Windows HTML。没有导入。")
    }

    static func windowsFiles() -> [KnownFile] {
        let names = [
            "mouse_trajectory.html",
            "mouse_trajectory_1.html",
            "mouse_trajectory_2.html",
            "mouse_trajectory_3.html",
            "mouse_trajectory_4.html",
            "mouse_trajectory_有线.html",
        ]
        return names.map { name in
            KnownFile(title: name, path: "/Users/keychron/Downloads/\(name)")
        }
    }

    static func mouseLabLogs() -> [KnownFile] {
        let root = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MouseLab/Sessions")
        guard let dirs = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.fileSizeKey]) else {
            return []
        }
        return dirs.compactMap { dir in
            let log = dir.appendingPathComponent("mouse-log.txt")
            guard FileManager.default.fileExists(atPath: log.path) else { return nil }
            let size = (try? log.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return KnownFile(title: "\(dir.lastPathComponent)（\(size) 字节）", path: log.path)
        }.sorted { $0.title < $1.title }
    }

    var dualPair: (reference: [HIDReport], target: [HIDReport]) {
        if !referenceReports.isEmpty {
            return (referenceReports, reports)
        }
        if deviceKeys.count >= 2 {
            let reference = allReports.filter { $0.deviceKey == deviceKeys[0] }
            let target = allReports.filter { $0.deviceKey == deviceKeys[1] }
            return (reference, target)
        }
        return ([], reports)
    }

    var dualOffsetMs: Double { Double(dualOffsetText) ?? 0 }

    private func apply(_ outcome: ImportOutcome, name: String, asReference: Bool) {
        let lines = ([outcome.failureReason].compactMap { $0 } + outcome.warnings)
        message = lines.joined(separator: " ")
        guard outcome.succeeded else {
            status = outcome.failureReason ?? "没有导入。"
            return
        }
        stopCapture()
        if asReference {
            referenceReports = outcome.reports
            status = "已把 \(name) 读入参考鼠，\(outcome.reports.count) 笔。原文件没有改。"
            page = .dual
            return
        }
        synthetic = false
        source = name
        referenceReports = []
        replaceAll(outcome.reports)
        pinnedToFull = true
        resetRange()
        page = .charts
        chart = .interval
        status = "已导入 \(name)，\(outcome.reports.count) 笔。原文件没有改。"
    }

    private func replaceAll(_ samples: [HIDReport]) {
        allReports = samples
        selectedDeviceKey = ""
        publishFiltered(keepPin: false)
    }

    private func publishFiltered(keepPin: Bool) {
        let keys = Array(Set(allReports.map(\.deviceKey))).sorted()
        deviceKeys = keys
        if selectedDeviceKey.isEmpty || !keys.contains(selectedDeviceKey) {
            selectedDeviceKey = keys.count == 1 ? keys[0] : selectedDeviceKey
        }
        if !selectedDeviceKey.isEmpty && keys.contains(selectedDeviceKey) {
            reports = allReports.filter { $0.deviceKey == selectedDeviceKey }
        } else {
            reports = allReports
        }
        revision += 1
        if pinnedToFull || !keepPin && pinnedToFull {
            let span = fullSpan
            viewStart = span.lowerBound
            viewEnd = span.upperBound
        } else if keepPin && pinnedToFull {
            let span = fullSpan
            viewStart = span.lowerBound
            viewEnd = span.upperBound
        }
    }
}

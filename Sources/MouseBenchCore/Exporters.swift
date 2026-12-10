import Foundation

public enum Exporters {
    public static func csv(reports: [HIDReport]) -> String {
        var lines = ["time_ns,time_ms,dx,dy,wheel,buttons,zero_displacement,device_name,vendor_id,product_id,transport,x_cumulative,y_cumulative"]
        let origin = ReportClock.origin(of: reports)
        var x = 0
        var y = 0
        for report in reports {
            x += Int(report.dx)
            y += Int(report.dy)
            let cells = [
                String(report.timeNs),
                format(ReportClock.milliseconds(report.timeNs, originNs: origin)),
                String(report.dx),
                String(report.dy),
                String(report.wheel),
                String(report.buttons),
                report.isZeroDisplacement ? "1" : "0",
                csvEscape(report.deviceName),
                String(report.vendorID),
                String(report.productID),
                csvEscape(report.transport.rawValue),
                String(x),
                String(y),
            ]
            lines.append(cells.joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func html(info: SessionInfo, reports: [HIDReport], diagnosis: Diagnosis, range: ClosedRange<Double>?) -> String {
        let origin = ReportClock.origin(of: reports)
        let intervals = SeriesBuilder.points(reports: reports, kind: .interval)
        var statValues: [Double] = []
        if reports.count >= 2 {
            for index in 1..<reports.count where !diagnosis.batchNearZeroIndices.contains(index) {
                let time = ReportClock.milliseconds(reports[index].timeNs, originNs: origin)
                if let range, !range.contains(time) { continue }
                statValues.append(Double(reports[index].timeNs - reports[index - 1].timeNs) / 1_000_000)
            }
        }
        let summary = DistributionMath.summarize(statValues)
        var body = """
        <!DOCTYPE html>
        <html lang="zh-CN"><head><meta charset="utf-8"><title>MouseBench 记录</title>
        <style>
        body{margin:0;background:#121418;color:#e6e4dc;font:14px/1.5 "Songti SC","Iowan Old Style",serif}
        main{max-width:980px;margin:0 auto;padding:28px 24px 48px}
        h1{font-weight:500;font-size:22px;letter-spacing:0.08em}
        p.note{color:#a39e90}
        table{border-collapse:collapse;width:100%;margin:12px 0 28px}
        th,td{border-bottom:1px solid #2c3138;text-align:left;padding:6px 8px;font-variant-numeric:tabular-nums}
        th{color:#8d887c;font-weight:500}
        .tag{color:#d7a15a}
        </style></head><body><main>
        <h1>MouseBench 记录</h1>
        <p class="note">时间是 Mac 收到报告的时刻，不是点击到画面的延迟。下面五类标签只描述主机收到的报告形态，不能单独证明无线掉包、USB 断连或某一颗主控的固件缺陷。</p>
        """
        if info.synthetic {
            body += "<p class=\"tag\">这是合成数据，不是物理鼠标的采集。</p>"
        }
        body += "<h2>会话</h2><table><tr><th>项</th><th>值</th></tr>"
        let hertz = info.nominalHertz.map { format($0) + " Hz" } ?? "未填"
        let dpi = info.nominalDPI.map { format($0) } ?? "未填"
        let rows: [(String, String)] = [
            ("来源", info.source),
            ("连接", info.connection.rawValue),
            ("标称回报率", hertz),
            ("标称 DPI", dpi),
            ("备注", info.note),
            ("报告数", String(reports.count)),
            ("判定用周期", format(diagnosis.periodMs) + " ms（" + format(diagnosis.hertz) + " Hz"
                + (diagnosis.fromUser ? "，来自填写值" : "，由较快间隔归档") + "）"),
        ]
        for row in rows {
            body += "<tr><td>\(escape(row.0))</td><td>\(escape(row.1))</td></tr>"
        }
        body += "</table>"
        body += "<h2>选定范围内的间隔</h2>"
        if let summary {
            body += "<table><tr><th>样本</th><th>最小</th><th>最大</th><th>平均</th><th>中位</th><th>标准差</th><th>极差</th><th>P1</th><th>P99</th><th>P99.9</th></tr><tr>"
            body += "<td>\(summary.count)</td><td>\(format(summary.minimum))</td><td>\(format(summary.maximum))</td><td>\(format(summary.mean))</td><td>\(format(summary.median))</td><td>\(format(summary.standardDeviation))</td><td>\(format(summary.range))</td><td>\(format(summary.p1))</td><td>\(format(summary.p99))</td><td>\(format(summary.p999))</td>"
            body += "</tr></table>"
            body += "<p class=\"note\">标准差是样本标准差。百分位是 Hyndman–Fan 第 7 型。批量到达里接近 0 的主机间隔没有放进这张表。</p>"
        } else {
            body += "<p>这个范围里没有间隔。</p>"
        }
        body += intervalSVG(intervals)
        body += "<h2>事件</h2><table><tr><th>时刻 ms</th><th>标签</th><th>间隔 ms</th><th>ΔX</th><th>ΔY</th></tr>"
        if diagnosis.events.isEmpty {
            body += "<tr><td colspan=\"5\">没有命中五类标签。</td></tr>"
        }
        for event in diagnosis.events {
            let time = format(ReportClock.milliseconds(event.timeNs, originNs: origin))
            body += "<tr><td>\(time)</td><td>\(escape(event.label.rawValue))</td><td>\(format(event.intervalMs))</td><td>\(event.dx)</td><td>\(event.dy)</td></tr>"
        }
        body += "</table></main></body></html>\n"
        return body
    }

    private static func intervalSVG(_ points: [PlotPoint]) -> String {
        guard points.count >= 2 else { return "" }
        let width = 920.0
        let height = 220.0
        let minY = min(0, points.map(\.value).min() ?? 0)
        let maxY = max(points.map(\.value).max() ?? 1, minY + 0.001)
        let minX = points.first?.timeMs ?? 0
        let maxX = points.last?.timeMs ?? 1
        let spanX = max(maxX - minX, 0.001)
        func px(_ point: PlotPoint) -> String {
            let x = (point.timeMs - minX) / spanX * width
            let y = height - (point.value - minY) / (maxY - minY) * (height - 16) - 8
            return "\(format(x)),\(format(y))"
        }
        let step = max(1, points.count / 2000)
        var sampled: [PlotPoint] = []
        var index = 0
        while index < points.count {
            sampled.append(points[index])
            index += step
        }
        if sampled.last?.timeMs != points.last?.timeMs, let last = points.last {
            sampled.append(last)
        }
        let path = sampled.map(px).joined(separator: " ")
        return "<h2>间隔</h2><svg viewBox=\"0 0 \(Int(width)) \(Int(height))\" width=\"100%\" height=\"220\"><rect width=\"100%\" height=\"100%\" fill=\"#171b20\"/><polyline fill=\"none\" stroke=\"#d7a15a\" stroke-width=\"1.2\" points=\"\(path)\"/></svg>"
    }

    private static func format(_ value: Double) -> String {
        String(format: "%.6f", value)
    }

    private static func csvEscape(_ text: String) -> String {
        if text.contains(",") || text.contains("\"") {
            return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return text
    }

    private static func escape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}

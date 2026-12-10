import Foundation

public struct ImportOutcome: Equatable, Sendable {
    public var reports: [HIDReport]
    public var warnings: [String]
    public var failureReason: String?

    public var succeeded: Bool { failureReason == nil && !reports.isEmpty }

    public static func failure(_ reason: String) -> ImportOutcome {
        ImportOutcome(reports: [], warnings: [], failureReason: reason)
    }
}

public enum Importers {
    public static func mouseTesterCSV(_ text: String) -> ImportOutcome {
        let lines = text.split(whereSeparator: \.isNewline).map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let header = lines.first else { return .failure("CSV 是空的。") }
        let columns = splitCSV(header).map(normalizeHeader)
        guard let xIndex = columns.firstIndex(of: "xcount"),
              let yIndex = columns.firstIndex(of: "ycount"),
              let timeIndex = columns.firstIndex(where: { $0.contains("time") })
        else {
            return .failure("CSV 需要列 xCount、yCount、Time (ms)。没有这些列，不能当作 MouseTester 记录。")
        }
        let buttonIndex = columns.firstIndex(of: "buttonflags")
        var reports: [HIDReport] = []
        for (lineNumber, line) in lines.dropFirst().enumerated() {
            let cells = splitCSV(line)
            guard xIndex < cells.count, yIndex < cells.count, timeIndex < cells.count else {
                return .failure("第 \(lineNumber + 2) 行列数不够。")
            }
            guard let dx = Int32(cells[xIndex]), let dy = Int32(cells[yIndex]), let time = Double(cells[timeIndex]) else {
                return .failure("第 \(lineNumber + 2) 行的计数或时间不是数字。")
            }
            var buttons: UInt8 = 0
            if let buttonIndex, buttonIndex < cells.count, let flags = Int(cells[buttonIndex]) {
                buttons = UInt8(truncatingIfNeeded: flags)
            }
            reports.append(HIDReport(
                timeNs: Int64((time * 1_000_000).rounded()),
                dx: dx,
                dy: dy,
                buttons: buttons,
                deviceName: "MouseTester CSV",
                deviceKey: "mousetester"
            ))
        }
        guard !reports.isEmpty else { return .failure("CSV 只有表头，没有报告。") }
        reports.sort { $0.timeNs < $1.timeNs }
        return ImportOutcome(
            reports: reports,
            warnings: ["xCount、yCount 按每一笔的位移读取，不是累计坐标。"],
            failureReason: nil
        )
    }

    public static func mouseLabLog(_ text: String) -> ImportOutcome {
        let pattern = #"\[\s*([0-9]+(?:\.[0-9]+)?)\s*ms\]\s*Delta\s*->\s*X:\s*([+-]?\d+),\s*Y:\s*([+-]?\d+)"#
        guard let expression = try? NSRegularExpression(pattern: pattern) else {
            return .failure("日志解析器没有编出来。")
        }
        var reports: [HIDReport] = []
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            let range = NSRange(line.startIndex..., in: line)
            guard let match = expression.firstMatch(in: line, range: range),
                  let timeRange = Range(match.range(at: 1), in: line),
                  let xRange = Range(match.range(at: 2), in: line),
                  let yRange = Range(match.range(at: 3), in: line),
                  let time = Double(line[timeRange]),
                  let dx = Int32(line[xRange]),
                  let dy = Int32(line[yRange])
            else { continue }
            reports.append(HIDReport(
                timeNs: Int64((time * 1_000_000).rounded()),
                dx: dx,
                dy: dy,
                deviceName: "MouseLab 日志",
                deviceKey: "mouselab"
            ))
        }
        guard !reports.isEmpty else {
            return .failure("这份 mouse-log.txt 里没有 “Delta -> X” 这样的行，所以没有导入。")
        }
        return ImportOutcome(
            reports: reports,
            warnings: ["MouseLab 日志没有按键、滚轮、VID/PID 和传输方式，这些字段留空。"],
            failureReason: nil
        )
    }

    public static func windowsHTML(_ text: String) -> ImportOutcome {
        guard let dataArray = plotlyDataArray(in: text) else {
            return .failure("这份 HTML 里没有 Plotly.newPlot 的数据数组，抽不出原始序列。图还在，但没有可导入的点。")
        }
        guard let json = dataArray.data(using: .utf8),
              let traces = try? JSONSerialization.jsonObject(with: json) as? [[String: Any]]
        else {
            return .failure("HTML 里的图形数据不是可解析的 JSON，抽不出原始序列。")
        }
        var dxTrace: (time: [Double], value: [Double])?
        var dyTrace: (time: [Double], value: [Double])?
        for trace in traces {
            let name = trace["name"] as? String ?? ""
            guard let time = numbers(trace["x"]), let value = numbers(trace["y"]), time.count == value.count else { continue }
            if name.contains("ΔX") || name.caseInsensitiveCompare("dx") == .orderedSame {
                dxTrace = (time, value)
            } else if name.contains("ΔY") || name.caseInsensitiveCompare("dy") == .orderedSame {
                dyTrace = (time, value)
            }
        }
        guard let dxTrace, let dyTrace else {
            return .failure("这份 HTML 里没有名为 ΔX 和 ΔY 的序列。只有画面、没有这两条原始位移，就不能当作导入成功。")
        }
        guard dxTrace.value.count == dyTrace.value.count, dxTrace.time.count == dyTrace.time.count, !dxTrace.time.isEmpty else {
            return .failure("ΔX 和 ΔY 的点数对不上，没有导入。")
        }
        var reports: [HIDReport] = []
        reports.reserveCapacity(dxTrace.time.count)
        for index in dxTrace.time.indices {
            reports.append(HIDReport(
                timeNs: Int64((dxTrace.time[index] * 1_000_000).rounded()),
                dx: Int32(dxTrace.value[index].rounded()),
                dy: Int32(dyTrace.value[index].rounded()),
                deviceName: "Windows HTML",
                deviceKey: "windows-html"
            ))
        }
        return ImportOutcome(
            reports: reports,
            warnings: ["Windows HTML 只有时间和 ΔX/ΔY，没有按键、滚轮和设备标识。空包如果当初没写进文件，这里也不会出现。"],
            failureReason: nil
        )
    }

    static func plotlyDataArray(in text: String) -> String? {
        guard let marker = text.range(of: "Plotly.newPlot") else { return nil }
        guard let start = text[marker.upperBound...].firstIndex(of: "[") else { return nil }
        var depth = 0
        var inString = false
        var escaped = false
        var cursor = start
        while cursor < text.endIndex {
            let character = text[cursor]
            if inString {
                if escaped {
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else if character == "\"" {
                    inString = false
                }
            } else if character == "\"" {
                inString = true
            } else if character == "[" {
                depth += 1
            } else if character == "]" {
                depth -= 1
                if depth == 0 {
                    return String(text[start...cursor])
                }
            }
            cursor = text.index(after: cursor)
        }
        return nil
    }

    private static func numbers(_ value: Any?) -> [Double]? {
        guard let array = value as? [Any] else { return nil }
        return array.map { item in
            if let number = item as? NSNumber { return number.doubleValue }
            return .nan
        }
    }

    private static func normalizeHeader(_ header: String) -> String {
        header.lowercased().filter { !$0.isWhitespace && $0 != "_" }
    }

    static func splitCSV(_ line: String) -> [String] {
        var cells: [String] = []
        var current = ""
        var inQuotes = false
        for character in line {
            if character == "\"" {
                inQuotes.toggle()
            } else if character == "," && !inQuotes {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(character)
            }
        }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }
}

import Foundation

public enum Synthetic {
    public static func session() -> (SessionInfo, [HIDReport]) {
        var builder = Builder()
        for index in 0..<20 {
            var buttons: UInt8 = 0
            var wheel: Int32 = 0
            if (1...8).contains(index) || index == 11 { buttons = 0x01 }
            if index == 14 || index == 15 { wheel = 1 }
            if index == 16 { wheel = -1 }
            if index == 17 { buttons = 0x02 }
            builder.add(dtNs: 125_000, dx: 13, wheel: wheel, buttons: buttons)
        }
        builder.add(dtNs: 7_397_500, dx: 701)
        builder.add(dtNs: 125_000, dx: 13)
        for _ in 0..<20 { builder.add(dtNs: 125_000, dx: 13) }
        for _ in 0..<20 { builder.add(dtNs: 125_000, dx: -7) }
        builder.add(dtNs: 524_000, dx: -22)
        builder.add(dtNs: 125_000, dx: -7)
        for _ in 0..<20 { builder.add(dtNs: 125_000, dx: 13) }
        builder.add(dtNs: 500_000, dx: 13)
        for _ in 0..<3 { builder.add(dtNs: 60_000, dx: 13) }
        for _ in 0..<10 { builder.add(dtNs: 125_000, dx: 13) }
        builder.add(dtNs: 3_000_000, dx: 13)
        for _ in 0..<3 { builder.add(dtNs: 5_000, dx: 13) }
        for _ in 0..<10 { builder.add(dtNs: 125_000, dx: 13) }
        for _ in 0..<8 { builder.add(dtNs: 125_000, dx: 1) }
        builder.add(dtNs: 1_993_000, dx: 1)
        builder.add(dtNs: 125_000, dx: 1)
        for _ in 0..<5 { builder.add(dtNs: 125_000, dx: 0) }

        let info = SessionInfo(
            connection: .unset,
            nominalHertz: 8000,
            nominalDPI: 1600,
            note: "合成记录。锁定 7.3975 ms 空档之后 ΔX=+701，以及 0.524 ms 后 ΔX=-22。不是物理鼠标。",
            synthetic: true,
            source: "内置合成"
        )
        return (info, builder.reports)
    }

    /// 路径更短的第二只合成鼠标，用来在双设备页做对齐演示。
    public static func companion() -> [HIDReport] {
        var builder = Builder(name: "合成参考鼠", key: "synthetic-ref")
        for _ in 0..<40 {
            builder.add(dtNs: 125_000, dx: 6)
        }
        return builder.reports
    }

    private struct Builder {
        var timeNs: Int64 = 0
        var started = false
        var reports: [HIDReport] = []
        var name: String
        var key: String

        init(name: String = "合成鼠标", key: String = "synthetic") {
            self.name = name
            self.key = key
        }

        mutating func add(dtNs: Int64, dx: Int32, dy: Int32 = 0, wheel: Int32 = 0, buttons: UInt8 = 0) {
            if started {
                timeNs += dtNs
            } else {
                started = true
            }
            reports.append(HIDReport(
                timeNs: timeNs,
                dx: dx,
                dy: dy,
                wheel: wheel,
                buttons: buttons,
                deviceName: name,
                transport: .unknown,
                deviceKey: key
            ))
        }
    }
}

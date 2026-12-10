import Foundation

public enum Transport: String, Equatable, Sendable {
    case usb = "USB"
    case bluetooth = "蓝牙"
    case unknown = "未知"

    public static func from(systemValue: String?) -> Transport {
        guard let raw = systemValue?.lowercased() else { return .unknown }
        if raw.contains("bluetooth") { return .bluetooth }
        if raw == "usb" || raw.contains("usb") { return .usb }
        return .unknown
    }
}

public enum LinkKind: String, Equatable, Sendable, CaseIterable {
    case unset = "未填"
    case wired = "有线"
    case radio = "2.4G"
    case bluetooth = "蓝牙"
}

public struct SessionInfo: Equatable, Sendable {
    public var connection: LinkKind
    public var nominalHertz: Double?
    public var nominalDPI: Double?
    public var note: String
    public var synthetic: Bool
    public var source: String

    public init(
        connection: LinkKind = .unset,
        nominalHertz: Double? = nil,
        nominalDPI: Double? = nil,
        note: String = "",
        synthetic: Bool = false,
        source: String = ""
    ) {
        self.connection = connection
        self.nominalHertz = nominalHertz
        self.nominalDPI = nominalDPI
        self.note = note
        self.synthetic = synthetic
        self.source = source
    }
}

/// 一条已经到达主机的 HID 报告。`timeNs` 必须在 HID 回调里用 mach_absolute_time 换算，不能改成界面刷新时刻。
public struct HIDReport: Equatable, Sendable {
    public var timeNs: Int64
    public var dx: Int32
    public var dy: Int32
    public var wheel: Int32
    public var buttons: UInt8
    public var deviceName: String
    public var vendorID: UInt16
    public var productID: UInt16
    public var transport: Transport
    public var deviceKey: String

    public init(
        timeNs: Int64,
        dx: Int32,
        dy: Int32 = 0,
        wheel: Int32 = 0,
        buttons: UInt8 = 0,
        deviceName: String = "",
        vendorID: UInt16 = 0,
        productID: UInt16 = 0,
        transport: Transport = .unknown,
        deviceKey: String = ""
    ) {
        self.timeNs = timeNs
        self.dx = dx
        self.dy = dy
        self.wheel = wheel
        self.buttons = buttons
        self.deviceName = deviceName
        self.vendorID = vendorID
        self.productID = productID
        self.transport = transport
        self.deviceKey = deviceKey
    }

    public var isZeroDisplacement: Bool { dx == 0 && dy == 0 }
    public var magnitude: Int { abs(Int(dx)) + abs(Int(dy)) }

    public func buttonDown(_ bit: Int) -> Bool {
        guard bit >= 0 && bit < 8 else { return false }
        return (buttons & (1 << bit)) != 0
    }
}

public enum ReportClock {
    public static func milliseconds(_ timeNs: Int64, originNs: Int64) -> Double {
        Double(timeNs - originNs) / 1_000_000
    }

    public static func origin(of reports: [HIDReport]) -> Int64 {
        reports.first?.timeNs ?? 0
    }
}

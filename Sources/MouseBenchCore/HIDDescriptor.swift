import Foundation

public struct ParsedMouseReport: Equatable, Sendable {
    public var dx: Int32
    public var dy: Int32
    public var wheel: Int32
    public var buttons: UInt8

    public init(dx: Int32, dy: Int32, wheel: Int32, buttons: UInt8) {
        self.dx = dx
        self.dy = dy
        self.wheel = wheel
        self.buttons = buttons
    }
}

public struct HIDReportLayout: Equatable, Sendable {
    public enum FieldKind: Equatable, Sendable {
        case button(Int)
        case x
        case y
        case wheel
        case ignore
    }

    public struct Field: Equatable, Sendable {
        public var kind: FieldKind
        public var bitOffset: Int
        public var bitSize: Int
        public var signed: Bool
    }

    public var reportID: Int
    public var fields: [Field]

    public func parse(_ bytes: [UInt8]) -> ParsedMouseReport? {
        guard fields.contains(where: { $0.kind == .x || $0.kind == .y }) else { return nil }
        var dx = 0
        var dy = 0
        var wheel = 0
        var buttons: UInt8 = 0
        for field in fields {
            let raw = Self.readBits(bytes, offset: field.bitOffset, size: field.bitSize)
            let value = Self.signExtend(raw, bits: field.bitSize, signed: field.signed)
            switch field.kind {
            case .x: dx = value
            case .y: dy = value
            case .wheel: wheel = value
            case .button(let bit) where bit < 8:
                if value != 0 { buttons |= UInt8(1 << bit) }
            default:
                break
            }
        }
        return ParsedMouseReport(dx: Int32(dx), dy: Int32(dy), wheel: Int32(wheel), buttons: buttons)
    }

    static func readBits(_ bytes: [UInt8], offset: Int, size: Int) -> Int {
        guard size > 0 else { return 0 }
        var value = 0
        for bit in 0..<size {
            let position = offset + bit
            let byteIndex = position / 8
            if byteIndex >= bytes.count { break }
            if bytes[byteIndex] & (1 << (position % 8)) != 0 {
                value |= 1 << bit
            }
        }
        return value
    }

    static func signExtend(_ value: Int, bits: Int, signed: Bool) -> Int {
        guard signed, bits > 0, bits < 31 else { return value }
        let mask = (1 << bits) - 1
        var wrapped = value & mask
        if wrapped & (1 << (bits - 1)) != 0 {
            wrapped |= ~mask
        }
        return wrapped
    }
}

public enum HIDDescriptorDecoder {
    public static func layouts(from descriptor: [UInt8]) -> [HIDReportLayout] {
        var usagePage = 0
        var logicalMin = 0
        var reportSize = 0
        var reportCount = 0
        var reportID = 0
        var usages: [Int] = []
        var usageMin: Int?
        var usageMax: Int?
        var bitCursor: [Int: Int] = [:]
        var fields: [Int: [HIDReportLayout.Field]] = [:]
        var index = 0

        func clearLocals() {
            usages.removeAll(keepingCapacity: true)
            usageMin = nil
            usageMax = nil
        }

        while index < descriptor.count {
            let prefix = descriptor[index]
            index += 1
            if prefix == 0xFE {
                guard index < descriptor.count else { break }
                let size = Int(descriptor[index])
                index += 2
                index += size
                continue
            }
            let sizeCode = Int(prefix & 0x03)
            let size = sizeCode == 3 ? 4 : sizeCode
            let type = Int((prefix >> 2) & 0x03)
            let tag = Int((prefix >> 4) & 0x0F)
            guard index + size <= descriptor.count else { break }
            var unsigned = 0
            for shift in 0..<size {
                unsigned |= Int(descriptor[index + shift]) << (8 * shift)
            }
            index += size
            let signedValue: Int
            if size == 1 && unsigned > 127 {
                signedValue = unsigned - 256
            } else if size == 2 && unsigned > 32767 {
                signedValue = unsigned - 65536
            } else {
                signedValue = unsigned
            }

            if type == 1 {
                switch tag {
                case 0: usagePage = unsigned
                case 1: logicalMin = signedValue
                case 7: reportSize = unsigned
                case 8: reportID = unsigned
                case 9: reportCount = unsigned
                default: break
                }
            } else if type == 2 {
                switch tag {
                case 0: usages.append(unsigned)
                case 1: usageMin = unsigned
                case 2: usageMax = unsigned
                default: break
                }
            } else if type == 0 && tag == 8 {
                let constant = (unsigned & 0x01) != 0
                let count = max(0, reportCount)
                let bits = max(0, reportSize)
                var cursor = bitCursor[reportID] ?? 0
                if !constant && bits > 0 && count > 0 {
                    let kinds = assign(usagePage: usagePage, usages: usages, usageMin: usageMin, usageMax: usageMax, count: count)
                    for kind in kinds {
                        fields[reportID, default: []].append(
                            HIDReportLayout.Field(kind: kind, bitOffset: cursor, bitSize: bits, signed: logicalMin < 0)
                        )
                        cursor += bits
                    }
                } else {
                    cursor += bits * count
                }
                bitCursor[reportID] = cursor
                clearLocals()
            } else if type == 0 {
                clearLocals()
            }
        }

        return fields.keys.sorted().map { HIDReportLayout(reportID: $0, fields: fields[$0] ?? []) }
    }

    /// 没有描述符时，按常见的 8 位鼠标报告猜：按键、dx、dy、可选滚轮。
    public static func fallback(bytes: [UInt8]) -> ParsedMouseReport? {
        guard bytes.count >= 3 else { return nil }
        let dx = Int32(Int8(bitPattern: bytes[1]))
        let dy = Int32(Int8(bitPattern: bytes[2]))
        let wheel = bytes.count >= 4 ? Int32(Int8(bitPattern: bytes[3])) : 0
        return ParsedMouseReport(dx: dx, dy: dy, wheel: wheel, buttons: bytes[0] & 0x1F)
    }

    private static func assign(usagePage: Int, usages: [Int], usageMin: Int?, usageMax: Int?, count: Int) -> [HIDReportLayout.FieldKind] {
        if usagePage == 0x09, let lower = usageMin {
            let upper = usageMax ?? lower
            var usage = lower
            return (0..<count).map { _ in
                let kind: HIDReportLayout.FieldKind = (usage >= 1 && usage <= 8) ? .button(usage - 1) : .ignore
                if usage < upper { usage += 1 }
                return kind
            }
        }
        return (0..<count).map { index in
            let usage = index < usages.count ? usages[index] : (usages.last ?? -1)
            if usagePage == 0x01 {
                switch usage {
                case 0x30: return .x
                case 0x31: return .y
                case 0x38: return .wheel
                default: return .ignore
                }
            }
            if usagePage == 0x09, usage >= 1, usage <= 8 {
                return .button(usage - 1)
            }
            return .ignore
        }
    }
}

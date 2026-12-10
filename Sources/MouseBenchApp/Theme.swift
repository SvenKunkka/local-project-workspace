import SwiftUI

enum Theme {
    static let bg = Color(red: 0x12 / 255, green: 0x14 / 255, blue: 0x18 / 255)
    static let panel = Color(red: 0x17 / 255, green: 0x1B / 255, blue: 0x20 / 255)
    static let inset = Color(red: 0x10 / 255, green: 0x13 / 255, blue: 0x18 / 255)
    static let line = Color(red: 0x2A / 255, green: 0x30 / 255, blue: 0x38 / 255)
    static let paper = Color(red: 0xE6 / 255, green: 0xE1 / 255, blue: 0xD6 / 255)
    static let muted = Color(red: 0x8D / 255, green: 0x86 / 255, blue: 0x78 / 255)
    static let brass = Color(red: 0xD7 / 255, green: 0xA1 / 255, blue: 0x5A / 255)
    static let steel = Color(red: 0x8A / 255, green: 0xA0 / 255, blue: 0xA8 / 255)
}

enum Format {
    static func ms(_ value: Double) -> String { String(format: "%.4f", value) }
    static func hz(_ value: Double) -> String {
        if value >= 100 { return String(format: "%.0f", value) }
        return String(format: "%.1f", value)
    }
    static func num(_ value: Double) -> String { String(format: "%.4f", value) }
    static func optional(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format: "%.4f", value)
    }
    static func percent(_ value: Double) -> String { String(format: "%.2f%%", value * 100) }
}

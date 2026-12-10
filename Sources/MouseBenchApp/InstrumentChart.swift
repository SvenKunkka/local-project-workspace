import AppKit
import MouseBenchCore
import SwiftUI

struct ChartMarker: Equatable {
    var timeMs: Double
    var text: String
    var strong: Bool
}

struct InstrumentChart: NSViewRepresentable {
    var points: [PlotPoint]
    var secondary: [PlotPoint]
    var trajectory: [(x: Double, y: Double)]
    var secondaryTrajectory: [(x: Double, y: Double)]
    var isTrajectory: Bool
    var markers: [ChartMarker]
    var fullRange: ClosedRange<Double>
    @Binding var range: ClosedRange<Double>
    var resetToken: Int

    func makeNSView(context: Context) -> PlotNSView {
        let view = PlotNSView()
        let binding = $range
        view.onRange = { binding.wrappedValue = $0 }
        return view
    }

    func updateNSView(_ view: PlotNSView, context: Context) {
        view.points = points
        view.secondary = secondary
        view.trajectory = trajectory
        view.secondaryTrajectory = secondaryTrajectory
        view.isTrajectory = isTrajectory
        view.markers = markers
        view.fullRange = fullRange
        let binding = $range
        view.onRange = { binding.wrappedValue = $0 }
        if view.range != range { view.range = range }
        if view.resetToken != resetToken {
            view.resetToken = resetToken
            view.userAdjusted = false
        }
        view.needsDisplay = true
    }
}

final class PlotNSView: NSView {
    var points: [PlotPoint] = []
    var secondary: [PlotPoint] = []
    var trajectory: [(x: Double, y: Double)] = []
    var secondaryTrajectory: [(x: Double, y: Double)] = []
    var isTrajectory = false
    var markers: [ChartMarker] = []
    var fullRange: ClosedRange<Double> = 0...1
    var range: ClosedRange<Double> = 0...1
    var onRange: ((ClosedRange<Double>) -> Void)?
    var resetToken = 0
    var userAdjusted = false

    private var dragOrigin = NSPoint.zero
    private var dragRange = ClosedRange<Double>(uncheckedBounds: (0, 1))
    private var center = CGPoint.zero
    private var scale: CGFloat = 1
    private var fittedCount = -1

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        Ink.panel.setFill()
        dirtyRect.fill()
        if isTrajectory {
            drawTrajectory()
        } else {
            drawSeries()
        }
    }

    override func mouseDown(with event: NSEvent) {
        dragOrigin = convert(event.locationInWindow, from: nil)
        dragRange = range
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let dx = point.x - dragOrigin.x
        let dy = point.y - dragOrigin.y
        if isTrajectory {
            center.x -= dx / max(scale, 0.001)
            center.y += dy / max(scale, 0.001)
            userAdjusted = true
            needsDisplay = true
            dragOrigin = point
            return
        }
        let span = dragRange.upperBound - dragRange.lowerBound
        let shift = -Double(dx) / Double(max(plotWidth, 1)) * span
        commit(dragRange.lowerBound + shift, dragRange.upperBound + shift)
    }

    override func mouseUp(with event: NSEvent) {
        if event.clickCount == 2 {
            if isTrajectory {
                userAdjusted = false
                fittedCount = -1
                needsDisplay = true
            } else {
                commit(fullRange.lowerBound, fullRange.upperBound)
            }
        }
    }

    override func scrollWheel(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let dy = event.scrollingDeltaY
        if isTrajectory {
            let factor = exp(-dy * (event.hasPreciseScrollingDeltas ? 0.004 : 0.02))
            scale *= CGFloat(factor)
            scale = min(max(scale, 0.02), 800)
            userAdjusted = true
            needsDisplay = true
            return
        }
        let span = max(range.upperBound - range.lowerBound, 0.0001)
        let width = Double(max(plotWidth, 1))
        let anchor = range.lowerBound + Double(point.x - plotLeft) / width * span
        let factor = exp(-dy * (event.hasPreciseScrollingDeltas ? 0.004 : 0.02))
        commitKeepingAnchor(anchor, span: span * factor, leftRatio: (anchor - range.lowerBound) / span)
    }

    private var plotLeft: CGFloat { 52 }
    private var plotTop: CGFloat { 16 }
    private var plotWidth: CGFloat { max(bounds.width - plotLeft - 16, 1) }
    private var plotHeight: CGFloat { max(bounds.height - plotTop - 28, 1) }

    private func commit(_ lower: Double, _ upper: Double) {
        let fullSpan = max(fullRange.upperBound - fullRange.lowerBound, 0.001)
        var span = upper - lower
        span = min(max(span, max(fullSpan * 0.002, 0.02)), fullSpan)
        var lo = lower
        var hi = lo + span
        if hi > fullRange.upperBound {
            hi = fullRange.upperBound
            lo = hi - span
        }
        if lo < fullRange.lowerBound {
            lo = fullRange.lowerBound
            hi = lo + span
        }
        let next = lo...hi
        range = next
        onRange?(next)
        needsDisplay = true
    }

    private func commitKeepingAnchor(_ anchor: Double, span: Double, leftRatio: Double) {
        let lo = anchor - leftRatio * span
        commit(lo, lo + span)
    }

    private func drawSeries() {
        let span = max(range.upperBound - range.lowerBound, 0.0001)
        var yMin = 0.0
        var yMax = 0.0
        var any = false
        for point in points where range.contains(point.timeMs) {
            yMin = min(yMin, point.value)
            yMax = max(yMax, point.value)
            any = true
        }
        for point in secondary where range.contains(point.timeMs) {
            yMin = min(yMin, point.value)
            yMax = max(yMax, point.value)
            any = true
        }
        if !any || yMax == yMin { yMax = yMin + 1 }
        let ySpan = yMax - yMin

        func xPix(_ time: Double) -> CGFloat {
            plotLeft + CGFloat((time - range.lowerBound) / span) * plotWidth
        }
        func yPix(_ value: Double) -> CGFloat {
            plotTop + CGFloat(1 - (value - yMin) / ySpan) * plotHeight
        }

        drawFrame(xTicks: timeTicks(), yTicks: valueTicks(yMin, yMax), xPix: xPix, yPix: yPix)
        stroke(points, color: Ink.brass, xPix: xPix, yPix: yPix)
        stroke(secondary, color: Ink.steel, xPix: xPix, yPix: yPix)

        let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .medium)
        var labels = 0
        for marker in markers where range.contains(marker.timeMs) {
            let x = xPix(marker.timeMs)
            let color = marker.strong ? Ink.mark : Ink.line
            color.setStroke()
            let line = NSBezierPath()
            line.move(to: NSPoint(x: x, y: plotTop))
            line.line(to: NSPoint(x: x, y: plotTop + plotHeight))
            line.lineWidth = marker.strong ? 1.2 : 0.6
            line.stroke()
            if marker.strong || labels < 4 {
                let text = marker.text as NSString
                var originX = x + 4
                if originX > bounds.width - 140 { originX = x - 136 }
                text.draw(at: NSPoint(x: originX, y: plotTop + 4), withAttributes: [
                    .font: font,
                    .foregroundColor: marker.strong ? Ink.brass : Ink.muted,
                ])
                labels += 1
            }
        }
        if points.isEmpty && secondary.isEmpty {
            drawEmpty()
        }
    }

    private func stroke(_ series: [PlotPoint], color: NSColor, xPix: (Double) -> CGFloat, yPix: (Double) -> CGFloat) {
        let columns = max(Int(plotWidth), 1)
        var low = [Double](repeating: .greatestFiniteMagnitude, count: columns)
        var high = [Double](repeating: -.greatestFiniteMagnitude, count: columns)
        var seen = [Bool](repeating: false, count: columns)
        for point in series where range.contains(point.timeMs) {
            let column = Int(xPix(point.timeMs) - plotLeft)
            guard column >= 0 && column < columns else { continue }
            seen[column] = true
            low[column] = min(low[column], point.value)
            high[column] = max(high[column], point.value)
        }
        let path = NSBezierPath()
        var started = false
        for column in 0..<columns where seen[column] {
            let x = plotLeft + CGFloat(column) + 0.5
            let top = yPix(high[column])
            let bottom = yPix(low[column])
            if !started {
                path.move(to: NSPoint(x: x, y: top))
                started = true
            } else {
                path.line(to: NSPoint(x: x, y: top))
            }
            if bottom - top > 0.8 {
                path.line(to: NSPoint(x: x, y: bottom))
                path.move(to: NSPoint(x: x, y: top))
            }
        }
        color.setStroke()
        path.lineWidth = 1.25
        path.stroke()
    }

    private func drawTrajectory() {
        if !userAdjusted && fittedCount != trajectory.count + secondaryTrajectory.count {
            fitTrajectory()
            fittedCount = trajectory.count + secondaryTrajectory.count
        }
        func plot(_ point: (x: Double, y: Double)) -> NSPoint {
            NSPoint(
                x: bounds.midX + CGFloat(point.x - center.x) * scale,
                y: bounds.midY - CGFloat(point.y - center.y) * scale
            )
        }
        Ink.line.setStroke()
        let axis = NSBezierPath()
        axis.move(to: NSPoint(x: plotLeft, y: bounds.midY))
        axis.line(to: NSPoint(x: bounds.width - 12, y: bounds.midY))
        axis.move(to: NSPoint(x: bounds.midX, y: plotTop))
        axis.line(to: NSPoint(x: bounds.midX, y: bounds.height - 20))
        axis.lineWidth = 0.6
        axis.stroke()
        strokePath(secondaryTrajectory, color: Ink.steel, plot: plot)
        strokePath(trajectory, color: Ink.brass, plot: plot)
        let caption = "等比例  滚轮缩放  拖动平移" as NSString
        caption.draw(at: NSPoint(x: plotLeft, y: 4), withAttributes: [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: Ink.muted,
        ])
        if trajectory.isEmpty && secondaryTrajectory.isEmpty { drawEmpty() }
    }

    private func strokePath(_ series: [(x: Double, y: Double)], color: NSColor, plot: ((x: Double, y: Double)) -> NSPoint) {
        guard series.count >= 2 else { return }
        let path = NSBezierPath()
        let step = max(series.count / 4000, 1)
        path.move(to: plot(series[0]))
        var index = step
        while index < series.count {
            path.line(to: plot(series[index]))
            index += step
        }
        path.line(to: plot(series[series.count - 1]))
        color.setStroke()
        path.lineWidth = 1.15
        path.stroke()
    }

    private func fitTrajectory() {
        let all = trajectory + secondaryTrajectory
        guard let first = all.first else {
            center = .zero
            scale = 1
            return
        }
        var minX = first.x
        var maxX = first.x
        var minY = first.y
        var maxY = first.y
        for point in all {
            minX = min(minX, point.x)
            maxX = max(maxX, point.x)
            minY = min(minY, point.y)
            maxY = max(maxY, point.y)
        }
        center = CGPoint(x: (minX + maxX) / 2, y: (minY + maxY) / 2)
        let width = max(maxX - minX, 1)
        let height = max(maxY - minY, 1)
        scale = min(plotWidth / CGFloat(width), plotHeight / CGFloat(height)) * 0.82
    }

    private func drawFrame(xTicks: [Double], yTicks: [Double], xPix: (Double) -> CGFloat, yPix: (Double) -> CGFloat) {
        let font = NSFont.monospacedSystemFont(ofSize: 10, weight: .regular)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: Ink.muted]
        Ink.line.setStroke()
        for tick in xTicks {
            let x = xPix(tick)
            let grid = NSBezierPath()
            grid.move(to: NSPoint(x: x, y: plotTop))
            grid.line(to: NSPoint(x: x, y: plotTop + plotHeight))
            grid.lineWidth = 0.5
            grid.stroke()
            let label = String(format: "%.2f", tick) as NSString
            label.draw(at: NSPoint(x: x - 16, y: plotTop + plotHeight + 4), withAttributes: attrs)
        }
        for tick in yTicks {
            let y = yPix(tick)
            let grid = NSBezierPath()
            grid.move(to: NSPoint(x: plotLeft, y: y))
            grid.line(to: NSPoint(x: plotLeft + plotWidth, y: y))
            grid.lineWidth = tick == 0 ? 0.8 : 0.5
            grid.stroke()
            let label = compact(tick) as NSString
            label.draw(at: NSPoint(x: 4, y: y - 6), withAttributes: attrs)
        }
        Ink.line.setStroke()
        let box = NSBezierPath(rect: NSRect(x: plotLeft, y: plotTop, width: plotWidth, height: plotHeight))
        box.lineWidth = 1
        box.stroke()
    }

    private func timeTicks() -> [Double] {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return [range.lowerBound] }
        let step = niceStep(span / 4)
        var ticks: [Double] = []
        var value = (range.lowerBound / step).rounded(.up) * step
        while value <= range.upperBound && ticks.count < 6 {
            ticks.append(value)
            value += step
        }
        return ticks
    }

    private func valueTicks(_ lower: Double, _ upper: Double) -> [Double] {
        let span = max(upper - lower, 0.001)
        let step = niceStep(span / 4)
        var ticks: [Double] = []
        var value = (lower / step).rounded(.down) * step
        while value <= upper + step * 0.01 && ticks.count < 6 {
            if value >= lower - step * 0.01 { ticks.append(value) }
            value += step
        }
        if !ticks.contains(where: { abs($0) < step * 0.01 }) && lower <= 0 && upper >= 0 {
            ticks.append(0)
        }
        return ticks
    }

    private func niceStep(_ raw: Double) -> Double {
        guard raw > 0, raw.isFinite else { return 1 }
        let power = pow(10, floor(log10(raw)))
        let fraction = raw / power
        let nice: Double
        if fraction < 1.5 { nice = 1 }
        else if fraction < 3.5 { nice = 2 }
        else if fraction < 7.5 { nice = 5 }
        else { nice = 10 }
        return nice * power
    }

    private func compact(_ value: Double) -> String {
        if abs(value) >= 100 { return String(format: "%.0f", value) }
        if abs(value) >= 10 { return String(format: "%.1f", value) }
        return String(format: "%.2f", value)
    }

    private func drawEmpty() {
        let text = "没有可画的点" as NSString
        text.draw(at: NSPoint(x: plotLeft + 8, y: plotTop + 8), withAttributes: [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: Ink.muted,
        ])
    }
}

enum Ink {
    static let panel = NSColor(srgbRed: 0x17 / 255, green: 0x1B / 255, blue: 0x20 / 255, alpha: 1)
    static let line = NSColor(srgbRed: 0x2A / 255, green: 0x30 / 255, blue: 0x38 / 255, alpha: 1)
    static let brass = NSColor(srgbRed: 0xD7 / 255, green: 0xA1 / 255, blue: 0x5A / 255, alpha: 1)
    static let steel = NSColor(srgbRed: 0x8A / 255, green: 0xA0 / 255, blue: 0xA8 / 255, alpha: 1)
    static let muted = NSColor(srgbRed: 0x8D / 255, green: 0x86 / 255, blue: 0x78 / 255, alpha: 1)
    static let mark = NSColor(srgbRed: 0xC4 / 255, green: 0x5C / 255, blue: 0x26 / 255, alpha: 1)
}

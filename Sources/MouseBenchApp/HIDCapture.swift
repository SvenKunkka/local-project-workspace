import Foundation
import IOKit
import IOKit.hid
import IOKit.hidsystem
import MouseBenchCore

/// IOHID 输入报告回调。时间戳在回调的第一行用 mach_absolute_time 取得，再换算成纳秒。
private func hidReportCallback(
    _ context: UnsafeMutableRawPointer?,
    _ result: IOReturn,
    _ sender: UnsafeMutableRawPointer?,
    _ type: IOHIDReportType,
    _ reportID: UInt32,
    _ report: UnsafeMutablePointer<UInt8>,
    _ length: CFIndex
) {
    let ticks = mach_absolute_time()
    guard result == kIOReturnSuccess, let context, length > 0 else { return }
    let slot = Unmanaged<HIDDeviceSlot>.fromOpaque(context).takeUnretainedValue()
    let count = min(Int(length), slot.capacity)
    let bytes = Array(UnsafeBufferPointer(start: report, count: count))
    let parsed = slot.parse(bytes, reportID: reportID)
    guard let parsed else {
        slot.capture.noteUnparsed()
        return
    }
    slot.capture.append(HIDReport(
        timeNs: slot.capture.nanoseconds(ticks),
        dx: parsed.dx,
        dy: parsed.dy,
        wheel: parsed.wheel,
        buttons: parsed.buttons,
        deviceName: slot.name,
        vendorID: slot.vendor,
        productID: slot.product,
        transport: slot.transport,
        deviceKey: slot.key
    ))
}

private func hidMatchedCallback(
    _ context: UnsafeMutableRawPointer?,
    _ result: IOReturn,
    _ sender: UnsafeMutableRawPointer?,
    _ device: IOHIDDevice
) {
    guard result == kIOReturnSuccess, let context else { return }
    let capture = Unmanaged<HIDCapture>.fromOpaque(context).takeUnretainedValue()
    capture.attach(device)
}

private final class HIDDeviceSlot {
    let name: String
    let vendor: UInt16
    let product: UInt16
    let transport: Transport
    let key: String
    let layouts: [HIDReportLayout]
    let capture: HIDCapture
    let buffer: UnsafeMutablePointer<UInt8>
    let capacity: Int

    init(name: String, vendor: UInt16, product: UInt16, transport: Transport, key: String, layouts: [HIDReportLayout], capture: HIDCapture) {
        self.name = name
        self.vendor = vendor
        self.product = product
        self.transport = transport
        self.key = key
        self.layouts = layouts
        self.capture = capture
        capacity = 128
        buffer = .allocate(capacity: 128)
        buffer.initialize(repeating: 0, count: 128)
    }

    deinit {
        buffer.deinitialize(count: capacity)
        buffer.deallocate()
    }

    func parse(_ bytes: [UInt8], reportID: UInt32) -> ParsedMouseReport? {
        if let layout = layouts.first(where: { $0.reportID == Int(reportID) }) ?? layouts.first(where: { $0.reportID == 0 }),
           let parsed = layout.parse(bytes) {
            return parsed
        }
        if layouts.isEmpty {
            return HIDDescriptorDecoder.fallback(bytes: bytes)
        }
        return nil
    }
}

/// 在独立线程的 run loop 上收 HID。界面每 50 ms 来取一批，取的时刻不改已经记下的时间。
final class HIDCapture {
    private let lock = NSLock()
    private var pending: [HIDReport] = []
    private var unparsed = 0
    private var slots: [HIDDeviceSlot] = []
    private var manager: IOHIDManager?
    private var runLoop: CFRunLoop?
    private var thread: Thread?
    private var timebase = mach_timebase_info_data_t(numer: 1, denom: 1)
    private var running = false
    private let stopped = DispatchSemaphore(value: 0)

    func nanoseconds(_ ticks: UInt64) -> Int64 {
        let numer = UInt64(timebase.numer)
        let denom = UInt64(max(timebase.denom, 1))
        return Int64(ticks &* numer / denom)
    }

    func append(_ report: HIDReport) {
        lock.lock()
        pending.append(report)
        lock.unlock()
    }

    func noteUnparsed() {
        lock.lock()
        unparsed += 1
        lock.unlock()
    }

    func drain() -> (reports: [HIDReport], unparsed: Int) {
        lock.lock()
        let batch = pending
        pending.removeAll(keepingCapacity: true)
        let count = unparsed
        unparsed = 0
        lock.unlock()
        return (batch, count)
    }

    /// 只在使用者点击开始采集时调用。这里才会向系统申请输入监控。
    func start() -> String? {
        if running { return nil }
        mach_timebase_info(&timebase)
        let allowed = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        if !allowed {
            return "系统没有给出输入监控权限。打开系统设置 → 隐私与安全性 → 输入监控，勾选 MouseBench 后再开始采集。"
        }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        self.manager = manager
        let matches: [[String: Any]] = [
            [
                kIOHIDDeviceUsagePageKey as String: kHIDPage_GenericDesktop,
                kIOHIDDeviceUsageKey as String: kHIDUsage_GD_Mouse,
            ],
            [
                kIOHIDDeviceUsagePageKey as String: kHIDPage_GenericDesktop,
                kIOHIDDeviceUsageKey as String: kHIDUsage_GD_Pointer,
            ],
        ]
        IOHIDManagerSetDeviceMatchingMultiple(manager, matches as CFArray)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, hidMatchedCallback, context)

        let ready = DispatchSemaphore(value: 0)
        var openCode: IOReturn = kIOReturnSuccess
        thread = Thread {
            guard let loop = CFRunLoopGetCurrent() else {
                ready.signal()
                self.stopped.signal()
                return
            }
            self.runLoop = loop
            IOHIDManagerScheduleWithRunLoop(manager, loop, CFRunLoopMode.defaultMode.rawValue)
            openCode = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            ready.signal()
            if openCode == kIOReturnSuccess {
                CFRunLoopRun()
            }
            IOHIDManagerUnscheduleFromRunLoop(manager, loop, CFRunLoopMode.defaultMode.rawValue)
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            self.stopped.signal()
        }
        thread?.name = "MouseBench HID"
        thread?.start()
        ready.wait()
        if openCode != kIOReturnSuccess {
            running = false
            return "采集没有打开（IOReturn \(openCode)）。若是权限，到系统设置的输入监控里勾选 MouseBench。"
        }
        running = true
        return nil
    }

    func stop() {
        guard running, let loop = runLoop else { return }
        running = false
        CFRunLoopPerformBlock(loop, CFRunLoopMode.defaultMode.rawValue) {
            CFRunLoopStop(loop)
        }
        CFRunLoopWakeUp(loop)
        _ = stopped.wait(timeout: .now() + 1)
        slots.removeAll()
        manager = nil
        runLoop = nil
    }

    func attach(_ device: IOHIDDevice) {
        let name = (IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String) ?? "鼠标"
        let vendor = (IOHIDDeviceGetProperty(device, kIOHIDVendorIDKey as CFString) as? NSNumber)?.uint16Value ?? 0
        let product = (IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? NSNumber)?.uint16Value ?? 0
        let location = (IOHIDDeviceGetProperty(device, kIOHIDLocationIDKey as CFString) as? NSNumber)?.uint32Value ?? 0
        let transportRaw = IOHIDDeviceGetProperty(device, kIOHIDTransportKey as CFString) as? String
        let key = String(format: "%04X:%04X:%08X", vendor, product, location)
        if slots.contains(where: { $0.key == key }) { return }
        var layouts: [HIDReportLayout] = []
        if let data = IOHIDDeviceGetProperty(device, kIOHIDReportDescriptorKey as CFString) as? Data {
            layouts = HIDDescriptorDecoder.layouts(from: [UInt8](data))
        }
        let slot = HIDDeviceSlot(
            name: name,
            vendor: vendor,
            product: product,
            transport: Transport.from(systemValue: transportRaw),
            key: key,
            layouts: layouts,
            capture: self
        )
        slots.append(slot)
        IOHIDDeviceRegisterInputReportCallback(
            device,
            slot.buffer,
            slot.capacity,
            hidReportCallback,
            Unmanaged.passUnretained(slot).toOpaque()
        )
    }
}

import Foundation
import IOKit.hid

/// Enumerate registry metadata only. No device open, input callbacks or HID reports.
@MainActor
final class HIDManager {
    private let manager = IOHIDManagerCreate(
        kCFAllocatorDefault, IOHIDManagerOptions.independentDevices.rawValue)
    private var listener: (@MainActor ([KeyboardDevice]) -> Void)?
    private var previous: [KeyboardDevice]?

    func start(_ onChange: @escaping @MainActor ([KeyboardDevice]) -> Void) {
        guard listener == nil else { return }
        listener = onChange
        let context = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOHIDDeviceCallback = { context, _, _, _ in
            guard let context else { return }
            let owner = Unmanaged<HIDManager>.fromOpaque(context).takeUnretainedValue()
            Task { @MainActor in owner.refresh() }
        }
        IOHIDManagerRegisterDeviceMatchingCallback(manager, callback, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, callback, context)
        let matches = KeyboardDevice.Transport.allCases.map { ["Transport": $0.rawValue] }
        IOHIDManagerSetDeviceMatchingMultiple(manager, matches as CFArray)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        refresh()
    }

    isolated deinit {
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
    }

    private func refresh() {
        let devices = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>) ?? []
        let list = devices.compactMap { snapshot($0) }.sorted { $0.id < $1.id }
        if previous != list {
            previous = list
            listener?(list)
        }
    }

    private func snapshot(_ device: IOHIDDevice) -> KeyboardDevice? {
        func property(_ key: String) -> Any? { IOHIDDeviceGetProperty(device, key as CFString) }
        func number(_ key: String) -> Int? { (property(key) as? NSNumber)?.intValue }
        guard let vid = number("VendorID"), let pid = number("ProductID"),
            let name = property("Transport") as? String,
            let transport = KeyboardDevice.Transport(rawValue: name)
        else { return nil }
        let pairs = property("DeviceUsagePairs") as? [[String: Int]] ?? []
        var usages = pairs.compactMap { pair -> KeyboardDevice.Usage? in
            guard let page = pair["DeviceUsagePage"], let usage = pair["DeviceUsage"] else { return nil }
            return .init(page: page, usage: usage)
        }
        if let page = number("PrimaryUsagePage"), let usage = number("PrimaryUsage") {
            let primary = KeyboardDevice.Usage(page: page, usage: usage)
            if !usages.contains(primary) { usages.append(primary) }
        }
        guard
            usages.contains(.init(page: 1, usage: 6)) || usages.contains(.init(page: 0xff02, usage: 2))
                || (vid == 0x05ac && pid == 0x024f) || (vid == 0x3554 && pid == 0xf800)
        else { return nil }
        let service = IOHIDDeviceGetService(device)
        var id: UInt64 = 0
        IORegistryEntryGetRegistryEntryID(service, &id)
        let flags = IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
        let interface: NSNumber? = transport == .usb
            ? IORegistryEntrySearchCFProperty(
                service, kIOServicePlane, "bInterfaceNumber" as CFString,
                kCFAllocatorDefault, flags) as? NSNumber : nil
        let firmware = property("FirmwareVersion")
        return KeyboardDevice(
            id: id, vendorID: vid, productID: pid, product: property("Product") as? String,
            manufacturer: property("Manufacturer") as? String,
            firmware: firmware as? String ?? (firmware as? NSNumber)?.stringValue,
            usbInterface: interface?.intValue, usages: usages,
            descriptor: property("ReportDescriptor") as? Data,
            transport: transport, versionNumber: number("VersionNumber"))
    }
}

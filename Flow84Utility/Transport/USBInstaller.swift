// Adapted from the local USB trial using lofree-flow-via (see THIRD_PARTY_LICENSE.txt).
import Foundation
import IOKit.hid

struct Stop: LocalizedError, CustomStringConvertible {
    let description: String
    var errorDescription: String? { description }
    init(_ s: String) { description = s }
}

struct Endpoint {
    let device: IOHIDDevice
    let info: KeyboardDevice
    let location: Int
    init?(_ d: IOHIDDevice) {
        func prop(_ key: String) -> Any? { IOHIDDeviceGetProperty(d, key as CFString) }
        guard prop("Transport") as? String == "USB",
            let v = prop("VendorID") as? Int, let p = prop("ProductID") as? Int,
            (v == 0x5ac && p == 0x24f) || (v == 0x3554 && p == 0xf800)
        else { return nil }
        let pairs = prop("DeviceUsagePairs") as? [[String: Int]] ?? []
        var usages = pairs.compactMap { pair -> KeyboardDevice.Usage? in
            guard let a = pair["DeviceUsagePage"], let b = pair["DeviceUsage"] else { return nil }
            return .init(page: a, usage: b)
        }
        if let a = prop("PrimaryUsagePage") as? Int, let b = prop("PrimaryUsage") as? Int {
            usages.append(.init(page: a, usage: b))
        }
        guard usages.contains(.init(page: 0xff02, usage: 2)) else { return nil }
        let service = IOHIDDeviceGetService(d)
        var id: UInt64 = 0
        IORegistryEntryGetRegistryEntryID(service, &id)
        let interface =
            IORegistryEntrySearchCFProperty(
                service, kIOServicePlane, "bInterfaceNumber" as CFString, kCFAllocatorDefault,
                IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)) as? Int
        let version = prop("FirmwareVersion")
        info = KeyboardDevice(
            id: id, vendorID: v, productID: p, product: prop("Product") as? String,
            manufacturer: prop("Manufacturer") as? String,
            firmware: version as? String ?? (version as? NSNumber)?.stringValue, usbInterface: interface,
            usages: usages,
            descriptor: prop("ReportDescriptor") as? Data, transport: .usb,
            versionNumber: prop("VersionNumber") as? Int)
        device = d
        location = prop("LocationID") as? Int ?? 0
    }
    static func find() throws -> Endpoint? {
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOHIDManagerOptions.independentDevices.rawValue)
        IOHIDManagerSetDeviceMatching(mgr, ["Transport": "USB"] as CFDictionary)
        let endpoints = ((IOHIDManagerCopyDevices(mgr) as? Set<IOHIDDevice>) ?? []).compactMap(Endpoint.init)
        guard endpoints.count <= 1 else { throw Stop("multiple USB vendor interfaces") }
        return endpoints.first
    }
    func verifyNormal() throws {
        guard info.eligibleForInstall, location > 0, info.id != 0 else {
            throw Stop("USB device/version not verified")
        }
    }
}
func requireOK(_ status: IOReturn, _ what: String) throws {
    if status != kIOReturnSuccess { throw Stop(what + String(format: " 0x%08x", status)) }
}
struct BeforeTransferError: LocalizedError {
    let errorDescription: String?
    init(_ cause: Error) { errorDescription = cause.localizedDescription }
}

struct USBInstaller: Sendable {
    static func checkOpen(_ status: IOReturn, mode: String) throws {
        if status == kIOReturnNotPermitted {
            throw Stop("macOS가 USB 접근을 거부했습니다. (\(mode) · 0xe00002e2)")
        }
        try requireOK(status, "open " + mode)
    }

    let port: Int
    let originalRegistry: UInt64

    static func capture(id: UInt64) throws -> Self {
        guard let endpoint = try Endpoint.find(), endpoint.info.id == id else { throw Stop("USB 연결이 변경되었습니다.") }
        let session = Self(port: endpoint.location, originalRegistry: id)
        try session.checkNormal(endpoint)
        try checkOpen(IOHIDDeviceOpen(endpoint.device, 0), mode: "일반 모드")
        IOHIDDeviceClose(endpoint.device, 0)
        return session
    }

    func install(stock: Data, option: SleepTimeout, progress: (Double) -> Void) throws -> UInt64 {
        var uploading = false
        do {
            let image = try FirmwareImage(stock: stock, option: option)
            let reports = try UpdatePacketBuilder.reports(for: image)
            guard reports.count == 4381 else { throw Stop("패킷 수 오류") }
            var mock = MockTransport()
            try UpdateSimulation.run(image, transport: &mock)
            guard let device = try Endpoint.find() else { throw Stop("USB 연결을 확인하세요.") }
            try enter(device, stock: stock)
            try transfer(waitFor(.bootloader), reports, beforeUpload: {
                InstallationHistory.markPending()
                uploading = true
            }, progress: progress)
        } catch {
            if !uploading { throw BeforeTransferError(error) }
            throw error
        }
        let returned = try waitFor(.normal)
        try checkNormal(returned)
        return returned.info.id
    }

    func checkNormal(_ e: Endpoint) throws {
        try e.verifyNormal()
        guard e.info.manufacturer == "Compx", e.info.usbInterface == 1, e.location == port,
            IOHIDDeviceGetProperty(e.device, "MaxOutputReportSize" as CFString) as? Int == 17
        else { throw Stop("wrong port/interface") }
    }
    func waitFor(_ mode: DeviceMode) throws -> Endpoint {
        let end = ContinuousClock.now + .seconds(25)
        while ContinuousClock.now < end {
            if let e = try Endpoint.find(), e.info.mode == mode {
                guard e.location == port, e.info.id != 0, e.info.id != originalRegistry else {
                    throw Stop("device changed USB ports or stale handle")
                }
                return e
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        throw Stop("USB enumeration timeout: " + mode.rawValue)
    }
    func setReport(_ e: Endpoint, _ packet: Data) throws {
        let rc = packet.withUnsafeBytes { buf in
            IOHIDDeviceSetReport(
                e.device, kIOHIDReportTypeOutput, CFIndex(packet[0]),
                buf.bindMemory(to: UInt8.self).baseAddress!, packet.count)
        }
        try requireOK(rc, "setReport")
    }
    func enter(_ e: Endpoint, stock: Data) throws {
        try checkNormal(e)
        let command = Data(stock[0x199..<0x1aa])
        guard e.info.id == originalRegistry, command == Data([8, 13]) + Data(count: 14) + Data([0x40]),
            command.reduce(UInt8(0), &+) == 0x55
        else { throw Stop("identity or command mismatch") }
        try Self.checkOpen(IOHIDDeviceOpen(e.device, 0), mode: "일반 모드")
        defer { IOHIDDeviceClose(e.device, 0) }
        try setReport(e, command)
    }
    final class InputQueue {
        var packets = [Data]()
        var error: Stop?
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 512)
        deinit { buffer.deallocate() }
        func start(_ device: IOHIDDevice) {
            IOHIDDeviceRegisterInputReportCallback(
                device, buffer, 512,
                { context, rc, _, _, rid, bytes, count in
                    guard let context else { return }
                    let q = Unmanaged<InputQueue>.fromOpaque(context).takeUnretainedValue()
                    guard rc == kIOReturnSuccess, count > 0, count <= 512, q.packets.count < 256 else {
                        q.error = Stop("USB input error")
                        return
                    }
                    var packet = Data(bytes: bytes, count: count)
                    if (rid == 6 && count == 48) || (rid == 0xb0 && count == 2) {
                        packet.insert(UInt8(rid), at: 0)
                    }
                    q.packets.append(packet)
                }, Unmanaged.passUnretained(self).toOpaque())
            IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
        }
        func next(_ end: ContinuousClock.Instant) throws -> BootResponse {
            while ContinuousClock.now < end {
                if !packets.isEmpty {
                    let packet = packets.removeFirst()
                    do {
                        let response = try BootResponse.decode(packet)
                        return response
                    } catch {
                        throw Stop(
                            "invalid boot response: \(packet.prefix(8).map{String(format:"%02x",$0)}), length \(packet.count)"
                        )
                    }
                }
                if let error { throw error }
                CFRunLoopRunInMode(.defaultMode, 0.025, true)
            }
            throw Stop("USB response timeout")
        }
    }

    static func upload(
        _ packets: [Data], send: (Data) throws -> Void,
        receive: (ContinuousClock.Instant) throws -> BootResponse, progress: (Double) -> Void = { _ in }
    ) throws {
        guard packets.count == 4381 else { throw Stop("invalid report count") }
        try send(packets[0])
        let prepEnd = ContinuousClock.now + .seconds(10)
        ready: while true {
            switch try receive(prepEnd) {
            case .state(1, 1), .state(2, 1): break ready
            case .state(1, _), .state(2, _), .prepare, .unrelated: continue
            default: throw Stop("unexpected prepare state")
            }
        }
        for i in 1..<packets.count {
            let p = packets[i]
            try send(p)
            var retries = 0
            let end = ContinuousClock.now + .seconds(10)
            ack: while true {
                switch try receive(end) {
                case .echo(let response):
                    if response == p { break ack }
                    guard retries < 8 else { throw Stop("echo mismatch at \(i)") }
                    retries += 1
                    try send(p)
                case .state(136, _):
                    guard i == packets.count - 1 else { throw Stop("early success") }
                    return
                case .state(5, _):
                    guard i == packets.count - 1 else { throw Stop("premature check") }
                case .unrelated, .prepare, .state(1, _), .state(2, _): continue
                default: throw Stop("unexpected packet state")
                }
            }
            if i % 50 == 0 { progress(Double(i) / Double(packets.count)) }
        }
        let end = ContinuousClock.now + .seconds(10)
        while true {
            switch try receive(end) {
            case .state(136, _): return
            case .state(5, _), .unrelated: continue
            default: throw Stop("missing final success")
            }
        }
    }

    func transfer(_ e: Endpoint, _ reports: [Data], beforeUpload: () -> Void, progress: (Double) -> Void) throws {
        guard e.info.mode == .bootloader, e.location == port,
            IOHIDDeviceGetProperty(e.device, "MaxOutputReportSize" as CFString) as? Int == 49
        else { throw Stop("bootloader mismatch") }
        try Self.checkOpen(IOHIDDeviceOpen(e.device, 0), mode: "부트로더")
        let input = InputQueue()
        input.start(e.device)
        defer {
            IOHIDDeviceRegisterInputReportCallback(e.device, input.buffer, 512, nil, nil)
            IOHIDDeviceUnscheduleFromRunLoop(
                e.device, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
            IOHIDDeviceClose(e.device, 0)
            withExtendedLifetime(input) {}
        }
        beforeUpload()
        try Self.upload(
            reports,
            send: { packet in
                guard packet.count == 49, packet[0] == 6, [0xb0, 0xb1].contains(packet[1]) else {
                    throw Stop("invalid output")
                }
                try setReport(e, packet)
            }, receive: input.next, progress: progress)
    }
}

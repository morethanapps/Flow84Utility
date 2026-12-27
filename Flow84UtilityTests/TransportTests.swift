import Foundation
import Testing

struct TransportTests {
    @Test func packetRoundTrip() throws {
        let image = try Fixtures.make()
        let reports = try UpdatePacketBuilder.reports(for: image)
        try #require(reports.count == 4381)
        #expect(reports[0] == image.data[0x1d9..<0x20a])
        #expect(reports[0].prefix(2) == Data([6, 0xb0]))
        var joined = Data()
        var payload = Data()
        for (index, packet) in reports.enumerated() {
            joined.append(packet)
            guard index > 0 else { continue }
            guard packet.count == 49, packet[0] == 6, packet[1] == 0xb1,
                packet[2] == (index == 4380 ? 0xc1 : 0xc0),
                packet[3] == (index == 4380 ? 16 : 32),
                packet.word(5, bigEndian: true) == 8192 + payload.count
            else {
                Issue.record("패킷 \(index) 형식 오류")
                return
            }
            payload.append(packet[17..<17 + Int(packet[3])])
        }
        #expect(payload == image.data[8192...])
        #expect(reports.last?.suffix(16) == Data(repeating: 0xff, count: 16))
        #expect(joined.sha256 == "29304eed0279db24a86332f0fb905cd40a4127d0fbad4de1d8c03cb62896e2b0")
    }

    @Test(arguments: [SleepTimeout.stock, .hour])
    func successAndRestore(_ option: SleepTimeout) throws {
        let image = try Fixtures.make(option)
        var mock = MockTransport()
        var progress: [Double] = []
        try UpdateSimulation.run(image, transport: &mock) { progress.append($0) }
        #expect(progress == progress.sorted())
        #expect(progress.last == 1)
        #expect(mock.sent == 4381)
    }

    @Test func failures() throws {
        let image = try Fixtures.make()
        for (fault, expected): (MockTransport.Fault, TransferError) in [
            (.wrongIdentity, .identity), (.silence, .timeout), (.badEcho, .echo),
            (.prematureSuccess, .order), (.error, .rejected), (.missingSuccess, .timeout),
        ] {
            var mock = MockTransport(fault: fault)
            #expect(throws: expected) { try UpdateSimulation.run(image, transport: &mock) }
            if fault == .badEcho { #expect(mock.sent == 10) }
            if fault == .wrongIdentity { #expect(mock.sent == 0) }
        }
        #expect(throws: TransferError.response) { try BootResponse.decode(Data()) }
        #expect(throws: TransferError.response) { try BootResponse.decode(Data(count: 49)) }
        #expect(try BootResponse.decode(Data([0xb0, 0, 0])) == .unrelated)
    }

    @Test func identities() throws {
        let stock = try Fixtures.stock()
        let normal = KeyboardDevice(
            id: 1, vendorID: 0x05ac, productID: 0x024f, product: "Flow84@Lofree",
            usbInterface: 1, usages: [.init(page: 0xff02, usage: 2)],
            descriptor: Data(stock[0x22819..<0x22883]))
        #expect(normal.mode == .normal)
        #expect(normal.firmware == nil)
        var apple = normal
        apple.product = "Magic Keyboard"
        #expect(apple.mode == .unknown)
        apple = normal
        apple.usages = [.init(page: 1, usage: 6)]
        #expect(apple.mode == .unknown)
        apple = normal
        apple.usbInterface = 2
        #expect(apple.mode == .unknown)
        apple = normal
        apple.descriptor = nil
        #expect(apple.mode == .unknown)
        apple.descriptor = Data(stock[0x227cc..<0x22819])
        #expect(apple.mode == .unknown)
        #expect(DeviceInventory(devices: [normal, normal]).selected == nil)
        #expect(DeviceInventory(devices: [apple, normal]).selected == normal)
        var boot = normal
        boot.vendorID = 0x3554
        boot.productID = 0xf800
        #expect(boot.mode == .unknown)
        let hex =
            "0602ff0902a1018506150026ff00750895300902810009029100c0050c0901a10185b01500263c0219002a3c02751095018100c0"
        boot.descriptor = Data(
            stride(from: 0, to: hex.count, by: 2).compactMap { UInt8(hex.dropFirst($0).prefix(2), radix: 16) })
        #expect(boot.mode == .bootloader)
    }
}

struct BluetoothTests {
    // Report layout from the connected Flow84, without pairing or other per-device data.
    private func keyboard() -> KeyboardDevice {
        let hex = """
            05010906a1018501050719e029e7150025017501950881029501750881019505750826ff00050719002aff008100
            05ff0903750895018102950575010508190129059102950175039101c0050c0901a1018503150026140519002a14
            05751095018100c005010980a1018504198129832501950375018102950175058101c005010902a10185050901a1
            000509190129051500250195057501810295017503810105010930093116018026ff7f7510950281060938158125
            7f750895018106050c0a380295018106c0c005010906a10185020507150025011900299f95a075018102c0
            """.filter { !$0.isWhitespace }
        let descriptor = Data(
            stride(from: 0, to: hex.count, by: 2).compactMap { UInt8(hex.dropFirst($0).prefix(2), radix: 16) })
        return KeyboardDevice(
            id: 2, vendorID: 0x05ac, productID: 0x024f, product: "Flow84@Lofree",
            manufacturer: "BEKEN", usages: [.init(page: 1, usage: 6)], descriptor: descriptor,
            transport: .bluetoothLE, versionNumber: 594)
    }

    @Test func flow84ConnectionAndVersion() {
        var ble = keyboard()
        #expect(ble.mode == .normal)
        #expect(ble.firmwareLabel == "v2.52 (추정)")
        #expect(ble.details.contains("594 (0x0252)"))
        #expect(!ble.details.contains("USB IF"))
        var inventory = DeviceInventory(devices: [ble])
        #expect(inventory.status == "Bluetooth LE 연결됨")
        inventory.devices.removeAll()
        #expect(inventory.selected == nil)
        #expect(inventory.status == "연결 안 됨")
        ble.transport = .bluetooth
        inventory.devices.append(ble)
        #expect(inventory.status == "Bluetooth 연결됨")
        #expect(inventory.selected?.firmwareLabel == "v2.52 (추정)")
    }

    @Test func versionSources() {
        var ble = keyboard()
        ble.firmware = "3.00"
        #expect(ble.firmwareLabel == "3.00")
        #expect(!ble.details.contains("추정"))
        ble.firmware = nil
        ble.versionNumber = 0x0300
        #expect(ble.firmwareLabel == "확인 불가")
        #expect(ble.details.contains("0x0300"))
        ble.versionNumber = nil
        #expect(ble.firmwareLabel == "확인 불가")
        #expect(ble.mode == .normal)
    }

    @Test func rejectLookalikes() {
        let genuine = keyboard()
        var other = genuine
        other.product = "Magic Keyboard"
        #expect(other.mode == .unknown)
        #expect(other.firmwareLabel == "확인 불가")
        other = genuine
        other.manufacturer = "Apple"
        #expect(other.mode == .unknown)
        other = genuine
        other.usages = [.init(page: 1, usage: 2)]
        #expect(other.mode == .unknown)
        other = genuine
        other.descriptor?.append(0)
        #expect(other.mode == .unknown)
        other.descriptor = nil
        #expect(other.mode == .unknown)
        other = genuine
        other.transport = .usb
        #expect(other.mode == .unknown)
        other = genuine
        other.vendorID = 0x3554
        other.productID = 0xf800
        #expect(other.mode == .unknown)
    }

    @Test func mixedTransports() throws {
        let stock = try Fixtures.stock()
        let usb = KeyboardDevice(
            id: 1, vendorID: 0x05ac, productID: 0x024f, product: "Flow84@Lofree",
            usbInterface: 1, usages: [.init(page: 0xff02, usage: 2)],
            descriptor: Data(stock[0x22819..<0x22883]), versionNumber: 594)
        #expect(usb.mode == .normal)
        #expect(usb.firmwareLabel == "확인 불가")
        var candidate = usb
        #expect(!candidate.eligibleForInstall)
        candidate.manufacturer = "Compx"
        #expect(candidate.eligibleForInstall)
        candidate.firmware = "3.00"
        #expect(!candidate.eligibleForInstall)
        candidate.firmware = nil
        candidate.versionNumber = 0x253
        #expect(!candidate.eligibleForInstall)
        let inventory = DeviceInventory(devices: [usb, keyboard()])
        #expect(inventory.selected == nil)
        #expect(inventory.status.contains("선택 보류"))
    }

    @Test func compatibilityAndActionAgree() throws {
        let stock = try Fixtures.stock()
        var usb = KeyboardDevice(
            id: 1, vendorID: 0x05ac, productID: 0x024f, product: "Flow84@Lofree",
            manufacturer: "Compx", usbInterface: 1, usages: [.init(page: 0xff02, usage: 2)],
            descriptor: Data(stock[0x22819..<0x22883]), versionNumber: 594)
        func check(_ devices: [KeyboardDevice], _ expected: Compatibility) {
            let inventory = DeviceInventory(devices: devices)
            #expect(inventory.compatibility == expected)
            #expect(inventory.installTarget == (expected == .ready ? 1 : nil))
        }
        check([], .disconnected)
        check([usb], .ready)
        check([keyboard()], .wireless)
        check([usb, keyboard()], .multiple)
        usb.firmware = "2.53"
        check([usb], .wrongVersion)
        usb.firmware = nil
        usb.versionNumber = 0x253
        check([usb], .wrongVersion)
        usb.versionNumber = nil
        check([usb], .unknown)
        usb.descriptor = nil
        check([usb], .unknown)
        var other = keyboard()
        other.product = "Another Keyboard"
        check([other], .unsupported)
    }
}

struct USBAccessTests {
    @Test func accessDeniedBeforeTransfer() throws {
        try USBInstaller.checkOpen(0, mode: "일반 모드")
        do {
            try USBInstaller.checkOpen(Int32(bitPattern: 0xe00002e2), mode: "일반 모드")
            Issue.record("Access denial must stop installation")
        } catch {
            #expect(error.localizedDescription.contains("USB 접근을 거부"))
        }
        let session = USBInstaller(port: 0, originalRegistry: 0)
        #expect(throws: BeforeTransferError.self) {
            try session.install(stock: Data(), option: .hour) { _ in }
        }
    }
}

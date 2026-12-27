import Foundation
import Testing

enum Fixtures {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    static let stockURL = root.appending(path: "Reference/lofree-flow-via/stock/CompxUpgradeBinFile.bin")
    static func stock() throws -> Data { try LocalFile.load(stockURL) }
    static func make(_ option: SleepTimeout = .hour) throws -> FirmwareImage {
        try FirmwareImage(stock: stock(), option: option)
    }
}

struct FirmwareTests {
    @Test func original() throws {
        let stock = try Fixtures.stock()
        #expect(stock.count == 148336)
        #expect(stock.sha256 == SleepTimeout.stock.expectedHash)
        #expect(stock[8192...].sha256 == FirmwareValidator.payloadHash)
        #expect(stock.word(0) == 0x5555_274b)
        #expect(FirmwareValidator.checksum(stock) == 0x5555_274b)
        #expect(FirmwareValidator.imageCRC(stock) == 0xba16_5961)
        #expect(CRC32.standard("123456789".utf8) == 0xcbf4_3926)
        let result = try Fixtures.make(.stock)
        #expect(result.data == stock)
        #expect(result.changes.isEmpty)
    }

    @Test func rejectionReasons() throws {
        let stock = try Fixtures.stock()
        for (index, reason): (Int, FirmwareError) in [
            (0, .checksum), (4, .header), (8, .header), (12, .header), (0x17, .header),
            (0x1de, .header), (0x217, .header), (0x21e, .header), (0x23d12, .version),
            (0x1fff, .digest), (0x2200, .crc),
        ] {
            var bad = stock
            bad[index] ^= 1
            #expect(throws: reason) { try FirmwareValidator.validate(bad, as: .stock) }
        }
        for bad in [Data(), Data(stock.dropLast()), stock + Data([0])] {
            #expect(throws: FirmwareError.size) { try FirmwareValidator.validate(bad, as: .stock) }
        }
        #expect(throws: FirmwareError.timer) {
            try FirmwareValidator.validate(Fixtures.make().data, as: .stock)
        }
    }

    @Test func rejectResealedChange() throws {
        let stock = try Fixtures.stock()
        var other = stock
        other[0x22819] ^= 1
        other.put(FirmwareValidator.imageCRC(other), at: 0x1e2, bigEndian: true)
        other.put(FirmwareValidator.checksum(other), at: 0)
        #expect(throws: FirmwareError.changes) { try FirmwareImage.diff(stock, other) }
        #expect(throws: FirmwareError.digest) { try FirmwareValidator.validate(other, as: .stock) }
    }

    @Test(arguments: SleepTimeout.presets)
    func timer(_ option: SleepTimeout) throws {
        let ticks: [SleepTimeout: UInt32] = [
            .stock: 1_920_000, .halfHour: 5_760_000, .hour: 11_520_000,
            .twoHours: 23_040_000, .fourHours: 46_080_000,
        ]
        let result = try Fixtures.make(option)
        #expect(result.hash == option.expectedHash)
        #expect(result.data.count == 148336)
        #expect(result.data.word(0x15d70) == ticks[option])
        #expect(result.data.word(0x20460) == ticks[option])
        let allowed = Set([
            0, 1, 2, 3, 0x1e2, 0x1e3, 0x1e4, 0x1e5, 0x15d71, 0x15d72, 0x15d73, 0x20461, 0x20462, 0x20463,
        ])
        #expect(Set(result.changes.map(\.id)).isSubset(of: allowed))
    }

    @Test func bounds() throws {
        #expect(try SleepTimeout.ticks(minutes: 699) == 134_208_000)
        for minutes in [Int.min, -1, 0, 700, 22370, Int.max] {
            #expect(throws: FirmwareError.timer) { try SleepTimeout.ticks(minutes: minutes) }
        }
    }

    @Test func suppliedPythonOracle() throws {
        let result = try Fixtures.make()
        #expect(
            result.changes.map(\.id) == [0, 1, 0x1e2, 0x1e3, 0x1e4, 0x1e5, 0x15d71, 0x15d72, 0x20461, 0x20462])
        let target = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: target) }
        let oracle = Process()
        oracle.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        oracle.arguments = [
            Fixtures.root.appending(path: "flow84_timer.py").path, Fixtures.stockURL.path, "--out", target.path,
        ]
        try oracle.run()
        oracle.waitUntilExit()
        try #require(oracle.terminationStatus == 0)
        #expect(try Data(contentsOf: target) == result.data)
    }

    @Test func exclusiveExport() throws {
        let target = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: target) }
        let stock = try Fixtures.stock()
        try LocalFile.create(stock, at: target)
        #expect(throws: FirmwareError.existing) { try LocalFile.create(Data([0]), at: target) }
        #expect(try LocalFile.load(target) == stock)
    }
}

struct USBReviewTests {
    @Test func uploadAllOptionsOffline() throws {
        for option in SleepTimeout.presets {
            let packets = try UpdatePacketBuilder.reports(for: Fixtures.make(option))
            var transport = MockTransport()
            try USBInstaller.upload(
                packets, send: { try transport.simulate($0) },
                receive: { try transport.receive(until: $0) })
            #expect(transport.sent == 4381)
        }
    }

    @Test func rejectFaultsOffline() throws {
        let packets = try UpdatePacketBuilder.reports(for: Fixtures.make())
        for fault in [MockTransport.Fault.badEcho, .silence, .missingSuccess, .prematureSuccess, .error] {
            var transport = MockTransport(fault: fault)
            #expect(throws: (any Error).self) {
                try USBInstaller.upload(
                    packets, send: { try transport.simulate($0) },
                    receive: { try transport.receive(until: $0) })
            }
        }
    }
}

struct CustomTimeoutTests {
    @Test func inputAndTitles() throws {
        for invalid in ["", "9", "241", "0", "-10", "1.5", "10분", " 15", "+45", "1000"] {
            #expect(SleepTimeout(input: invalid) == nil)
        }
        #expect(SleepTimeout(input: "10") == .stock)
        #expect(SleepTimeout(input: "240") == .fourHours)
        #expect(SleepTimeout(input: "45")?.title == "45분")
        #expect(SleepTimeout(input: "95")?.title == "1시간 35분")
        #expect(SleepTimeout(input: "180")?.title == "3시간")
    }

    @Test func verifyEveryMinute() throws {
        let stock = try Fixtures.stock()
        try #require(SleepTimeout.hashes.count == 231)
        #expect(Set(SleepTimeout.hashes).count == 231)
        for minute in 10...240 {
            let option = try #require(SleepTimeout(input: String(minute)))
            let image = try FirmwareImage(stock: stock, option: option)
            #expect(image.hash == option.expectedHash)
            for site in FirmwareValidator.sites {
                #expect(image.data.word(site) == UInt32(minute * 192_000))
            }
        }
    }

    @Test func customUpload() throws {
        let option = try #require(SleepTimeout(input: "95"))
        let packets = try UpdatePacketBuilder.reports(for: Fixtures.make(option))
        var transport = MockTransport()
        try USBInstaller.upload(
            packets, send: { try transport.simulate($0) },
            receive: { try transport.receive(until: $0) })
        #expect(transport.sent == 4381)
    }
}

struct InstallationHistoryTests {
    @Test func separatesConnectionFromHistory() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var history = InstallationHistory(defaults: defaults)
        #expect(history.last == nil)
        InstallationHistory.markPending(defaults: defaults)
        let choice = try #require(SleepTimeout(rawValue: 75))
        history.complete(choice, registry: 42)
        #expect(history.applied(to: 42) == choice)
        #expect(history.applied(to: 43) == nil)
        #expect(history.applied(to: nil) == nil)
        var reopened = InstallationHistory(defaults: defaults)
        #expect(reopened.applied(to: 42) == nil)
        #expect(reopened.last?.option == choice)
        InstallationHistory.markPending(defaults: defaults)
        let interrupted = InstallationHistory(defaults: defaults)
        #expect(interrupted.unconfirmed)
        #expect(interrupted.last?.option == choice)
        reopened.complete(.stock, registry: 44)
        #expect(reopened.applied(to: 44) == .stock)
        #expect(!InstallationHistory(defaults: defaults).unconfirmed)
    }
}

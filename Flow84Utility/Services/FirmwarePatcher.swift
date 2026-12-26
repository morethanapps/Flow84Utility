import Foundation

struct ByteChange: Identifiable, Equatable {
    let id: Int
    let before, after: UInt8
    var field: String {
        if id < 4 { return "헤더 체크섬" }
        if id < FirmwareValidator.base { return "페이로드 CRC" }
        return id < 0x20460 ? "타이머 A" : "타이머 B"
    }
}

struct FirmwareImage: Equatable, Sendable {
    let data: Data
    let option: SleepTimeout
    let changes: [ByteChange]
    let hash: String

    init(stock: Data, option: SleepTimeout) throws {
        try FirmwareValidator.validate(stock, as: .stock)
        var result = stock
        let ticks = try SleepTimeout.ticks(minutes: option.rawValue)
        for offset in FirmwareValidator.sites { result.put(ticks, at: offset) }
        Self.seal(&result)
        changes = try Self.diff(stock, result)
        try FirmwareValidator.validate(result, as: option)
        self.option = option
        data = result
        hash = result.sha256
    }

    private static func seal(_ data: inout Data) {
        let length = UInt32(data.count - FirmwareValidator.base)
        data.put(length, at: 8)
        data.put(length, at: 0x1de, bigEndian: true)
        data.put(FirmwareValidator.imageCRC(data), at: 0x1e2, bigEndian: true)
        data.put(FirmwareValidator.checksum(data), at: 0)
    }

    static func diff(_ original: Data, _ result: Data) throws -> [ByteChange] {
        guard original.indices == result.indices else { throw FirmwareError.size }
        var changes = [ByteChange]()
        for i in original.indices where original[i] != result[i] {
            guard
                (0..<4).contains(i) || (0x1e2..<0x1e6).contains(i)
                    || FirmwareValidator.sites.contains(where: { ($0..<$0 + 4).contains(i) })
            else {
                throw FirmwareError.changes
            }
            changes.append(ByteChange(id: i, before: original[i], after: result[i]))
        }
        return changes
    }
}

enum LocalFile {
    static func load(_ url: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard try handle.seekToEnd() == FirmwareValidator.size else { throw FirmwareError.size }
        try handle.seek(toOffset: 0)
        return try handle.read(upToCount: FirmwareValidator.size + 1) ?? Data()
    }

    static func create(_ data: Data, at url: URL) throws {
        do { try data.write(to: url, options: .withoutOverwriting) } catch CocoaError.fileWriteFileExists {
            throw FirmwareError.existing
        }
    }
}

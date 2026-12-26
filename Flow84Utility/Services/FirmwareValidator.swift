import Foundation

enum FirmwareError: String, LocalizedError {
    case size = "이미지 크기가 148,336바이트여야 합니다."
    case header = "OE915 헤더 형식 또는 전송 정보가 올바르지 않습니다."
    case checksum = "헤더 체크섬이 일치하지 않습니다."
    case version = "Flow84 Original OE915 v2.52 전용입니다."
    case crc = "페이로드 CRC가 일치하지 않습니다."
    case digest = "예상 SHA-256과 일치하지 않습니다."
    case timer = "타이머 범위를 벗어났거나 상수가 일치하지 않습니다."
    case changes = "허용되지 않은 바이트 변경을 감지했습니다."
    case existing = "원본과 기존 파일은 덮어쓸 수 없습니다. 새 파일 이름을 선택하세요."
    var errorDescription: String? { rawValue }
}

// Fixed OE915 v2.52 layout. See THIRD_PARTY_LICENSE.txt for the reference codec.
enum FirmwareValidator {
    static let size = 148_336
    static let base = 0x2000
    static let headerEnd = 0x2d0
    static let sites = [0x15d70, 0x20460]
    static let version = "LF2.52_OE915_SW2.38"
    static let payloadHash = "783b524191d4a165371600b66b528d9348e3152bb12ce94d156f2c9e35e20b7f"

    static func checksum(_ data: Data) -> UInt32 {
        data[8..<headerEnd].reduce(UInt32(0x5555_5555)) { $0 &- UInt32($1) }
    }

    static func imageCRC(_ data: Data) -> UInt32 { ~CRC32.standard(data[base...]) }

    static func validate(_ data: Data, as option: SleepTimeout) throws {
        guard data.startIndex == 0, data.count == size else { throw FirmwareError.size }
        guard data[0x23d0f...].starts(with: version.utf8) else { throw FirmwareError.version }
        guard data[0x17...].starts(with: "ComUsbUpgradeFile".utf8),
            data[0x57...].starts(with: "CX53710".utf8),
            data.word(4) == headerEnd, data.word(8) == size - base, data.word(12) == 0,
            data.word(0x1de, bigEndian: true) == size - base,
            data.word(0x21e, bigEndian: true) == base,
            data[0x1d7...].starts(with: [49, 0, 6, 0xb0]),
            data[0x217...].starts(with: [49, 0, 6, 0xb1])
        else { throw FirmwareError.header }
        guard data.word(0) == checksum(data) else { throw FirmwareError.checksum }
        guard data.word(0x1e2, bigEndian: true) == imageCRC(data) else { throw FirmwareError.crc }
        let ticks = try SleepTimeout.ticks(minutes: option.rawValue)
        guard sites.allSatisfy({ data.word($0) == ticks && data.word($0 + 4) == 0x4002e4 }) else {
            throw FirmwareError.timer
        }
        guard data.sha256 == option.expectedHash,
            option != .stock || data[base...].sha256 == payloadHash
        else { throw FirmwareError.digest }
    }
}

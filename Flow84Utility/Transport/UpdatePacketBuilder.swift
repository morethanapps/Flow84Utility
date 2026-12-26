import Foundation

/// Offline port of oe915.upgrade_reports. Includes report ID in byte 0.
enum UpdatePacketBuilder {
    static func reports(for image: FirmwareImage) throws -> [Data] {
        let bytes = image.data
        try FirmwareValidator.validate(bytes, as: image.option)
        var reports = [Data(bytes[0x1d9..<0x20a])]
        for address in stride(from: FirmwareValidator.base, to: bytes.count, by: 32) {
            let end = min(address + 32, bytes.count)
            var packet = Data([6, 0xb1, end == bytes.count ? 0xc1 : 0xc0, UInt8(end - address)])
            packet.append(Data(count: 13))
            packet.put(UInt32(address), at: 5, bigEndian: true)
            packet.append(bytes[address..<end])
            packet.append(Data(repeating: 0xff, count: 49 - packet.count))
            reports.append(packet)
        }
        return reports
    }
}

enum TransferError: String, LocalizedError {
    case response = "알 수 없는 모의 응답입니다."
    case timeout = "모의 응답 시간이 초과되었습니다."
    case echo = "패킷과 응답이 일치하지 않습니다."
    case rejected = "모의 부트로더에서 오류를 반환했습니다."
    case order = "모의 응답의 순서가 올바르지 않습니다."
    case identity = "모의 장치 식별 검증에 실패했습니다."
    var errorDescription: String? { rawValue }
}

enum BootResponse: Equatable {
    case unrelated, prepare
    case echo(Data)
    case state(UInt8, UInt8)

    static func decode(_ packet: Data) throws -> Self {
        if packet.count == 3 && packet.first == 0xb0 { return .unrelated }
        guard packet.startIndex == 0, packet.count == 49, packet[0] == 6 else { throw TransferError.response }
        switch packet[1] {
        case 0xb0: return .prepare
        case 0xb1: return .echo(packet)
        case 0x5a: throw TransferError.rejected
        case 0x5b where packet[2] == 0xb5 && [1, 2, 5, 136].contains(packet[3]):
            return .state(packet[3], packet[4])
        default: throw TransferError.response
        }
    }
}

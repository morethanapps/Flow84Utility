import CryptoKit
import Foundation

enum CRC32 {
    private static let table: [UInt32] = (0...255).map { value in
        var x = UInt32(value)
        for _ in 0..<8 { x = (x >> 1) ^ (x & 1 == 0 ? 0 : 0xedb8_8320) }
        return x
    }

    static func standard(_ bytes: some Sequence<UInt8>) -> UInt32 {
        ~bytes.reduce(UInt32.max) { ($0 >> 8) ^ table[Int(UInt8(truncatingIfNeeded: $0) ^ $1)] }
    }
}

extension Data {
    var sha256: String { SHA256.hash(data: self).map { String(format: "%02x", $0) }.joined() }

    func word(_ offset: Int, bigEndian: Bool = false) -> UInt32 {
        let value = withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
        return bigEndian ? UInt32(bigEndian: value) : UInt32(littleEndian: value)
    }

    mutating func put(_ value: UInt32, at offset: Int, bigEndian: Bool = false) {
        Swift.withUnsafeBytes(of: bigEndian ? value.bigEndian : value.littleEndian) {
            replaceSubrange(offset..<offset + 4, with: $0)
        }
    }
}

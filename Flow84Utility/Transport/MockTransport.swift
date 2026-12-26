import Foundation

/// In-memory simulation only. There is deliberately no HID handle or real transport.
struct MockTransport {
    enum Fault { case none, wrongIdentity, silence, badEcho, prematureSuccess, error, missingSuccess }
    var fault: Fault = .none
    var identity: BootIdentity {
        if fault == .wrongIdentity {
            return BootIdentity(
                vendorID: 0x3554, productID: 0xf800, vendorUsage: .init(page: 0xff02, usage: 2),
                descriptorHash: "")
        }
        return .expected
    }
    private var queue = [Data]()
    private(set) var sent = 0
    init(fault: Fault = .none) { self.fault = fault }

    mutating func simulate(_ packet: Data) throws {
        sent += 1
        func state(_ value: UInt8) -> Data { Data([6, 0x5b, 0xb5, value, 1]) + Data(count: 44) }
        switch fault {
        case .silence: return
        case .error: queue = [Data([6, 0x5a]) + Data(count: 47)]
        default:
            if packet[1] == 0xb0 {
                queue = [packet, state(2)]
            } else if fault == .prematureSuccess {
                queue = [state(136)]
            } else {
                var echo = packet
                if fault == .badEcho { echo[17] ^= 1 }
                queue = [echo]
                if packet[2] == 0xc1 {
                    queue.append(state(5))
                    if fault != .missingSuccess { queue.append(state(136)) }
                }
            }
        }
    }

    mutating func receive(until deadline: ContinuousClock.Instant) throws -> BootResponse {
        guard .now < deadline, !queue.isEmpty else { throw TransferError.timeout }
        return try BootResponse.decode(queue.removeFirst())
    }
}

enum UpdateSimulation {
    // Restoration uses the same validated path with option .stock.
    static func run(
        _ image: FirmwareImage, transport: inout MockTransport,
        progress: (Double) -> Void = { _ in }
    ) throws {
        guard transport.identity == .expected else { throw TransferError.identity }
        let reports = try UpdatePacketBuilder.reports(for: image)
        try transport.simulate(reports[0])
        let deadline = ContinuousClock.now + .seconds(10)
        preparation: while true {
            switch try transport.receive(until: deadline) {
            case .prepare, .unrelated: continue
            case .state(1, let detail), .state(2, let detail):
                if detail == 1 { break preparation }
            default: throw TransferError.order
            }
        }
        for index in 1..<reports.count {
            try Task.checkCancellation()
            let packet = reports[index]
            try transport.simulate(packet)
            let end = ContinuousClock.now + .seconds(10)
            var retries = 0
            echo: while true {
                switch try transport.receive(until: end) {
                case .unrelated: continue
                case .echo(let bytes):
                    if bytes == packet { break echo }
                    guard retries < 8 else { throw TransferError.echo }
                    retries += 1
                    try transport.simulate(packet)
                default: throw TransferError.order
                }
            }
            if index % 256 == 0 { progress(Double(index) / Double(reports.count)) }
        }
        let final = ContinuousClock.now + .seconds(10)
        while true {
            switch try transport.receive(until: final) {
            case .unrelated, .state(5, _): continue
            case .state(136, _):
                progress(1)
                return
            default: throw TransferError.order
            }
        }
    }
}

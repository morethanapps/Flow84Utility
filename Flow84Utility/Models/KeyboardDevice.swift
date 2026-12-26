import Foundation

enum DeviceMode: String, Sendable {
    case normal = "일반 모드"
    case bootloader = "부트로더 후보"
    case unknown = "미식별"
}

struct BootIdentity: Equatable, Sendable {
    let vendorID, productID: Int
    let vendorUsage: KeyboardDevice.Usage
    let descriptorHash: String
    static let expected = BootIdentity(
        vendorID: 0x3554, productID: 0xf800, vendorUsage: .init(page: 0xff02, usage: 2),
        descriptorHash: "f7f59e23e549492d9f1e6b13dbd79c495ed71d065af0b567414e8b7944c7fccd"
    )
}

struct KeyboardDevice: Identifiable, Equatable, Sendable {
    enum Transport: String, CaseIterable, Sendable {
        case usb = "USB"
        case bluetooth = "Bluetooth"
        case bluetoothLE = "Bluetooth Low Energy"

        var title: String { self == .bluetoothLE ? "Bluetooth LE" : rawValue }
    }

    let id: UInt64
    var vendorID, productID: Int
    var product, manufacturer, firmware: String?
    var usbInterface: Int?
    var usages: [Usage]
    var descriptor: Data?
    var transport: Transport = .usb
    var versionNumber: Int?

    struct Usage: Equatable {
        let page, usage: Int
        var label: String { String(format: "0x%04X / 0x%04X", page, usage) }
    }

    var mode: DeviceMode {
        if transport != .usb {
            // The BLE keyboard collection has a different layout from the USB vendor interface.
            guard vendorID == 0x05ac, productID == 0x024f,
                product == "Flow84@Lofree", manufacturer == "BEKEN",
                usages.contains(Usage(page: 1, usage: 6)),
                descriptor?.sha256 == "9f4f46bb6e2dfb88449bff30ecdd2fe103477d549c47e73ab5644898532690c1"
            else { return .unknown }
            return .normal
        }
        guard let vendor = usages.first(where: { $0 == BootIdentity.expected.vendorUsage }),
            let descriptor
        else { return .unknown }
        if BootIdentity(
            vendorID: vendorID, productID: productID, vendorUsage: vendor,
            descriptorHash: descriptor.sha256) == .expected
        {
            return .bootloader
        }
        switch (vendorID, productID) {
        case (0x05ac, 0x024f)
        where product == "Flow84@Lofree" && (usbInterface ?? 1) == 1
            && descriptor.sha256 == "c6438241b0c58366eddb6d94604ca3af19b3ccfff20394e178ce1becb8eec4cc":
            return .normal
        default: return .unknown
        }
    }

    var compatibility: Compatibility {
        switch mode {
        case .bootloader: return .bootloader
        case .unknown: return .unknown
        case .normal: break
        }
        guard transport == .usb else { return .wireless }
        if let firmware, !firmware.isEmpty,
            !["2.52", "v2.52", "594", FirmwareValidator.version].contains(firmware)
        {
            return .wrongVersion
        }
        guard let versionNumber, versionNumber != 0 else { return .unknown }
        guard versionNumber == 0x252 else { return .wrongVersion }
        guard id != 0, manufacturer == "Compx", usbInterface == 1 else { return .unknown }
        return .ready
    }

    var eligibleForInstall: Bool { compatibility == .ready }

    var firmwareLabel: String {
        if let firmware, !firmware.isEmpty { return firmware }
        // VersionNumber is device metadata. Only the 0x0252 mapping has been cross-checked.
        if transport != .usb, mode == .normal, versionNumber == 0x0252 {
            return "v2.52 (추정)"
        }
        return "확인 불가"
    }

    var versionDetails: String {
        var lines = [String]()
        if let versionNumber {
            lines.append(String(format: "HID VersionNumber  %d (0x%04X)", versionNumber, versionNumber))
        }
        if let firmware, !firmware.isEmpty {
            lines.append("FirmwareVersion  \(firmware)")
        } else if transport != .usb, mode == .normal, versionNumber == 0x0252 {
            lines.append("순정 v2.52의 장치 번호와 일치합니다. 설치된 펌웨어 버전은 직접 확인할 수 없습니다.")
        }
        return lines.joined(separator: "\n")
    }

    var summary: String {
        let ids = String(format: "VID 0x%04X · PID 0x%04X", vendorID, productID)
        let connection =
            transport == .usb ? "USB IF \(usbInterface.map(String.init) ?? "확인 불가")" : transport.rawValue
        return """
            \(product ?? "이름 없음") · \(mode.rawValue)
            \(ids) · \(connection)
            제조사  \(manufacturer ?? "확인 불가") · 펌웨어  \(firmwareLabel)
            Usage Page / Usage  \(usages.map(\.label).joined(separator: ", "))
            """
    }

    var details: String {
        let hex = descriptor?.map { String(format: "%02X", $0) }.joined(separator: " ") ?? "확인 불가"
        return [summary, versionDetails, "Report Descriptor (\(descriptor?.count ?? 0) B)", hex]
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

enum Compatibility: Equatable {
    case disconnected, multiple, wireless, bootloader, unknown, unsupported, wrongVersion, ready

    var title: String {
        switch self {
        case .disconnected: "연결 대기"
        case .multiple: "여러 기기 감지"
        case .wireless: "USB 연결 후 호환성 확인 필요"
        case .bootloader: "부트로더 감지 · 설치 불가"
        case .unknown: "호환성 확인 불가"
        case .unsupported: "지원하지 않는 키보드"
        case .wrongVersion: "지원하지 않는 펌웨어 버전"
        case .ready: "호환 가능 · v2.52 기준 일치"
        }
    }

    var detail: String {
        switch self {
        case .disconnected: "Flow84 Original을 유선 모드로 연결하세요."
        case .multiple: "대상 키보드 한 대만 USB로 연결하고 Bluetooth 연결을 해제하세요."
        case .wireless: "Bluetooth에서는 기기 정보만 볼 수 있습니다. 유선 모드로 전환하세요."
        case .bootloader: "모델을 확인할 수 없습니다. 설치를 반복하지 말고 제조사에 복구 방법을 문의하세요."
        case .unknown: "기기 또는 버전 정보를 확인할 수 없습니다. 유선 모드와 데이터 케이블을 확인하세요."
        case .unsupported: "Flow84 Original(OE915)만 지원합니다. Flow Lite, Flow 2, Flow100은 지원하지 않습니다."
        case .wrongVersion: "기기 버전 정보가 OE915 v2.52 기준과 다릅니다. 패치와 순정 복원을 사용할 수 없습니다."
        case .ready: "USB 식별 정보가 일치합니다. 현재 설치된 펌웨어가 순정인지는 확인할 수 없습니다."
        }
    }
}

struct DeviceInventory: Equatable {
    var compatibility: Compatibility {
        if candidates.count > 1 { return .multiple }
        if let selected { return selected.compatibility }
        if devices.isEmpty { return .disconnected }
        if devices.contains(where: {
            $0.product == "Flow84@Lofree" || $0.product == nil
                || ($0.vendorID == 0x3554 && $0.productID == 0xf800)
        }) {
            return .unknown
        }
        return devices.contains(where: { $0.usages.contains(.init(page: 1, usage: 6)) })
            ? .unsupported : .unknown
    }

    var installTarget: UInt64? { compatibility == .ready ? selected?.id : nil }

    var devices: [KeyboardDevice] = []
    var candidates: [KeyboardDevice] { devices.filter { $0.mode != .unknown } }
    var selected: KeyboardDevice? { candidates.count == 1 ? candidates.first : nil }
    var status: String {
        if candidates.count > 1 { return "여러 후보 감지 · 선택 보류" }
        guard let selected else { return devices.isEmpty ? "연결 안 됨" : "Flow84 확인 불가" }
        switch selected.mode {
        case .normal: return "\(selected.transport.title) 연결됨"
        case .bootloader: return "부트로더 감지 · 모델 미확인"
        case .unknown: return "Flow84 확인 불가"
        }
    }
}

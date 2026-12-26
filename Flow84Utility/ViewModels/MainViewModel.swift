import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable
final class MainViewModel {
    var riskNotice: RiskNotice?
    private let hid = HIDManager()
    private var stock: Data?
    private(set) var inventory = DeviceInventory()
    private(set) var filename: String?
    private(set) var image: FirmwareImage?
    private(set) var failure: String?
    private(set) var events: [String] = []
    private(set) var progress: Double?
    private(set) var status: String?
    private(set) var running = false
    private(set) var writingFirmware = false
    private(set) var savedName: String?
    var preset: SleepTimeout? = .hour {
        didSet { selectionChanged() }
    }
    var customMinutes = "60" {
        didSet { if preset == nil { selectionChanged() } }
    }
    var option: SleepTimeout? { preset ?? SleepTimeout(input: customMinutes) }

    private func selectionChanged() {
        status = nil
        savedName = nil
        progress = nil
        image = nil
        rebuild()
    }

    func monitor() {
        hid.start { [weak self] devices in
            guard let self else { return }
            let old = inventory.devices
            inventory = DeviceInventory(devices: devices)
            for item in old where !devices.contains(where: { $0.id == item.id }) {
                log("연결 해제 · \(item.transport.title) · \(item.product ?? "HID")")
            }
            for item in devices where !old.contains(item) {
                log(
                    "감지 · \(item.transport.title) · \(item.product ?? "HID") · \(item.mode.rawValue) · 펌웨어 \(item.firmwareLabel)"
                )
            }
            log("HID 인터페이스 \(devices.count)개 · \(inventory.status)")
        }
    }

    private func log(_ message: String) {
        events.append(Date.now.formatted(date: .omitted, time: .standard) + "  " + message)
        if events.count > 500 { events.removeFirst() }
    }

    func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "bin") ?? .data]
        panel.message = "Flow84 Original의 순정 BIN 파일을 선택하세요."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        status = nil
        filename = url.lastPathComponent
        stock = nil
        image = nil
        savedName = nil
        progress = nil
        do {
            stock = try LocalFile.load(url)
            rebuild()
        } catch { reject(error) }
    }

    private func rebuild() {
        guard let stock, let option else { return }
        savedName = nil
        progress = nil
        do {
            image = try FirmwareImage(stock: stock, option: option)
            failure = nil
            log("순정 검증 통과 · \(option.title) · \(image?.changes.count ?? 0)바이트 변경")
        } catch { reject(error) }
    }

    private func reject(_ error: Error) {
        stock = nil
        image = nil
        failure = error.localizedDescription
        log(error.localizedDescription)
    }

    func export(logOnly: Bool = false) {
        let save = NSSavePanel()
        let data: Data
        if logOnly {
            save.nameFieldStringValue = "Flow84-log.txt"
            data = Data(events.joined(separator: "\n").utf8)
        } else if let image {
            save.nameFieldStringValue = "Flow84-OE915-\(image.option.rawValue)min.bin"
            data = image.data
        } else {
            return
        }
        save.message = "기존 파일을 덮어쓰지 않도록 새 이름으로 저장하세요."
        guard save.runModal() == .OK, let url = save.url else { return }
        do {
            try LocalFile.create(data, at: url)
            if !logOnly { savedName = url.lastPathComponent }
            log("저장 완료 · \(url.lastPathComponent)")
        } catch {
            log(error.localizedDescription)
            NSAlert(error: error).runModal()
        }
    }

    func simulate() {
        guard let image, !running, riskNotice == nil else { return }
        running = true
        progress = 0
        log("모의 전송 시작 · \(image.option.title)")
        Task {
            defer { running = false }
            do {
                let owner = self
                try await Task.detached(priority: .userInitiated) {
                    var mock = MockTransport()
                    try UpdateSimulation.run(image, transport: &mock) { value in
                        Task { @MainActor in
                            if owner.running { owner.progress = max(owner.progress ?? 0, value) }
                        }
                    }
                }.value
                progress = 1
                log("모의 전송 완료 · 준비 1개, 데이터 4,380개 · 실제 전송 없음")
            } catch {
                progress = nil
                log(error.localizedDescription)
            }
        }
    }
}

struct RiskNotice: Identifiable {
    struct Installation {
        let session: USBInstaller
        let choice: SleepTimeout
        let needsDownload: Bool
    }

    let id = UUID()
    let installation: Installation?
    static let disclaimer = "이 앱은 Lofree의 공식 앱이 아닙니다."
}

extension MainViewModel {
    var targetID: UInt64? { inventory.installTarget }

    func showRisk() {
        guard !running else { return }
        riskNotice = RiskNotice(installation: nil)
    }

    func requestInstall() {
        guard !running, let choice = option, let id = targetID else { return }
        do {
            let session = try USBInstaller.capture(id: id)
            riskNotice = RiskNotice(
                installation: .init(session: session, choice: choice, needsDownload: stock == nil))
        } catch {
            status = error.localizedDescription
        }
    }

    func confirmInstall(_ notice: RiskNotice) {
        guard riskNotice?.id == notice.id, let request = notice.installation else { return }
        riskNotice = nil
        guard targetID == request.session.originalRegistry, option == request.choice,
            request.needsDownload == (stock == nil)
        else {
            status = "연결 또는 설정이 변경되었습니다. 다시 확인하세요."
            return
        }
        prepare(choice: request.choice, session: request.session)
    }

    func downloadStock() {
        guard let choice = option else { return }
        prepare(choice: choice, session: nil)
    }

    private func prepare(choice: SleepTimeout, session: USBInstaller?) {
        guard !running, riskNotice == nil else { return }
        running = true
        progress = nil
        status = nil
        Task {
            defer { running = false }
            do {
                if stock == nil {
                    status = "GitHub에서 순정 파일 다운로드 중…"
                    stock = try await StockDownload.fetch()
                    filename = "GitHub · OE915 v2.52"
                    rebuild()
                }
                guard let stock, image?.option == choice else { throw FirmwareError.digest }
                guard let session else {
                    status = "순정 파일과 생성본 검증 완료"
                    return
                }
                writingFirmware = true
                defer { writingFirmware = false }
                status = "USB 확인 및 설치 중 · 연결을 유지하세요"
                log("설치 시작 · \(choice.title)")
                let activity = ProcessInfo.processInfo.beginActivity(
                    options: [.userInitiated, .idleSystemSleepDisabled], reason: "Flow84 USB update")
                defer { ProcessInfo.processInfo.endActivity(activity) }
                let owner = self
                try await Task.detached(priority: .userInitiated) {
                    try session.install(stock: stock, option: choice) { fraction in
                        Task { @MainActor in
                            if owner.running {
                                owner.status = "USB 전송 \(fraction.formatted(.percent)) · 연결을 유지하세요"
                            }
                        }
                    }
                }.value
                status = "전송 완료 · USB 일반 모드 복귀 확인. 절전 동작은 직접 확인하세요."
            } catch {
                status =
                    stock == nil
                    ? "다운로드 또는 검증 실패 · 순정 파일을 직접 선택하세요. \(error.localizedDescription)"
                    : "설치 미확인 · 재시도 전에 진단에서 USB 상태를 확인하세요. \(error.localizedDescription)"
            }
            if let status { log(status) }
        }
    }
}

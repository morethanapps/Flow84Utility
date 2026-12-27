import SwiftUI
import IOKit.hid
import UniformTypeIdentifiers

enum InputAccess: String {
    case granted = "허용됨"
    case denied = "거부됨"
    case unknown = "허용 미확인"

    static func current() -> Self {
        switch IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) {
        case kIOHIDAccessTypeGranted: .granted
        case kIOHIDAccessTypeDenied: .denied
        default: .unknown
        }
    }
}

@MainActor @Observable
final class MainViewModel {
    private(set) var history = InstallationHistory()
    private(set) var result: InstallResult?
    let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
    private(set) var access = InputAccess.current()

    func refreshAccess() {
        let current = InputAccess.current()
        if current != access {
            access = current
            log("입력 모니터링 · " + current.rawValue)
        }
    }

    func requestInputAccess() {
        guard !running else { return }
        refreshAccess()
        guard access != .granted else { return }
        if access == .unknown {
            _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
            refreshAccess()
            if access == .granted { return }
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"),
            NSWorkspace.shared.open(url) { return }
        report("시스템 설정을 열 수 없습니다", "개인정보 보호 및 보안 → 입력 모니터링에서 이 앱을 허용하세요.")
    }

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
        result = nil
        status = nil
        savedName = nil
        progress = nil
        image = nil
        rebuild()
    }

    func monitor() {
        log("빌드 " + build + " · 입력 모니터링 " + access.rawValue)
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
        result = nil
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
            if !logOnly {
                result = nil
                status = "BIN 파일 저장 완료 · 키보드에는 적용하지 않았습니다."
                savedName = url.lastPathComponent
            }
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

    struct InstallResult {
        let success: Bool
        let title: String
        let detail: String
    }

    private func report(_ title: String, _ detail: String, success: Bool = false) {
        status = nil
        result = InstallResult(success: success, title: title, detail: detail)
        log(title + " · " + detail)
    }

    private func reportAccessError(_ title: String, _ error: Error) {
        refreshAccess()
        report(title, error.localizedDescription + " · 입력 모니터링 " + access.rawValue)
    }

    func checkUSB() {
        guard !running, let id = targetID else { return }
        refreshAccess()
        do {
            _ = try USBInstaller.capture(id: id)
            report("USB 접근 확인 완료", "일반 모드에서 장치를 열 수 있습니다. 펌웨어는 전송하지 않았습니다.", success: true)
        } catch {
            reportAccessError("USB 접근 실패 · 전송 없음", error)
        }
    }

    func requestInstall() {
        guard !running, let choice = option, let id = targetID else { return }
        do {
            let session = try USBInstaller.capture(id: id)
            riskNotice = RiskNotice(
                installation: .init(session: session, choice: choice, needsDownload: stock == nil))
        } catch {
            reportAccessError("적용 안 됨 · 전송 전 실패", error)
        }
    }

    func confirmInstall(_ notice: RiskNotice) {
        guard riskNotice?.id == notice.id, let request = notice.installation else { return }
        riskNotice = nil
        guard targetID == request.session.originalRegistry, option == request.choice,
            request.needsDownload == (stock == nil)
        else {
            report("설치 취소됨", "연결 또는 설정이 변경되었습니다. 다시 확인하세요.")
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
        result = nil
        Task {
            var started = false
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
                started = true
                writingFirmware = true
                defer { writingFirmware = false }
                status = "USB 확인 및 설치 중 · 연결을 유지하세요"
                log("설치 시작 · \(choice.title)")
                let activity = ProcessInfo.processInfo.beginActivity(
                    options: [.userInitiated, .idleSystemSleepDisabled], reason: "Flow84 USB update")
                defer { ProcessInfo.processInfo.endActivity(activity) }
                let owner = self
                let registry = try await Task.detached(priority: .userInitiated) {
                    try session.install(stock: stock, option: choice) { fraction in
                        Task { @MainActor in
                            if owner.writingFirmware {
                                owner.status = "USB 전송 \(fraction.formatted(.percent)) · 연결을 유지하세요"
                            }
                        }
                    }
                }.value
                history.complete(choice, registry: registry)
                let action = choice == .stock ? "순정 복원 완료" : "패치 적용 완료"
                report(action + " · " + choice.title, "USB 전송과 일반 모드 복귀를 확인했습니다. 실제 절전 동작은 직접 확인해 주세요.", success: true)
            } catch let error as BeforeTransferError {
                report("적용 안 됨 · 펌웨어 전송 전 실패", error.localizedDescription)
            } catch {
                if started {
                    history = InstallationHistory()
                    report("적용 여부 확인 필요", "진단에서 USB 상태를 확인하세요. " + error.localizedDescription)
                } else {
                    report(session == nil ? "파일 준비 실패" : "설치 시작 실패", "다운로드 또는 검증 실패 · " + error.localizedDescription)
                }
            }
        }
    }
}

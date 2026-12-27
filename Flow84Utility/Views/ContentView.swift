import SwiftUI

struct ContentView: View {
    @Bindable var model: MainViewModel
    @State private var firmwareShown = false
    @Environment(\.openWindow) private var openWindow

    private static let keyboardMark: NSImage = {
        guard let url = Bundle.main.url(forResource: "KeyboardMark", withExtension: "png"),
              let image = NSImage(contentsOf: url) else { return NSApplication.shared.applicationIconImage }
        return image
    }()

    private var needsPermission: Bool {
        model.targetID != nil && model.access != .granted && !model.running
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(nsImage: Self.keyboardMark)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 92, height: 92)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text("Flow84 Utility").font(.title2.bold())
                        Text("Lofree 비공식 앱").font(.caption.bold()).foregroundStyle(.secondary)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(.secondary.opacity(0.12), in: Capsule())
                    }
                    HStack(spacing: 6) {
                        Circle().fill(model.inventory.compatibility.tint)
                            .frame(width: 7, height: 7)
                        Text(model.inventory.status)
                        Text("· " + model.inventory.compatibility.title)
                    }.font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Menu {
                    Button("USB 접근 확인") { model.checkUSB() }
                        .disabled(model.targetID == nil)
                    Button("Finder에서 이 앱 보기") {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    }
                    Divider()
                    Button("기기 정보 및 펌웨어…") { firmwareShown = true }
                    Button("진단…") { openWindow(id: "diagnostics") }
                    Button("위험 안내…") { model.showRisk() }
                    Divider()
                    Text("빌드 " + model.build + " · 입력 모니터링 " + model.access.rawValue)
                } label: {
                    Label("추가 옵션", systemImage: "ellipsis.circle")
                        .labelStyle(.iconOnly).font(.title2)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden)
                .fixedSize().help("USB 접근 확인, 펌웨어 파일 관리 및 진단")
            }.padding(.horizontal, 20).padding(.vertical, 12)

            Form {
                if needsPermission {
                    Label("USB 통신에 입력 모니터링 권한이 필요합니다.\n시스템 설정에서 Flow84 Utility를 허용한 뒤 앱을 다시 실행하세요.", systemImage: "lock.fill")
                        .font(.callout).foregroundStyle(.primary, .orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else if model.targetID == nil && !model.running {
                    Text(model.inventory.compatibility.detail)
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                SleepSettingsView(model: model)
            }.formStyle(.grouped)

            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text("설치에 실패하면 키보드가 작동을 멈추고 복구되지 않을 수 있습니다.")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20).padding(.vertical, 10)
            .background(.orange.opacity(0.08))

            if let result = model.result {
                let tint = result.success ? Color.green : Color.orange
                HStack(spacing: 12) {
                    Image(systemName: result.success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.title).foregroundStyle(tint)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(result.title).font(.title3.bold())
                        Text(result.detail).font(.callout).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20).padding(.vertical, 12)
                .background(tint.opacity(0.12))
            } else if let status = model.status {
                Text(status).font(.callout).textSelection(.enabled).padding(10)
            }
            Divider()
            HStack {
                if model.running { ProgressView().controlSize(.small) }
                Spacer()
                if needsPermission {
                    Button("권한 허용…") { model.requestInputAccess() }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button(model.option == .stock ? "순정 복원…" : "패치 적용…") { model.requestInstall() }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.running || model.option == nil || model.targetID == nil)
                }
            }.padding(.horizontal, 20).padding(.vertical, 14)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshAccess()
        }
        .sheet(isPresented: $firmwareShown) {
            VStack(spacing: 0) {
                Form {
                    DeviceInfoView(inventory: model.inventory)
                    FirmwareView(model: model)
                }.formStyle(.grouped)
                if let status = model.status {
                    Text(status).font(.callout).padding(10)
                } else if let result = model.result, result.title == "파일 준비 실패", model.image == nil {
                    Text(result.detail).font(.callout).padding(10)
                }
                Divider()
                HStack {
                    Button("BIN 파일 저장…") { model.export() }.disabled(model.image == nil)
                    Spacer()
                    Button("닫기") { firmwareShown = false }.keyboardShortcut(.cancelAction)
                }.padding()
            }
            .frame(width: 530, height: 460)
            .disabled(model.running).interactiveDismissDisabled(model.running)
        }
        .sheet(item: $model.riskNotice) { notice in
            RiskSheet(notice: notice, model: model)
        }
    }
}

private struct RiskSheet: View {
    let notice: RiskNotice
    let model: MainViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("키보드가 작동을 멈출 수 있습니다", systemImage: "exclamationmark.triangle.fill")
                .font(.title2.bold()).foregroundStyle(.primary, .orange)
            Text(RiskNotice.disclaimer).foregroundStyle(.secondary)
            Divider()
            Text("패치와 순정 복원은 키보드의 펌웨어를 덮어씁니다. 호환되지 않는 파일을 설치하거나 전송이 중단되면 USB로도 복구가 불가능할 수 있습니다.")
            VStack(alignment: .leading, spacing: 10) {
                Label(
                    "Flow84 Original(OE915) v2.52 전용입니다. 기기 정보만으로 설치된 펌웨어를 확정할 수 없습니다.", systemImage: "keyboard"
                )
                Label("기존 펌웨어와 설정은 백업되지 않습니다.", systemImage: "externaldrive")
                Label("설치 중 USB 케이블을 분리하거나 Mac을 잠자기 상태로 전환하지 마세요.", systemImage: "cable.connector")
            }
            if let request = notice.installation {
                Divider()
                Text("설치 대상 · Flow84 Original · " + request.choice.title).bold()
                Text(
                    request.needsDownload
                        ? "GitHub의 비공식 lofree-flow-via 저장소에서 순정 파일을 받습니다." : "검증된 순정 파일을 사용합니다.")
                if model.targetID != request.session.originalRegistry {
                    Text("USB 연결이 변경되었습니다. 취소 후 다시 확인하세요.").foregroundStyle(.red)
                }
            }
            HStack {
                Spacer()
                Button(notice.installation == nil ? "닫기" : "취소") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                if let request = notice.installation {
                    Button(request.choice == .stock ? "순정 복원" : "패치 적용", role: .destructive) {
                        model.confirmInstall(notice)
                    }
                    .disabled(
                        model.running || model.targetID != request.session.originalRegistry
                            || model.option != request.choice)
                }
            }
        }
        .frame(width: 406, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(24)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

extension Compatibility {
    fileprivate var tint: Color {
        switch self {
        case .ready: .green
        case .unsupported: .red
        case .unknown, .disconnected: .secondary
        default: .orange
        }
    }

    fileprivate var symbol: String {
        switch self {
        case .ready: "checkmark.circle.fill"
        case .unsupported: "xmark.circle.fill"
        case .unknown, .disconnected: "questionmark.circle"
        default: "exclamationmark.triangle.fill"
        }
    }
}

struct DeviceInfoView: View {
    let inventory: DeviceInventory
    var body: some View {
        let state = inventory.compatibility
        Section {
            DisclosureGroup {
                if inventory.selected?.mode == .normal {
                    LabeledContent("모델명", value: "Flow84 Original")
                }
                LabeledContent("펌웨어 버전", value: inventory.selected?.firmwareLabel ?? "확인 불가")
                LabeledContent("백라이트 절전", value: "순정 유지")
                Text(state.detail).font(.callout).fixedSize(horizontal: false, vertical: true)
            } label: {
                Label("호환성 및 상세 정보", systemImage: state.symbol)
                    .foregroundStyle(.primary, state.tint)
            }
        }
    }
}

struct SleepSettingsView: View {
    @Bindable var model: MainViewModel
    var body: some View {
        Section {
            let applied = model.history.applied(to: model.targetID)
            LabeledContent("현재 절전 시간") {
                if model.writingFirmware {
                    Text("적용 중…")
                } else if let applied {
                    Text(applied.title).font(.headline)
                    Text("적용 기록 기준").foregroundStyle(.secondary)
                } else {
                    Text(model.history.unconfirmed ? "이전 설치 결과 미확인" : "기기에서 조회 불가")
                        .foregroundStyle(.secondary)
                }
            }
            if applied == nil, let last = model.history.last {
                LabeledContent("이 Mac의 마지막 성공 기록") {
                    Text(last.date.formatted(date: .numeric, time: .shortened)).foregroundStyle(.secondary)
                    Text(last.option.title).bold()
                }
            }
            Picker("적용할 시간", selection: $model.preset) {
                ForEach(SleepTimeout.presets) { option in Text(option.title).tag(Optional(option)) }
                Text("사용자 지정…").tag(nil as SleepTimeout?)
            }
            if model.preset == nil {
                LabeledContent("사용자 지정") {
                    TextField("10~240", text: $model.customMinutes)
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 76)
                        .accessibilityLabel("절전 시간(분)")
                    Text("분")
                    Stepper(
                        "1분씩 조절",
                        value: Binding(
                            get: { model.option?.rawValue ?? 60 },
                            set: { model.customMinutes = String($0) }
                        ), in: SleepTimeout.range
                    ).labelsHidden().disabled(model.option == nil)
                }
                if model.option == nil {
                    Label("10~240 사이의 정수를 입력하세요.", systemImage: "exclamationmark.circle")
                        .foregroundStyle(.red)
                }
            }
        } header: {
            Text("Bluetooth 자동 절전")
        } footer: {
            Label(
                "절전 시간은 이 앱의 적용 기록을 기준으로 표시합니다.",
                systemImage: "info.circle"
            )
            .foregroundStyle(.secondary, .orange).font(.callout)
        }
    }
}

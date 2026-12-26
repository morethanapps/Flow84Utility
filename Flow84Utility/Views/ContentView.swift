import SwiftUI

struct ContentView: View {
    @Bindable var model: MainViewModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: "keyboard")
                    .font(.system(size: 34, weight: .medium))
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text("Flow84 Utility").font(.title2.bold())
                        Text("비공식 앱").font(.caption.bold()).foregroundStyle(.secondary)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(.secondary.opacity(0.12), in: Capsule())
                    }
                    HStack(spacing: 6) {
                        Circle().fill(model.inventory.compatibility.tint)
                            .frame(width: 7, height: 7)
                        Text(model.inventory.status)
                        Text("·  펌웨어 \(model.inventory.selected?.firmwareLabel ?? "확인 불가")")
                    }.font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    openWindow(id: "diagnostics")
                } label: {
                    Label("진단", systemImage: "waveform.path.ecg")
                }
            }.padding(.horizontal, 20).padding(.vertical, 10)

            Text(RiskNotice.disclaimer)
                .font(.callout).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20).padding(.bottom, 10)

            Form {
                DeviceInfoView(inventory: model.inventory)
                SleepSettingsView(model: model)
                FirmwareView(model: model)
            }.formStyle(.grouped)

            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text("패치나 순정 복원에 실패하면 키보드가 작동을 멈추고 USB로도 복구되지 않을 수 있습니다.")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("위험 안내") { model.showRisk() }.disabled(model.running)
            }
            .padding(.horizontal, 20).padding(.vertical, 10)
            .background(.orange.opacity(0.08))

            if let status = model.status {
                Text(status).font(.callout).textSelection(.enabled).padding(10)
            }
            Divider()
            HStack {
                if model.running { ProgressView().controlSize(.small) }
                Spacer()
                Button("펌웨어 생성…") { model.export() }
                    .disabled(model.running || model.image == nil)
                    .keyboardShortcut(.defaultAction)
                Button(model.option == .stock ? "순정 복원…" : "패치 적용…") { model.requestInstall() }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.running || model.option == nil || model.targetID == nil)
            }.padding(.horizontal, 20).padding(.vertical, 14)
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
        Section("기기 정보") {
            LabeledContent("연결 상태", value: inventory.status)
            LabeledContent("펌웨어 버전", value: inventory.selected?.firmwareLabel ?? "확인 불가")
            DisclosureGroup {
                if inventory.selected?.mode == .normal {
                    LabeledContent("모델명", value: "Flow84 Original")
                }
                Text(state.detail).font(.callout).fixedSize(horizontal: false, vertical: true)
            } label: {
                LabeledContent("호환성 및 상세 정보") {
                    Label(state.title, systemImage: state.symbol)
                        .foregroundStyle(.primary, state.tint)
                }
            }
        }
    }
}

struct SleepSettingsView: View {
    @Bindable var model: MainViewModel
    var body: some View {
        Section {
            Picker("Bluetooth 자동 절전 시간", selection: $model.preset) {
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
            LabeledContent("현재 설정 → 변경 예정", value: "확인 불가 → \(model.option?.title ?? "입력 대기")")
            LabeledContent("백라이트 절전", value: "순정 유지")
        } header: {
            Text("절전 설정")
        } footer: {
            Label(
                "실제 Bluetooth 절전 시간은 아직 검증하지 않았습니다.",
                systemImage: "info.circle"
            )
            .foregroundStyle(.secondary, .orange).font(.callout)
        }
    }
}

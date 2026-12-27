import SwiftUI

struct DiagnosticsView: View {
    let model: MainViewModel
    var body: some View {
        TabView {
            Tab("실시간 로그", systemImage: "list.bullet.rectangle") {
                VStack {
                    ScrollViewReader { reader in
                        ScrollView {
                            Text(model.events.joined(separator: "\n"))
                                .frame(maxWidth: .infinity, alignment: .topLeading).id("log")
                        }.onChange(of: model.events, initial: true) {
                            reader.scrollTo("log", anchor: .bottom)
                        }
                    }
                    HStack {
                        Spacer()
                        Button("로그 복사") {
                            let pasteboard = NSPasteboard.general
                            pasteboard.clearContents()
                            pasteboard.setString(model.events.joined(separator: "\n"), forType: .string)
                        }
                        Button("내보내기…") { model.export(logOnly: true) }
                    }
                }
            }
            Tab("USB 및 Bluetooth", systemImage: "keyboard") {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(model.inventory.status).font(.headline)
                        Text("빌드 " + model.build + " · 입력 모니터링 " + model.access.rawValue)
                        Text(Bundle.main.bundlePath).font(.caption.monospaced()).textSelection(.enabled)
                        ForEach(model.inventory.devices) { device in Text(device.details) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Tab("펌웨어 분석", systemImage: "cpu") {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("실험용 타이머 · 3,200 Hz 가정").font(.headline)
                        Text(
                            "0x15D70, 0x20460 → RAM 0x4002E4\n키 입력에 따른 재설정을 확인했습니다. 실제 Deep Sleep 진입과 시계 주파수는 미확인입니다."
                        )
                        if let image = model.image {
                            Text(
                                "\(FirmwareValidator.version) · \(image.option.title) · \(image.data.word(0x15d70)) ticks"
                            )
                            Text(
                                String(
                                    format: "헤더 체크섬  %08X   페이로드 CRC  %08X", image.data.word(0),
                                    image.data.word(0x1e2, bigEndian: true)))
                            HashView(name: "순정 SHA-256", digest: SleepTimeout.stock.expectedHash)
                            HashView(name: "생성본 SHA-256 · 예상값 일치", digest: image.hash)
                            Divider()
                            Button(image.option == .stock ? "순정 복원 모의 실행" : "업데이트 모의 실행") {
                                model.simulate()
                            }.disabled(model.running)
                            Text("메모리에서만 처리합니다. 기기로 전송하지 않습니다.").foregroundStyle(.secondary)
                            if let value = model.progress {
                                ProgressView(value: value)
                                Text(value == 1 ? "모의 검증 완료 · 4,380개 패킷" : value.formatted(.percent))
                            }
                        } else {
                            Text(model.failure ?? "메인 창에서 순정 파일을 선택하세요.")
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }.font(.callout.monospaced()).textSelection(.enabled).padding()
    }
}

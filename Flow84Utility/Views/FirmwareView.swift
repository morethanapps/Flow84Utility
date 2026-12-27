import SwiftUI

struct FirmwareView: View {
    let model: MainViewModel
    @State private var comparing = false

    var body: some View {
        Section("펌웨어") {
            HStack {
                Text(model.filename ?? "순정 BIN · 검증 대기")
                    .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                Spacer()
                Button("순정 파일 선택…") { model.choose() }.disabled(model.running || model.option == nil)
            }
            if model.image == nil && model.option != nil {
                Button("GitHub에서 순정 파일 받기") { model.downloadStock() }.disabled(
                    model.running || model.option == nil)
                Text("패치 적용 시 파일이 없으면 비공식 lofree-flow-via 저장소에서 자동으로 받습니다.").font(.caption).foregroundStyle(
                    .secondary)
            }
            if let image = model.image {
                HStack {
                    Label("OE915 v2.52 · 검증 통과", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Spacer()
                    Text("\(image.changes.count)바이트 변경").foregroundStyle(.secondary)
                    Button("바이너리 비교…") { comparing = true }
                }
                DisclosureGroup("148,336바이트 · SHA-256 예상값 일치") {
                    HashView(name: "원본", digest: SleepTimeout.stock.expectedHash)
                    HashView(name: "생성본", digest: image.hash)
                }
                if let saved = model.savedName {
                    Label("파일 저장 완료 · \(saved)", systemImage: "checkmark").lineLimit(1)
                }
            } else if let failure = model.failure {
                Label(failure, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
            }
        }.sheet(isPresented: $comparing) {
            if let image = model.image { BinaryDiffView(image: image) }
        }
    }
}

struct HashView: View {
    let name, digest: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(.callout.bold())
            Text(digest).font(.caption.monospaced()).textSelection(.enabled)
        }
    }
}

struct BinaryDiffView: View {
    let image: FirmwareImage
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("순정 → \(image.option.title) · \(image.changes.count)바이트 변경").font(.headline)
            if image.changes.isEmpty {
                Text("모든 바이트가 순정 이미지와 같습니다.")
            } else {
                Table(image.changes) {
                    TableColumn("파일 오프셋") { Text(String(format: "0x%05X", $0.id)).monospaced() }
                    TableColumn("항목", value: \.field)
                    TableColumn("원본") { Text(String(format: "%02X", $0.before)).monospaced() }
                    TableColumn("변경") {
                        Text(String(format: "%02X", $0.after)).monospaced().foregroundStyle(.tint)
                    }
                }.frame(height: 324)
            }
            Button("완료") { dismiss() }.keyboardShortcut(.defaultAction).frame(
                maxWidth: .infinity, alignment: .trailing)
        }.padding(20).frame(width: 490)
    }
}

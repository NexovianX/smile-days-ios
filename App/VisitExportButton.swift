import SwiftUI
import Photos

struct VisitExportButton: View {
    let event: SmileEvent
    @ObservedObject var store: PhotoStore
    @State private var saving = false
    @State private var message: String?
    @State private var finished = false

    private var completed: Bool {
        store.hasExported(event.id) && !store.needsTimeRepair(event.id)
    }

    private var actionTitle: String {
        store.hasExported(event.id) ? "校正复诊照片拍摄时间" : "保存到「牙套复诊」相册"
    }

    var body: some View {
        if !finished && !store.photos(for: event.id).isEmpty {
            Button {
                Task { await export() }
            } label: {
                Label(saving ? "正在保存…" : actionTitle, systemImage: "photo.badge.plus")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(.teal)
            .disabled(saving)
            .alert("牙套复诊", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("知道了") {
                    finished = completed
                    message = nil
                }
            } message: { Text(message ?? "") }
            .onAppear { finished = completed }
        }
    }

    @MainActor private func export() async {
        guard !saving, !completed else { return }
        saving = true
        defer { saving = false }
        guard await PHPhotoLibrary.requestAuthorization(for: .readWrite) == .authorized else {
            message = "请在设置中为微笑倒数允许完全访问照片，再点保存以创建相册。"
            return
        }
        do {
            if store.hasExported(event.id) {
                let count = try await store.repairTimes(event.id)
                message = "已核对并恢复 \(count) 张复诊照片的拍摄时间。"
                return
            }
            let count = try await store.exportVisits(event)
            message = "已将 \(count) 张照片保存到系统照片的「牙套复诊」相册。"
        } catch {
            message = error.localizedDescription
        }
    }
}

import SwiftUI
import WidgetKit

@main
struct SmileDaysApp: App {
    init() {
        do { try Self.restoreAlbum() }
        catch { Self.restoreError = error.localizedDescription }
    }

    static var restoreError: String?

    private static func restoreAlbum() throws {
        let fm = FileManager.default
        guard let source = Bundle.main.resourceURL?.appendingPathComponent("AlbumRestore"),
              fm.fileExists(atPath: source.path) else { return }
        let folder = try fm.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("SmilePhotos")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let marker = folder.appendingPathComponent(".restored-v1")
        guard !fm.fileExists(atPath: marker.path) else { return }
        let index = folder.appendingPathComponent("photos.json")
        let event = try JSONDecoder().decode(SmileEvent.self, from: Data(contentsOf: source.appendingPathComponent("event.json")))
        let photos = try JSONDecoder().decode([PhotoRecord].self, from: Data(contentsOf: source.appendingPathComponent("photos.json")))
        var current = fm.fileExists(atPath: index.path) ? try JSONDecoder().decode([PhotoRecord].self, from: Data(contentsOf: index)) : []
        for name in photos.map({ $0.filename }) + ["cover-\(event.id.uuidString).img"] {
            let dest = folder.appendingPathComponent(name)
            if !fm.fileExists(atPath: dest.path) { try fm.copyItem(at: source.appendingPathComponent(name), to: dest) }
        }
        let existing = Set(current.map { $0.id })
        current += photos.filter { !existing.contains($0.id) }
        try JSONEncoder().encode(current).write(to: index, options: .atomic)
        var events = SharedData.load()
        if !events.contains(where: { $0.id == event.id }) { events.append(event); try SharedData.save(events) }
        if SharedData.selectedID == nil { SharedData.selectedID = event.id.uuidString }
        try Data().write(to: marker, options: .atomic)
        WidgetCenter.shared.reloadAllTimelines()
    }
    var body: some Scene { WindowGroup { HomeView().environment(\.locale, Locale(identifier: "zh_CN")) } }
}

struct HomeView: View {
    @State private var events = SharedData.load()
    @State private var selectedID = SharedData.selectedID
    @State private var editing: SmileEvent?
    @State private var showingEditor = false
    @State private var errorMessage: String? = SmileDaysApp.restoreError
    @StateObject private var store = PhotoStore()
    @State private var deleting: SmileEvent?

    private var featured: SmileEvent? { events.first(where: { $0.id.uuidString == selectedID }) ?? events.first }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let event = featured {
                        NavigationLink { detail(event.id) } label: { summary(event) }
                            .buttonStyle(.plain)
                            .contextMenu { eventActions(event) }
                        VisitExportButton(event: event, store: store)
                        visitTimeline(event)
                        ForEach(events.filter { $0.id != event.id }) { other in
                            NavigationLink(other.title) { detail(other.id) }
                                .contextMenu { eventActions(other) }
                        }
                    } else {
                        Button("开始记录戴牙套的日子") { editing = nil; showingEditor = true }
                            .buttonStyle(.borderedProminent).padding(.top, 24)
                    }
                }.padding(.horizontal, 16).padding(.vertical, 8)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("微笑倒数")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showingEditor) {
                EventEditor(event: editing) { event in
                    var updated = events
                    if let index = updated.firstIndex(where: { $0.id == event.id }) { updated[index] = event } else { updated.insert(event, at: 0) }
                    persist(updated)
                    if selectedID == nil { select(event) }
                }
            }
            .confirmationDialog("确定删除这个日子？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
                Button("删除日子", role: .destructive) { if let deleting { remove(deleting) }; deleting = nil }
                Button("取消", role: .cancel) { deleting = nil }
            } message: { Text("相册照片不会自动删除。") }
            .alert("保存失败", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) { Button("知道了", role: .cancel) { errorMessage = nil } } message: { Text(errorMessage ?? "") }
        }
    }
    @ViewBuilder private func detail(_ id: UUID) -> some View {
        if let event = events.first(where: { $0.id == id }) {
            EventDetailView(event: event, onEdit: { updated in
                var copy = events
                if let index = copy.firstIndex(where: { $0.id == id }) { copy[index] = updated; persist(copy) }
            }, store: store)
        }
    }
    @ViewBuilder private func eventActions(_ event: SmileEvent) -> some View {
        Button("编辑", systemImage: "pencil") { editing = event; showingEditor = true }
        Button("删除日子", systemImage: "trash", role: .destructive) { deleting = event }
    }

    private func visitTimeline(_ event: SmileEvent) -> some View {
        let photos = store.photos(for: event.id)
        return VStack(alignment: .leading, spacing: 12) {
            NavigationLink { PhotoAlbumView(event: event, store: store) } label: {
                HStack {
                    Text("复诊节点").font(.title2.bold())
                    Spacer()
                    Text("\(photos.count) 张").foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                }.padding(.vertical, 6)
            }.buttonStyle(.plain)
            if photos.isEmpty {
                Text("添加照片后，复诊记录会显示在这里。")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            LazyVStack(spacing: 10) {
                ForEach(photos) { photo in
                    NavigationLink { PhotoDetailView(photo: photo, store: store) } label: {
                        HStack(spacing: 12) {
                            Circle().fill(Color.teal).frame(width: 9, height: 9)
                                .background {
                                    Rectangle().fill(Color.teal.opacity(0.25)).frame(width: 2, height: 94)
                                }
                            HStack(spacing: 14) {
                                Color.teal.opacity(0.10).frame(width: 62, height: 62)
                                    .overlay {
                                        if let image = store.thumbnail(photo) {
                                            Image(uiImage: image).resizable().scaledToFill()
                                        }
                                    }.clipShape(RoundedRectangle(cornerRadius: 11))
                                Text(chineseDate(photo.date))
                                    .font(.headline).foregroundStyle(.primary)
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right")
                                    .font(.caption.bold()).foregroundStyle(.secondary)
                            }
                            .padding(12)
                            .background(Color(uiColor: .secondarySystemGroupedBackground),
                                        in: RoundedRectangle(cornerRadius: 16))
                        }
                    }.buttonStyle(.plain)
                }
            }.clipped()
        }
    }

    private func summary(_ event: SmileEvent) -> some View {
        let days = event.dayDifference()
        return VStack(alignment: .leading, spacing: 12) {
            Label(event.title, systemImage: event.symbol).font(.title.bold()).lineLimit(2)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(days == 0 ? "今天" : String(abs(days)))
                    .font(.system(size: 82, weight: .semibold, design: .rounded)).monospacedDigit()
                if days != 0 { Text(days > 0 ? "天后" : "天").font(.title3) }
            }
            Divider().overlay(.white.opacity(0.35))
            Label("起始日  " + chineseDate(event.date), systemImage: "calendar").font(.body)
        }
        .padding(22).frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.white)
        .background(LinearGradient(colors: [Color(red: 0.09, green: 0.26, blue: 0.28),
                                            Color(red: 0.16, green: 0.42, blue: 0.38)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
    private func persist(_ updated: [SmileEvent]) {
        do { try SharedData.save(updated); events = updated; WidgetCenter.shared.reloadAllTimelines() } catch { errorMessage = error.localizedDescription }
    }
    private func select(_ event: SmileEvent) { SharedData.selectedID = event.id.uuidString; selectedID = event.id.uuidString; WidgetCenter.shared.reloadAllTimelines() }
    private func remove(_ event: SmileEvent) {
        let remaining = events.filter { $0.id != event.id }; persist(remaining)
        if selectedID == event.id.uuidString { selectedID = remaining.first?.id.uuidString; SharedData.selectedID = selectedID; WidgetCenter.shared.reloadAllTimelines() }
    }
}

struct EventEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var date: Date
    @State private var note: String
    @State private var symbol: String
    private let originalID: UUID
    private let onSave: (SmileEvent) -> Void
    private let symbols = ["sparkles", "tooth", "calendar", "heart", "star", "flag"]

    init(event: SmileEvent?, onSave: @escaping (SmileEvent) -> Void) {
        originalID = event?.id ?? UUID()
        _title = State(initialValue: event?.title ?? "")
        _date = State(initialValue: event?.date ?? Date())
        _note = State(initialValue: event?.note ?? "")
        _symbol = State(initialValue: event?.symbol ?? "sparkles")
        self.onSave = onSave
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("记录一个日子") {
                    TextField("名称，例如：戴牙套第一天", text: $title).submitLabel(.done)
                    DatePicker("日期", selection: $date, displayedComponents: .date)
                    TextField("备注（选填）", text: $note, axis: .vertical).lineLimit(2...5)
                }
                Section("图标") {
                    Picker("图标", selection: $symbol) {
                        ForEach(symbols, id: \.self) { name in Image(systemName: name).tag(name) }
                    }.pickerStyle(.segmented)
                }
                Section { Text("未来日期显示倒计时，过去日期显示已经过的天数；日期当天显示「就是今天」。").font(.footnote).foregroundStyle(.secondary) }
            }
            .navigationTitle("编辑日子")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        onSave(SmileEvent(id: originalID, title: title.trimmingCharacters(in: .whitespacesAndNewlines), date: date, note: note, symbol: symbol))
                        dismiss()
                    }.disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

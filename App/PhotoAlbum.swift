import SwiftUI
import PhotosUI
import Photos
import UIKit
import ImageIO
import UniformTypeIdentifiers
import CryptoKit

struct PhotoRecord: Codable, Identifiable {
    var id: UUID
    var eventID: UUID
    var date: Date
    var filename: String
    var digest: String? = nil
}

struct LocalPhotoBundle: Decodable {
    let format: String
    let photos: [LocalPhotoEntry]
}
struct LocalPhotoEntry: Decodable {
    let data: Data
    let date: String?
}

@MainActor final class PhotoStore: ObservableObject {
    @Published var records: [PhotoRecord] = []
    @Published var error: String?
    @Published private(set) var coverRevision = 0
    private var indexUnavailable = false
    private let folder: URL
    private var index: URL { folder.appendingPathComponent("photos.json") }
    init() {
        folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("SmilePhotos", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: index.path) { records = try JSONDecoder().decode([PhotoRecord].self, from: Data(contentsOf: index)) }
        } catch { indexUnavailable = true; self.error = "相册读取失败，已停止修改以保护现有照片：\(error.localizedDescription)" }
    }
    func photos(for event: UUID) -> [PhotoRecord] { records.filter { $0.eventID == event }.sorted { $0.date > $1.date } }
    func image(_ photo: PhotoRecord) -> UIImage? { UIImage(contentsOfFile: folder.appendingPathComponent(photo.filename).path) }
    func thumbnail(_ photo: PhotoRecord) -> UIImage? {
        let url = folder.appendingPathComponent(photo.filename)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 224
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    // Cover images are separate from album records so choosing one never changes the album.
    private func coverURL(_ event: UUID) -> URL { folder.appendingPathComponent("cover-\(event.uuidString).img") }
    func coverImage(for event: UUID) -> UIImage? { (try? Data(contentsOf: coverURL(event))).flatMap { UIImage(data: $0) } }
    func setCover(_ data: Data, for event: UUID) {
        guard UIImage(data: data) != nil else { error = "无法读取这张封面图片。"; return }
        do { try data.write(to: coverURL(event), options: .atomic); coverRevision += 1 }
        catch { self.error = "封面保存失败：\(error.localizedDescription)" }
    }
    func setCover(from photo: PhotoRecord) {
        do { setCover(try Data(contentsOf: folder.appendingPathComponent(photo.filename)), for: photo.eventID) }
        catch { self.error = "无法读取相册照片：\(error.localizedDescription)" }
    }
    func clearCover(for event: UUID) {
        let url = coverURL(event)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do { try FileManager.default.removeItem(at: url); coverRevision += 1 }
        catch { self.error = "封面移除失败：\(error.localizedDescription)" }
    }
    @discardableResult func add(_ data: Data, event: UUID, date: Date) -> Bool {
        guard !indexUnavailable else { error = "相册暂不可写，请先解决读取问题。"; return false }
        guard let image = UIImage(data: data), let jpeg = image.jpegData(compressionQuality: 0.88) else { error = "无法读取这张照片，请尝试其他图片。"; return false }
        let digest = SHA256.hash(data: jpeg).map { String(format: "%02x", $0) }.joined()
        for photo in records where photo.eventID == event {
            let oldDigest = photo.digest ?? (try? Data(contentsOf: folder.appendingPathComponent(photo.filename))).map { SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined() }
            if oldDigest == digest { return true }
        }
        let id = UUID(); let filename = id.uuidString + ".jpg"; let url = folder.appendingPathComponent(filename)
        do {
            try jpeg.write(to: url, options: .atomic)
            let updated = records + [PhotoRecord(id: id, eventID: event, date: date, filename: filename, digest: digest)]
            do { try save(updated); records = updated } catch { try? FileManager.default.removeItem(at: url); throw error }
            return true
        } catch { self.error = "照片保存失败：\(error.localizedDescription)"; return false }
    }
    func updateDate(_ photo: PhotoRecord, date: Date) {
        guard !indexUnavailable else { error = "相册暂不可写，请先解决读取问题。"; return }
        var updated = records
        guard let i = updated.firstIndex(where: { $0.id == photo.id }) else { return }
        updated[i].date = date
        do { try save(updated); records = updated } catch { self.error = "照片日期保存失败：\(error.localizedDescription)" }
    }
    func remove(_ photo: PhotoRecord) {
        guard !indexUnavailable else { error = "相册暂不可写，请先解决读取问题。"; return }
        let updated = records.filter { $0.id != photo.id }
        do { try save(updated); records = updated; try? FileManager.default.removeItem(at: folder.appendingPathComponent(photo.filename)) }
        catch { self.error = "照片删除失败：\(error.localizedDescription)" }
    }
    private func save(_ list: [PhotoRecord]) throws { try JSONEncoder().encode(list).write(to: index, options: .atomic) }
    static func captureDate(_ data: Data) -> Date? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else { return nil }
        let exif = props[kCGImagePropertyExifDictionary as String] as? [String: Any]
        guard let value = exif?[kCGImagePropertyExifDateTimeOriginal as String] as? String else { return nil }
        let format = DateFormatter(); format.locale = Locale(identifier: "en_US_POSIX"); format.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return format.date(from: value)
    }
}

struct PendingPhoto: Identifiable {
    let id = UUID()
    let data: Data
    var date: Date
    let usedFallback: Bool
}

struct EventDetailView: View {
    let event: SmileEvent
    let onEdit: (SmileEvent) -> Void
    @ObservedObject var store: PhotoStore
    @State private var edit = false
    @State private var picker: [PhotosPickerItem] = []
    @State private var showCoverFileImporter = false
    @State private var coverPicker: PhotosPickerItem?
    private var photos: [PhotoRecord] { store.photos(for: event.id) }
    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                GeometryReader { proxy in
                    ZStack {
                        Rectangle().fill(Color.teal.gradient)
                        if let image = store.coverImage(for: event.id) {
                            Image(uiImage: image).resizable().scaledToFill()
                                .frame(width: proxy.size.width, height: 300).clipped()
                            LinearGradient(colors: [.black.opacity(0.25), .black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
                        }
                        VStack(spacing: 12) {
                            Text(event.title).font(.title3.bold()).lineLimit(2)
                            Text(event.dayDifference() == 0 ? "今天" : "\(abs(event.dayDifference()))").font(.system(size: 76, weight: .bold, design: .rounded)).minimumScaleFactor(0.5).lineLimit(1)
                            Text(event.dayDifference() > 0 ? "天后" : "已经过的天数").font(.subheadline)
                            Text("起始日：" + chineseDate(event.date)).font(.subheadline)
                        }.foregroundStyle(.white).padding()
                    }.frame(width: proxy.size.width, height: 300).clipped().clipShape(RoundedRectangle(cornerRadius: 22))
                }.frame(height: 300)
                if !event.note.isEmpty { Text(event.note).frame(maxWidth: .infinity, alignment: .leading).padding().background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14)) }
                VStack(spacing: 12) {
                    HStack(spacing: 10) {
                        NavigationLink { PhotoAlbumView(event: event, store: store) } label: { Label("相册 \(photos.count)", systemImage: "photo.on.rectangle.angled").frame(maxWidth: .infinity) }.buttonStyle(.bordered)
                    }
                    HStack(spacing: 10) {
                        PhotosPicker(selection: $picker, matching: .images) { Label("添加照片", systemImage: "plus").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).tint(Color(red: 0.12, green: 0.44, blue: 0.43))
                        Menu {
                            PhotosPicker(selection: $coverPicker, matching: .images) { Label("从照片选择", systemImage: "photo") }
                            Button { showCoverFileImporter = true } label: { Label("从文件选择", systemImage: "folder") }
                            if store.coverImage(for: event.id) != nil {
                                Button("移除固定背景", role: .destructive) { store.clearCover(for: event.id) }
                            }
                        } label: { Label("固定背景", systemImage: "photo.fill").frame(maxWidth: .infinity) }.buttonStyle(.bordered)
                    }
                }.font(.subheadline)
            }.padding(16)
        }.background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("日子详情").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("编辑") { edit = true } } }
        .sheet(isPresented: $edit) { EventEditor(event: event, onSave: onEdit) }
        .onChange(of: coverPicker) { item in
            guard let item else { return }
            Task {
                do {
                    guard let data = try await item.loadTransferable(type: Data.self) else { store.error = "无法读取这张封面图片。"; coverPicker = nil; return }
                    store.setCover(data, for: event.id)
                } catch { store.error = "无法读取封面：\(error.localizedDescription)" }
                coverPicker = nil
            }
        }
        .fileImporter(isPresented: $showCoverFileImporter, allowedContentTypes: [.image]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size > 0 && size <= 50_000_000 else { store.error = "封面为空或超过 50 MB。"; return }
                store.setCover(try Data(contentsOf: url), for: event.id)
            } catch { store.error = "无法读取封面：\(error.localizedDescription)" }
        }
        .modifier(PhotoImportFlow(event: event, store: store, picker: $picker, showFileImporter: .constant(false)))
    }
}

private struct PhotoImportFlow: ViewModifier {
    let event: SmileEvent
    @ObservedObject var store: PhotoStore
    @Binding var picker: [PhotosPickerItem]
    @Binding var showFileImporter: Bool
    @State private var pending: [PendingPhoto] = []
    @State private var importing = false
    @State private var pendingError: String?
    @State private var showingDate = false

    func body(content: Content) -> some View {
        content
        .onChange(of: picker) { items in
            guard !items.isEmpty else { return }
            importing = true
            Task {
                var loaded: [PendingPhoto] = []
                var failures = 0
                for item in items {
                    do {
                        guard let data = try await item.loadTransferable(type: Data.self) else { failures += 1; continue }
                        let authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
                        var assetDate: Date?
                        if (authorization == .authorized || authorization == .limited), let id = item.itemIdentifier {
                            assetDate = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject?.creationDate
                        }
                        let date = assetDate ?? PhotoStore.captureDate(data)
                        loaded.append(PendingPhoto(data: data, date: date ?? Date(), usedFallback: date == nil))
                    } catch { failures += 1 }
                }
                picker = []; importing = false; pending = loaded
                pendingError = failures > 0 ? "有 \(failures) 张照片无法读取，请稍后重新选择。" : nil
                if !loaded.isEmpty { showingDate = true }
                else { store.error = pendingError ?? "没有可导入的照片。" }
            }
        }
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size > 0 && size <= 300_000_000 else { store.error = "文件为空或超过 300 MB，请分批导入。"; return }
                let bundle = try JSONDecoder().decode(LocalPhotoBundle.self, from: Data(contentsOf: url))
                guard bundle.format == "smiledays-photos-v1", !bundle.photos.isEmpty, bundle.photos.count <= 100 else { store.error = "不是有效的微笑倒数照片包，或照片超过 100 张。"; return }
                let dateOnly = DateFormatter()
                dateOnly.locale = Locale(identifier: "en_US_POSIX")
                dateOnly.dateFormat = "yyyy-MM-dd"
                let formatter = ISO8601DateFormatter()
                pending = bundle.photos.map { photo in
                    let date = photo.date.flatMap { dateOnly.date(from: $0) ?? formatter.date(from: $0) } ?? PhotoStore.captureDate(photo.data)
                    return PendingPhoto(data: photo.data, date: date ?? Date(), usedFallback: date == nil)
                }
                pendingError = nil; showingDate = true
            } catch { store.error = "无法读取照片包：\(error.localizedDescription)" }
        }
        .overlay { if importing { ProgressView("正在读取照片…").padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12)) } }
        .sheet(isPresented: $showingDate, onDismiss: { pending = []; pendingError = nil }) {
            NavigationStack {
                Form {
                    if let pendingError { Section { Text(pendingError).foregroundStyle(.red) } }
                    Section("核对照片日期") {
                        ForEach($pending) { $photo in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    if let image = UIImage(data: photo.data) { Image(uiImage: image).resizable().scaledToFill().frame(width: 58, height: 58).clipped().clipShape(RoundedRectangle(cornerRadius: 6)) }
                                    DatePicker("日期", selection: $photo.date, displayedComponents: .date)
                                }
                                Text(photo.usedFallback ? "未找到拍摄日期，已默认今天；请按需要修改。" : "已读取照片日期，可修改。")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }.padding(.vertical, 4)
                        }
                    }
                }.navigationTitle("添加照片（\(pending.count)）").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { showingDate = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            var savedIDs = Set<UUID>()
                            for photo in pending {
                                if store.add(photo.data, event: event.id, date: photo.date) { savedIDs.insert(photo.id) }
                                else { break }
                            }
                            pending.removeAll { savedIDs.contains($0.id) }
                            if pending.isEmpty { showingDate = false }
                            else { pendingError = store.error ?? "部分照片保存失败，请重试。"; store.error = nil }
                        }
                    }
                }
            }
        }
        .alert("相册", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) { Button("知道了", role: .cancel) { store.error = nil } } message: { Text(store.error ?? "") }
    }
}

struct PhotoAlbumView: View {
    let event: SmileEvent
    @ObservedObject var store: PhotoStore
    @State private var picker: [PhotosPickerItem] = []
    @State private var showFileImporter = false
    @State private var timeline = false
    @State private var selected: PhotoRecord?
    private let columns = [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())]
    private func days(_ date: Date) -> Int {
        let cal = Calendar.current
        return cal.dateComponents([.day], from: cal.startOfDay(for: event.date), to: cal.startOfDay(for: date)).day ?? 0
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack { VStack(alignment: .leading) { Text(event.title).font(.headline); Text("起始日：" + chineseDate(event.date)).font(.caption).foregroundStyle(.secondary) }; Spacer(); Text("\(abs(event.dayDifference())) 天").font(.title.bold()) }.padding()
            Picker("查看方式", selection: $timeline) { Text("全部").tag(false); Text("时间轴").tag(true) }.pickerStyle(.segmented).padding(.horizontal).padding(.bottom, 12)
            ScrollView {
                if store.photos(for: event.id).isEmpty { ContentUnavailableView("还没有照片", systemImage: "photo.on.rectangle", description: Text("返回详情页，点击“添加照片”。")) }
                else if timeline {
                    LazyVStack(alignment: .leading, spacing: 22) {
                        ForEach(store.photos(for: event.id)) { photo in
                            Button { selected = photo } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(chineseDate(photo.date)).font(.caption).foregroundStyle(.secondary)
                                    Text("\(event.title)  \(days(photo.date)) 天").font(.headline).foregroundStyle(.primary)
                                    if let image = store.image(photo) { Image(uiImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 12)) }
                                }
                            }.buttonStyle(.plain)
                        }
                    }.padding()
                } else {
                    LazyVGrid(columns: columns, spacing: 6) {
                        ForEach(store.photos(for: event.id)) { photo in
                            Button { selected = photo } label: {
                                ZStack(alignment: .bottom) {
                                    GeometryReader { proxy in
                                        if let image = store.image(photo) { Image(uiImage: image).resizable().scaledToFill().frame(width: proxy.size.width, height: proxy.size.height).clipped() }
                                        else { Color.gray.opacity(0.2) }
                                    }.clipped()
                                    VStack(spacing: 0) { Text(days(photo.date) == 0 ? "这一天" : "\(days(photo.date)) 天").font(.title2.bold()); Text(chineseDate(photo.date)).font(.caption2) }.foregroundStyle(.white).shadow(radius: 3).padding(5).frame(maxWidth: .infinity).background(.black.opacity(0.3))
                                }.frame(height: 120).clipped().clipShape(RoundedRectangle(cornerRadius: 8))
                            }.buttonStyle(.plain)
                        }
                    }.padding(8)
                }
            }
            HStack {
                PhotosPicker(selection: $picker, matching: .images) { Label("选择照片", systemImage: "plus.circle.fill") }.buttonStyle(.borderedProminent).tint(Color(red: 0.12, green: 0.44, blue: 0.43))
                Button { showFileImporter = true } label: { Label("从文件导入", systemImage: "folder") }.buttonStyle(.bordered)
            }.padding()
        }.navigationTitle("倒数日相册").navigationBarTitleDisplayMode(.inline)
        .modifier(PhotoImportFlow(event: event, store: store, picker: $picker, showFileImporter: $showFileImporter))
        .sheet(item: $selected) { photo in PhotoDetailView(photo: photo, store: store) }
    }
}

struct PhotoDetailView: View {
    @Environment(\.dismiss) private var dismiss
    let photo: PhotoRecord
    @ObservedObject var store: PhotoStore
    @State private var date: Date
    @State private var confirmDelete = false
    init(photo: PhotoRecord, store: PhotoStore) { self.photo = photo; self.store = store; _date = State(initialValue: photo.date) }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack {
                    if let image = store.image(photo) { Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 500).clipped() }
                    DatePicker("照片日期", selection: $date, displayedComponents: .date).padding()
                    Button("设为详情背景") { store.setCover(from: photo); if store.error == nil { dismiss() } }.buttonStyle(.bordered)
                    Button("删除照片", role: .destructive) { confirmDelete = true }.padding()
                }
            }.navigationTitle("照片详情").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存") { store.updateDate(photo, date: date); dismiss() } }
            }
            .confirmationDialog("确定删除这张照片？", isPresented: $confirmDelete) {
                Button("删除照片", role: .destructive) { store.remove(photo); dismiss() }
            }
        }
    }
}

extension PhotoStore {
    private func receipt(_ id: UUID) -> URL {
        folder.appendingPathComponent("export-\(id.uuidString).txt")
    }

    func hasExported(_ id: UUID) -> Bool {
        FileManager.default.fileExists(atPath: receipt(id).path) ||
            UserDefaults.standard.bool(forKey: receipt(id).lastPathComponent)
    }

    func exportVisits(_ event: SmileEvent) async throws -> Int {
        let visits = photos(for: event.id).reversed()
        var entries = visits.map { (folder.appendingPathComponent($0.filename), $0.date) }
        let cover = coverURL(event.id)
        if FileManager.default.fileExists(atPath: cover.path) {
            entries.append((cover, event.date))
        }
        let resources = try entries.map { url, date -> (Data, Date) in
            let data = try Data(contentsOf: url)
            guard CGImageSourceCreateWithData(data as CFData, nil) != nil else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return (data, Self.captureDate(data) ?? date)
        }
        let originals = await Task.detached(priority: .userInitiated) {
            resources.map { VisitOriginal.find(data: $0.0, date: $0.1) }
        }.value
        try await PHPhotoLibrary.shared().performChanges {
            let album = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: "牙套复诊")
            var assets = [NSObject]()
            for (index, resource) in resources.enumerated() {
                if let original = originals[index] {
                    assets.append(original)
                    continue
                }
                let (data, date) = resource
                let photo = PHAssetCreationRequest.forAsset()
                photo.creationDate = date
                photo.addResource(with: .photo, data: data, options: nil)
                if let placeholder = photo.placeholderForCreatedAsset { assets.append(placeholder) }
            }
            album.addAssets(assets as NSArray)
        }
        let marker = receipt(event.id)
        UserDefaults.standard.set(true, forKey: marker.lastPathComponent)
        let report = originals.enumerated().map { index, asset in "\(index) \(asset == nil ? "copy" : "original") \(asset?.creationDate ?? resources[index].1)" }.joined(separator: "\n")
        try? report.write(to: marker, atomically: true, encoding: .utf8)
        return resources.count
    }
}

private enum VisitOriginal {
    static func find(data: Data, date: Date) -> PHAsset? {
        guard let image = UIImage(data: data), let reference = pixels(image) else { return nil }
        let calendar = Calendar.current
        guard let interval = calendar.dateInterval(of: .day, for: date) else { return nil }
        let query = PHFetchOptions()
        query.predicate = NSPredicate(format: "creationDate >= %@ AND creationDate < %@", interval.start as NSDate, interval.end as NSDate)
        let results = PHAsset.fetchAssets(with: .image, options: query)
        let options = PHImageRequestOptions()
        options.isSynchronous = true
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .exact
        var best: PHAsset?
        var minimum = 6.0
        for index in 0..<results.count {
            let asset = results.object(at: index)
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 160, height: 160),
                                                  contentMode: .aspectFit, options: options) { candidate, _ in
                guard let candidate, let bytes = pixels(candidate) else { return }
                var total = 0
                for i in bytes.indices { total += abs(Int(bytes[i]) - Int(reference[i])) }
                let difference = Double(total) / Double(bytes.count)
                if difference < minimum {
                    minimum = difference
                    best = asset
                }
            }
        }
        return best
    }

    static func pixels(_ image: UIImage) -> [UInt8]? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = CGSize(width: 32, height: 32)
        let rendered = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let cg = rendered.cgImage else { return nil }
        var bytes = [UInt8](repeating: 0, count: 4096)
        let success = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: 32, height: 32, bitsPerComponent: 8,
                                          bytesPerRow: 128, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(cg, in: CGRect(origin: .zero, size: size))
            return true
        }
        return success ? bytes : nil
    }
}

extension PhotoStore {
    private func timeMarker(_ id: UUID) -> URL {
        folder.appendingPathComponent("times-\(id.uuidString).json")
    }

    private func restoredTimes(_ id: UUID) -> [PhotoRecord] {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("AlbumRestore/photos.json"),
              let data = try? Data(contentsOf: url),
              let entries = try? JSONDecoder().decode([PhotoRecord].self, from: data) else { return [] }
        return entries.filter { $0.eventID == id }
    }

    func needsTimeRepair(_ id: UUID) -> Bool {
        guard !FileManager.default.fileExists(atPath: timeMarker(id).path) else { return false }
        return restoredTimes(id).contains { original in
            records.contains { $0.id == original.id && $0.date < original.date }
        }
    }

    func repairTimes(_ id: UUID) async throws -> Int {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title == %@", "牙套复诊")
        let albums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: options)
        let failure = NSError(domain: "SmileDays", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法逐张确认复诊照片，请检查相簿名称及照片权限。"])
        guard albums.count == 1, let album = albums.firstObject else { throw failure }
        let assets = PHAsset.fetchAssets(in: album, options: nil)
        var changes: [(PHAsset, PhotoRecord)] = []
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        for target in restoredTimes(id) {
            let midnight = calendar.startOfDay(for: target.date)
            guard let current = records.first(where: { $0.id == target.id }),
                  current.date == midnight, target.date > midnight else { continue }
            let matches = (0..<assets.count).map { assets.object(at: $0) }.filter {
                $0.mediaType == .image && ($0.creationDate == midnight || $0.creationDate == target.date)
            }
            guard matches.count == 1, let asset = matches.first else { throw failure }
            changes.append((asset, target))
        }
        guard !changes.isEmpty else { throw failure }
        let pending = changes.filter { $0.0.creationDate != $0.1.date }
        if !pending.isEmpty {
            try await PHPhotoLibrary.shared().performChanges {
                for (asset, record) in pending {
                    PHAssetChangeRequest(for: asset).creationDate = record.date
                }
            }
        }
        let refreshed = PHAsset.fetchAssets(withLocalIdentifiers: changes.map { $0.0.localIdentifier }, options: nil)
        var updated = records
        for (asset, target) in changes {
            guard (0..<refreshed.count).contains(where: {
                let item = refreshed.object(at: $0)
                return item.localIdentifier == asset.localIdentifier && item.creationDate == target.date
            }) else { throw failure }
            if let index = updated.firstIndex(where: { $0.id == target.id }),
               updated[index].date == calendar.startOfDay(for: target.date) {
                updated[index].date = target.date
            }
        }
        try save(updated)
        records = updated
        try JSONEncoder().encode(changes.map { $0.1.date }).write(to: timeMarker(id), options: .atomic)
        return changes.count
    }
}

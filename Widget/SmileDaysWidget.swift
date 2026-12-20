import SwiftUI
import WidgetKit
import UIKit
import ImageIO

// Optional resources are injected locally after building the unsigned IPA.
// This is a snapshot for installations where App Group sharing is unavailable;
// it does not automatically follow changes made in the app.
private struct WidgetFallback: Decodable {
    let title: String
    let date: String
}

private enum WidgetLocalData {
    static func event() -> SmileEvent? {
        guard let url = Bundle.main.url(forResource: "SmileWidgetFallback", withExtension: "plist"),
              let data = try? Data(contentsOf: url),
              let fallback = try? PropertyListDecoder().decode(WidgetFallback.self, from: data) else { return nil }
        let title = fallback.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        guard let date = formatter.date(from: fallback.date), formatter.string(from: date) == fallback.date else { return nil }
        return SmileEvent(title: title, date: date)
    }
    // Decode a thumbnail instead of the full-size photo to fit WidgetKit's memory budget.
    static let background: UIImage? = {
        guard let url = Bundle.main.url(forResource: "SmileWidgetBackground", withExtension: "heic"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1200,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }()
    static func matches(_ a: SmileEvent, _ b: SmileEvent) -> Bool {
        a.title == b.title && Calendar.current.isDate(a.date, inSameDayAs: b.date)
    }
}

struct SmileEntry: TimelineEntry {
    let date: Date
    let event: SmileEvent?
    let usesLocalBackground: Bool
}

struct SmileProvider: TimelineProvider {
    private func entry(at date: Date) -> SmileEntry {
        let fallback = WidgetLocalData.event()
        let event = SharedData.widgetEvent() ?? fallback
        let matchesPhoto = event.flatMap { selected in fallback.map { WidgetLocalData.matches(selected, $0) } } ?? false
        return SmileEntry(date: date, event: event, usesLocalBackground: matchesPhoto && WidgetLocalData.background != nil)
    }
    func placeholder(in context: Context) -> SmileEntry {
        SmileEntry(date: Date(), event: SmileEvent(title: "重要日子", date: Date()), usesLocalBackground: false)
    }
    func getSnapshot(in context: Context, completion: @escaping (SmileEntry) -> Void) {
        completion(entry(at: Date()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<SmileEntry>) -> Void) {
        let now = Date()
        let start = Calendar.current.startOfDay(for: now)
        // Future entries let the day count advance each day without relying on a
        // precise background refresh; WidgetKit may still delay its own rendering.
        var entries = [entry(at: now)]
        for day in 1...14 {
            if let next = Calendar.current.date(byAdding: .day, value: day, to: start) { entries.append(entry(at: next)) }
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

struct SmileWidgetView: View {
    let entry: SmileEntry
    @Environment(\.widgetFamily) private var family
    var body: some View {
        Group {
            if let event = entry.event {
                VStack(alignment: .leading, spacing: 4) {
                    Text(event.title).frame(maxWidth: .infinity, alignment: .center).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                    if event.dayDifference(on: entry.date) == 0 {
                        Text("今天").font(.system(size: family == .systemSmall ? 34 : 42, weight: .medium, design: .rounded))
                    } else {
                        Text("\(abs(event.dayDifference(on: entry.date)))")
                            .font(.system(size: family == .systemSmall ? 72 : 78, weight: .medium, design: .rounded))
                            .minimumScaleFactor(0.45).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Text(chineseDate(event.date)).frame(maxWidth: .infinity, alignment: .center).font(.caption2).lineLimit(1).minimumScaleFactor(0.7)
                }
                .foregroundStyle(entry.usesLocalBackground ? Color.white : Color(red: 0.09, green: 0.26, blue: 0.28))
                .shadow(color: entry.usesLocalBackground ? .black.opacity(0.65) : .clear, radius: 3)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Image(systemName: "sparkles").foregroundStyle(.indigo)
                    Text("记录你的\n微笑旅程").font(.headline)
                    Text("打开 App 添加日子").font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .containerBackground(for: .widget) {
            if entry.usesLocalBackground, let image = WidgetLocalData.background {
                GeometryReader { geometry in
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped().overlay(Color.black.opacity(0.25))
                }
            } else {
                LinearGradient(colors: [Color(red: 0.94, green: 0.97, blue: 0.94), Color(red: 0.77, green: 0.89, blue: 0.84)], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
    }
}

@main
struct SmileDaysWidget: Widget {
    let kind = "SmileDaysWidget"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: SmileProvider()) { entry in SmileWidgetView(entry: entry) }
            .configurationDisplayName("微笑倒数")
            .description("在桌面查看正畸或复诊日子。")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

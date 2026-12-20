import Foundation

// Both the app and widget must use exactly the same App Group identifier.
enum SharedData {
    static let groupID = "group.com.example.smiledays"
    static let key = "smile-events-v1"
    static let selectedKey = "widget-event-id-v1"
    static var defaults: UserDefaults? { UserDefaults(suiteName: groupID) }

    static func load() -> [SmileEvent] {
        guard let data = defaults?.data(forKey: key),
              let events = try? JSONDecoder().decode([SmileEvent].self, from: data) else { return [] }
        return events
    }
    static func save(_ events: [SmileEvent]) throws {
        guard let defaults else { throw StorageError.unavailable }
        let data = try JSONEncoder().encode(events)
        defaults.set(data, forKey: key)
    }
    static var selectedID: String? {
        get { defaults?.string(forKey: selectedKey) }
        set { defaults?.set(newValue, forKey: selectedKey) }
    }
    static func widgetEvent() -> SmileEvent? {
        let events = load()
        return events.first(where: { $0.id.uuidString == selectedID }) ?? events.first
    }
    enum StorageError: LocalizedError {
        case unavailable
        var errorDescription: String? { "无法访问共享存储。请检查 App 和小组件的 App Group 配置。" }
    }
}

struct SmileEvent: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var title: String
    var date: Date
    var note: String = ""
    var symbol: String = "sparkles"

    func dayDifference(on now: Date = Date()) -> Int {
        let calendar = Calendar.current
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
            to: calendar.startOfDay(for: date)).day ?? 0
    }
    func relation(on now: Date = Date()) -> String {
        let difference = dayDifference(on: now)
        return difference > 0 ? "还有" : (difference < 0 ? "已经" : "就是今天")
    }
}

// Date text is consistently shown in Chinese regardless of the system language.
func chineseDate(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "zh_CN")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.dateFormat = "yyyy年M月d日"
    return formatter.string(from: date)
}

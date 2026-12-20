import Foundation

// Run with the shared production model, without a simulator or a signing team.
let calendar = Calendar(identifier: .gregorian)
func localDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
}

let start = localDate(2024, 2, 29, 17)
let event = SmileEvent(title: "示例", date: start, note: "中文备注")
precondition(event.dayDifference(on: localDate(2024, 2, 29, 1)) == 0)
precondition(event.dayDifference(on: localDate(2024, 2, 28, 23)) == 1)
precondition(event.dayDifference(on: localDate(2024, 3, 1, 0)) == -1)
precondition(chineseDate(start) == "2024年2月29日")
let data = try JSONEncoder().encode([event])
let decoded = try JSONDecoder().decode([SmileEvent].self, from: data)
precondition(decoded == [event])
print("Calendar and event storage checks passed.")

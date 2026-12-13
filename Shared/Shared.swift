import Foundation
import SwiftUI

// Shared by the app, widgets, watch app and watch widgets. No Firebase here.

enum Kind: String, CaseIterable, Identifiable, Codable {
    case tasks, reminders, groceries, notes, bills, events
    var id: String { rawValue }
    var title: String {
        switch self {
        case .tasks: "Tasks"; case .reminders: "Reminders"; case .groceries: "Groceries"
        case .notes: "Notes"; case .bills: "Bills"; case .events: "Calendar"
        }
    }
    var icon: String {
        switch self {
        case .tasks: "checklist"; case .reminders: "bell"; case .groceries: "cart"
        case .notes: "note.text"; case .bills: "creditcard"; case .events: "calendar"
        }
    }
    /// Hearth palette: same values as web (App.jsx KINDS) and Android.
    var color: Color {
        switch self {
        case .tasks: Color(hex: 0x3E6FB0); case .reminders: Color(hex: 0xD9822B)
        case .groceries: Color(hex: 0x4F8A3C); case .notes: Color(hex: 0xC59A1E)
        case .bills: Color(hex: 0x7B5299); case .events: Color(hex: 0xC2414B)
        }
    }
    var singular: String {
        switch self {
        case .tasks: "task"; case .reminders: "reminder"; case .groceries: "item"
        case .notes: "note"; case .bills: "bill"; case .events: "event"
        }
    }
    var hasDate: Bool { self != .notes && self != .groceries }
    var dateRequired: Bool { self == .reminders || self == .events || self == .bills }
    var checkable: Bool { self != .notes && self != .events }
}

struct DayMeals: Codable, Hashable {
    var breakfast = "", lunch = "", dinner = ""
    init(breakfast: String = "", lunch: String = "", dinner: String = "") { self.breakfast = breakfast; self.lunch = lunch; self.dinner = dinner }
    // Tolerate partial docs (Siri and other clients may set a single meal).
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        breakfast = try c.decodeIfPresent(String.self, forKey: .breakfast) ?? ""
        lunch = try c.decodeIfPresent(String.self, forKey: .lunch) ?? ""
        dinner = try c.decodeIfPresent(String.self, forKey: .dinner) ?? ""
    }
}

private let dayFmt: DateFormatter = {
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f
}()
func dayKey(_ d: Date) -> String { dayFmt.string(from: d) }

struct SnapItem: Codable, Hashable, Identifiable { var id: String; var title: String; var date: Date?; var amount: Double? }

/// What widgets and the watch see: today/tomorrow meals and open items, written by the phone app.
struct Snapshot: Codable {
    var meals: [String: DayMeals] = [:]
    var lists: [String: [SnapItem]] = [:]

    static let group = "group.com.purvt.HomeBase"
    static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?.appendingPathComponent("snapshot.json")
    }
    static func load() -> Snapshot {
        url.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(Snapshot.self, from: $0) } ?? Snapshot()
    }
    func save() { if let url = Self.url, let d = try? JSONEncoder().encode(self) { try? d.write(to: url, options: .atomic) } }

    func items(_ k: Kind) -> [SnapItem] { lists[k.rawValue] ?? [] }
    var today: DayMeals { meals[dayKey(.now)] ?? DayMeals() }

    /// The meal coming up next by time of day.
    var nextMeal: (label: String, dish: String) {
        let h = Calendar.current.component(.hour, from: .now), m = today
        if h < 10 { return ("Breakfast", m.breakfast) }
        if h < 15 { return ("Lunch", m.lunch) }
        return ("Dinner", m.dinner)
    }

    static let sample = Snapshot(
        meals: [dayKey(.now): DayMeals(breakfast: "Oatmeal", lunch: "Dal & rice", dinner: "Paneer tikka")],
        lists: ["tasks": [SnapItem(id: "1", title: "Water plants"), SnapItem(id: "2", title: "Call plumber")],
                "groceries": [SnapItem(id: "3", title: "Milk"), SnapItem(id: "4", title: "Eggs")],
                "reminders": [SnapItem(id: "5", title: "Pick up kids", date: .now.addingTimeInterval(3600))],
                "bills": [SnapItem(id: "6", title: "Electricity", date: .now.addingTimeInterval(86400 * 3), amount: 84)]])
}

extension Color {
    init(hex: UInt32) { self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }
}

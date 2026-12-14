import Foundation
import SwiftUI

// Shared by the app, widgets, watch app and watch widgets. No Firebase here.

enum Kind: String, CaseIterable, Identifiable, Codable {
    case tasks, reminders, groceries, notes, bills, events, vault
    var id: String { rawValue }
    var title: String {
        switch self {
        case .tasks: "Tasks"; case .reminders: "Reminders"; case .groceries: "Groceries"
        case .notes: "Notes"; case .bills: "Bills"; case .events: "Calendar"; case .vault: "Home info"
        }
    }
    var icon: String {
        switch self {
        case .tasks: "checklist"; case .reminders: "bell"; case .groceries: "cart"
        case .notes: "note.text"; case .bills: "creditcard"; case .events: "calendar"; case .vault: "key"
        }
    }
    /// Hearth palette: same values as web (App.jsx KINDS) and Android.
    var color: Color {
        switch self {
        case .tasks: Color(hex: 0x3E6FB0); case .reminders: Color(hex: 0xD9822B)
        case .groceries: Color(hex: 0x4F8A3C); case .notes: Color(hex: 0xC59A1E)
        case .bills: Color(hex: 0x7B5299); case .events: Color(hex: 0xC2414B); case .vault: Color(hex: 0x5D6B7A)
        }
    }
    var singular: String {
        switch self {
        case .tasks: "task"; case .reminders: "reminder"; case .groceries: "item"
        case .notes: "note"; case .bills: "bill"; case .events: "event"; case .vault: "entry"
        }
    }
    /// Notes and Home info are free-form cards: no date, no checkbox.
    var isNote: Bool { self == .notes || self == .vault }
    var hasDate: Bool { !isNote && self != .groceries }
    var repeats: Bool { self == .tasks || self == .reminders || self == .bills }
    var dateRequired: Bool { self == .reminders || self == .events || self == .bills }
    var checkable: Bool { !isNote && self != .events }
}

/// Repeat rule stored as `every`: "day", "week" or "month". Same logic on web and Android.
let repeatOptions = [("", "Never"), ("day", "Daily"), ("week", "Weekly"), ("month", "Monthly")]
/// Next occurrence after now, stepping from the current due date.
func nextDate(_ from: Date, _ every: String) -> Date? {
    let unit: Calendar.Component? = ["day": .day, "week": .weekOfYear, "month": .month][every]
    guard let unit else { return nil }
    var d = from
    repeat { d = Calendar.current.date(byAdding: unit, value: 1, to: d) ?? d } while d <= .now
    return d
}

/// Grocery aisles, in store-walk order. `guessAisle` fills one in from the item name.
let aisles = ["Produce", "Dairy & eggs", "Meat & fish", "Bakery", "Pantry", "Frozen", "Drinks", "Household", "Other"]
private let aisleWords: [String: [String]] = [
    "Produce": ["apple", "banana", "onion", "tomato", "potato", "lettuce", "spinach", "carrot", "lemon", "lime", "garlic", "ginger", "fruit", "berr", "avocado", "cucumber", "pepper", "coriander", "cilantro", "mint", "grape", "orange", "mango"],
    "Dairy & eggs": ["milk", "egg", "cheese", "yogurt", "yoghurt", "butter", "cream", "paneer", "curd", "ghee"],
    "Meat & fish": ["chicken", "beef", "pork", "lamb", "mutton", "fish", "salmon", "shrimp", "prawn", "turkey", "bacon", "sausage"],
    "Bakery": ["bread", "bagel", "bun", "roll", "croissant", "tortilla", "naan", "cake", "muffin"],
    "Pantry": ["rice", "pasta", "flour", "sugar", "salt", "oil", "dal", "lentil", "bean", "cereal", "oat", "spice", "sauce", "honey", "jam", "coffee", "tea", "nut", "atta"],
    "Frozen": ["frozen", "ice cream", "peas"],
    "Drinks": ["juice", "soda", "water", "beer", "wine", "cola"],
    "Household": ["soap", "detergent", "tissue", "toilet", "paper towel", "shampoo", "toothpaste", "bin bag", "trash bag", "sponge", "foil", "battery", "bulb"],
]
func guessAisle(_ title: String) -> String {
    let t = title.lowercased()
    return aisles.first { a in aisleWords[a]?.contains { t.contains($0) } ?? false } ?? "Other"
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

struct SnapItem: Codable, Hashable, Identifiable {
    var id: String; var title: String; var date: Date?; var amount: Double?
    var note: String? = nil, tag: String? = nil // tag: quantity ("2 kg") or "↻" for repeating
    var line: String { tag.map { "\(title)  \($0)" } ?? title }
}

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

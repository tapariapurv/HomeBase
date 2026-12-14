import Foundation
import Combine
import WidgetKit
import UIKit
import FirebaseAuth
import FirebaseFirestore

/// One shape for every list feature; `Kind` decides which fields show.
struct Item: Codable, Identifiable, Hashable {
    @DocumentID var id: String? = nil
    var title = ""
    var note = ""
    var date: Date?
    var done = false
    var amount: Double?
    var createdAt = Date()
    var by: String? // creator uid, so push skips them
    var every: String? // repeat rule: "day" | "week" | "month"
    var aisle: String? // groceries only
    var qty: Double?, unit: String? // groceries only; nil qty = 1
    var byName: String?, doneBy: String?, doneAt: Date? // who added / last checked off

    /// Checking off a repeating item moves it to its next date instead of marking it done.
    var completed: Item {
        var i = self
        if !done, let e = every, let n = nextDate(date ?? .now, e) { i.date = n } else { i.done.toggle() }
        if i.done || i.date != date { i.doneBy = Item.me; i.doneAt = .now } else { i.doneBy = nil; i.doneAt = nil }
        return i
    }
    static var me: String? { Auth.auth().currentUser.map { $0.displayName ?? $0.email?.components(separatedBy: "@").first ?? "" } }
    var qtyLabel: String? { unit.map { "\((qty ?? 1).formatted()) \($0)" } ?? (qty ?? 1 > 1 ? "×\((qty ?? 1).formatted())" : nil) }
}

let units = ["", "kg", "g", "lb", "L", "ml", "pack", "dozen"]
let cleanupOptions = [(30, "1 month"), (90, "3 months"), (180, "6 months"), (365, "1 year"), (0, "Never")]

final class Live: ObservableObject {
    @Published var items: [Item] = []
    @Published var toast: String?
    /// Days to keep completed items (household setting, 0 = forever).
    static var keepDays = 180
    private let ref: CollectionReference
    private var reg: ListenerRegistration?
    init(_ hid: String, _ kind: Kind) {
        ref = Firestore.firestore().collection("households").document(hid).collection(kind.rawValue)
        #if DEBUG
        if Demo.on { items = Demo.items(kind); return }
        #endif
        reg = ref.addSnapshotListener { [weak self] s, _ in
            let all = s?.documents.compactMap { try? $0.data(as: Item.self) } ?? []
            let cut = Date.now.addingTimeInterval(-Double(Live.keepDays) * 86400)
            if Live.keepDays > 0 { for i in all where i.done && (i.doneAt ?? i.createdAt) < cut { self?.delete(i) } }
            self?.items = kind.isNote
                ? all.sorted { $0.createdAt > $1.createdAt }
                : all.sorted { ($0.done ? 1 : 0, $0.date ?? .distantFuture, $0.createdAt) < ($1.done ? 1 : 0, $1.date ?? .distantFuture, $1.createdAt) }
        }
    }
    deinit { reg?.remove() }
    func save(_ item: Item) {
        #if DEBUG
        if Demo.on {
            var i = item; if i.id == nil { i.id = UUID().uuidString }
            if let n = items.firstIndex(where: { $0.id == i.id }) { items[n] = i } else { items.append(i) }
            return
        }
        #endif
        if let id = item.id { try? ref.document(id).setData(from: item); return }
        if ref.collectionID == Kind.groceries.rawValue, var dup = items.first(where: { !$0.done && $0.title.lowercased() == item.title.lowercased() }) {
            dup.qty = (dup.qty ?? 1) + 1; save(dup)
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            toast = "\(dup.title) is already on the list. Quantity now \(dup.qtyLabel ?? "")."
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { [weak self] in self?.toast = nil }
            return
        }
        var i = item; i.by = Auth.auth().currentUser?.uid; i.byName = Item.me
        if ref.collectionID == Kind.groceries.rawValue, i.aisle == nil { i.aisle = guessAisle(i.title) }
        _ = try? ref.addDocument(from: i)
    }
    func delete(_ item: Item) {
        #if DEBUG
        if Demo.on { items.removeAll { $0.id == item.id }; return }
        #endif
        if let id = item.id { ref.document(id).delete() } }
}

final class Meals: ObservableObject {
    @Published var days: [String: DayMeals] = [:]
    private let ref: CollectionReference
    private var reg: ListenerRegistration?
    init(_ hid: String) {
        ref = Firestore.firestore().collection("households").document(hid).collection("meals")
        #if DEBUG
        if Demo.on { days = Demo.meals; return }
        #endif
        reg = ref.addSnapshotListener { [weak self] s, _ in
            self?.days = Dictionary(uniqueKeysWithValues: (s?.documents ?? []).compactMap { d in
                (try? d.data(as: DayMeals.self)).map { (d.documentID, $0) } })
        }
    }
    deinit { reg?.remove() }
    func set(_ key: String, _ m: DayMeals) {
        #if DEBUG
        if Demo.on { days[key] = m; return }
        #endif
        try? ref.document(key).setData(from: m)
    }
}

/// Holds every live list; re-publishes changes for Today, and mirrors a snapshot to widgets + watch.
final class Store: ObservableObject {
    let lists: [Kind: Live]
    let meals: Meals
    private var subs: [AnyCancellable] = []
    init(_ hid: String) {
        lists = Dictionary(uniqueKeysWithValues: Kind.allCases.map { ($0, Live(hid, $0)) })
        meals = Meals(hid)
        subs = lists.values.map { $0.objectWillChange.sink { [weak self] in self?.objectWillChange.send() } }
            + [meals.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }]
        subs.append(objectWillChange.debounce(for: .seconds(1), scheduler: RunLoop.main).sink { [weak self] in self?.publish() })
    }
    subscript(_ k: Kind) -> Live { lists[k]! }

    private func publish() {
        var s = Snapshot()
        for d in [Date.now, .now.addingTimeInterval(86400)] { s.meals[dayKey(d)] = meals.days[dayKey(d)] }
        let start = Calendar.current.startOfDay(for: .now)
        for (k, live) in lists where k != .notes {
            s.lists[k.rawValue] = live.items.filter { !$0.done && (k != .events || ($0.date ?? .now) >= start) }
                .prefix(20).map { SnapItem(id: $0.id ?? "", title: $0.title, date: $0.date, amount: $0.amount,
                                           note: k == .vault ? $0.note : nil, tag: $0.qtyLabel ?? $0.every.map { _ in "↻" }) }
        }
        s.save()
        WidgetCenter.shared.reloadAllTimelines()
        #if !targetEnvironment(macCatalyst)
        PhoneLink.shared.push(s)
        #endif
    }
}

#if DEBUG
/// Launch with `-demo` for a signed-out UI preview with sample data (simulator screenshots). Never in release builds.
enum Demo {
    static let on = ProcessInfo.processInfo.arguments.contains("-demo")
    static let house = Household(name: "The Taparia Home", ownerEmail: "you@example.com", joinCode: "K7QX2M9P", members: ["a", "b", "c"])
    static func at(_ d: Double, _ h: Double = 9) -> Date { Calendar.current.startOfDay(for: .now).addingTimeInterval(d * 86400 + h * 3600) }
    static func i(_ t: String, _ d: Date? = nil, note: String = "", amount: Double? = nil, done: Bool = false) -> Item {
        var x = Item(title: t, note: note, date: d, done: done, amount: amount); x.id = t; return x
    }
    static func items(_ k: Kind) -> [Item] {
        switch k {
        case .tasks: [i("Fix the leaking kitchen tap", at(-1, 18)), i("Book car service", at(0, 17)), i("Renew passport photos"),
                      i("Call the plumber", note: "Ask about the water heater"), i("Water the plants", done: true)]
        case .reminders: [i("Take vitamins", at(0, 20)), i("Parent-teacher meeting", at(2, 16))]
        case .groceries: ["Milk", "Eggs", "Basmati rice", "Spinach", "Greek yogurt"].map { i($0) } + [i("Coffee beans", done: true), i("Lemons", done: true)]
        case .bills: [i("Electricity", at(3), amount: 86.4), i("Internet", at(6), amount: 59.99), i("Water", at(-2), amount: 32.1, done: true)]
        case .events: [i("Dinner with the Shahs", at(1, 19.5)), i("Soccer practice", at(3, 16)), i("Dentist", at(5, 10))]
        case .vault: [i("Wi-Fi", note: "Network: Home5G · Password in the router app"), i("Plumber", note: "Ravi · 555-0142"),
                      i("Fridge warranty", note: "Until Mar 2028 · Serial on the back panel")]
        case .notes: [i("Gift ideas", note: "Mom: scarf, cookbook. Dad: watch strap"),
                      i("Paint colours", note: "Living room: Swiss Coffee. Trim: Chantilly Lace")]
        }
    }
    static let meals = [dayKey(.now): DayMeals(breakfast: "Poha", lunch: "Dal, rice & salad", dinner: "Paneer tikka"),
                        dayKey(at(1)): DayMeals(breakfast: "Oats", dinner: "Pasta primavera"), dayKey(at(2)): DayMeals(lunch: "Leftovers")]
}
#endif

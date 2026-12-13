import Foundation
import Combine
import FirebaseFirestore
import UserNotifications

/// One shape for every list feature; `Kind` decides which fields show.
struct Item: Codable, Identifiable, Hashable {
    @DocumentID var id: String? = nil
    var title = ""
    var note = ""
    var date: Date?
    var done = false
    var amount: Double?
    var createdAt = Date()
}

enum Kind: String, CaseIterable, Identifiable {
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
    var hasDate: Bool { self != .notes && self != .groceries }
    var dateRequired: Bool { self == .reminders || self == .events || self == .bills }
    var checkable: Bool { self != .notes && self != .events }
}

final class Live: ObservableObject {
    @Published var items: [Item] = []
    private let ref: CollectionReference
    private var reg: ListenerRegistration?
    init(_ hid: String, _ kind: Kind) {
        ref = Firestore.firestore().collection("households").document(hid).collection(kind.rawValue)
        reg = ref.addSnapshotListener { [weak self] s, _ in
            let all = s?.documents.compactMap { try? $0.data(as: Item.self) } ?? []
            self?.items = kind == .notes
                ? all.sorted { $0.createdAt > $1.createdAt }
                : all.sorted { ($0.done ? 1 : 0, $0.date ?? .distantFuture, $0.createdAt) < ($1.done ? 1 : 0, $1.date ?? .distantFuture, $1.createdAt) }
        }
    }
    deinit { reg?.remove() }
    @discardableResult func save(_ item: Item) -> String? {
        if let id = item.id { try? ref.document(id).setData(from: item); return id }
        return (try? ref.addDocument(from: item))?.documentID
    }
    func delete(_ item: Item) { if let id = item.id { ref.document(id).delete() } }
}

struct DayMeals: Codable { var breakfast = ""; var lunch = ""; var dinner = "" }

final class Meals: ObservableObject {
    @Published var days: [String: DayMeals] = [:]
    private let ref: CollectionReference
    private var reg: ListenerRegistration?
    init(_ hid: String) {
        ref = Firestore.firestore().collection("households").document(hid).collection("meals")
        reg = ref.addSnapshotListener { [weak self] s, _ in
            self?.days = Dictionary(uniqueKeysWithValues: (s?.documents ?? []).compactMap { d in
                (try? d.data(as: DayMeals.self)).map { (d.documentID, $0) } })
        }
    }
    deinit { reg?.remove() }
    func set(_ key: String, _ m: DayMeals) { try? ref.document(key).setData(from: m) }

    static let fmt: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f }()
    static func key(_ d: Date) -> String { fmt.string(from: d) }
}

/// Holds every live list; re-publishes their changes so the Today screen refreshes.
final class Store: ObservableObject {
    let lists: [Kind: Live]
    let meals: Meals
    private var subs: [AnyCancellable] = []
    init(_ hid: String) {
        lists = Dictionary(uniqueKeysWithValues: Kind.allCases.map { ($0, Live(hid, $0)) })
        meals = Meals(hid)
        subs = lists.values.map { $0.objectWillChange.sink { [weak self] in self?.objectWillChange.send() } }
            + [meals.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }]
    }
    subscript(_ k: Kind) -> Live { lists[k]! }
}

// ponytail: local notification only fires on the device that saved the reminder; add FCM push for all members if needed.
enum Notify {
    static func schedule(_ id: String, _ item: Item) {
        let c = UNUserNotificationCenter.current()
        c.removePendingNotificationRequests(withIdentifiers: [id])
        guard let d = item.date, d > .now, !item.done else { return }
        c.requestAuthorization(options: [.alert, .sound]) { ok, _ in
            guard ok else { return }
            let content = UNMutableNotificationContent()
            content.title = item.title; content.body = item.note; content.sound = .default
            let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: d)
            c.add(UNNotificationRequest(identifier: id, content: content,
                                        trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)))
        }
    }
}

import Foundation
import Combine
import WidgetKit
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
    func save(_ item: Item) {
        if let id = item.id { try? ref.document(id).setData(from: item); return }
        var i = item; i.by = Auth.auth().currentUser?.uid
        _ = try? ref.addDocument(from: i)
    }
    func delete(_ item: Item) { if let id = item.id { ref.document(id).delete() } }
}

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
                .prefix(20).map { SnapItem(id: $0.id ?? "", title: $0.title, date: $0.date, amount: $0.amount) }
        }
        s.save()
        WidgetCenter.shared.reloadAllTimelines()
        #if !targetEnvironment(macCatalyst)
        PhoneLink.shared.push(s)
        #endif
    }
}

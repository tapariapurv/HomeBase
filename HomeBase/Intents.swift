import AppIntents
import FirebaseCore
import FirebaseAuth
import FirebaseFirestore

// Siri + Shortcuts via App Intents.

extension Kind: AppEnum {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "List"
    static let caseDisplayRepresentations: [Kind: DisplayRepresentation] = [
        .tasks: "Tasks", .reminders: "Reminders", .groceries: "Groceries",
        .notes: "Notes", .bills: "Bills", .events: "Calendar", .vault: "Home info",
    ]
}

enum MealSlot: String, AppEnum {
    case breakfast, lunch, dinner
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Meal"
    static let caseDisplayRepresentations: [MealSlot: DisplayRepresentation] = [
        .breakfast: "Breakfast", .lunch: "Lunch", .dinner: "Dinner",
    ]
}

/// One place that sets Firebase up, for the app and for Siri runs (which can start the app in the background).
enum FB {
    static func setup() {
        guard FirebaseApp.app() == nil else { return }
        FirebaseApp.configure()
        let s = Firestore.firestore().settings
        s.cacheSettings = PersistentCacheSettings(sizeBytes: NSNumber(value: FirestoreCacheSizeUnlimited)) // offline-first, never evict
        #if DEBUG
        // `-useEmulator YES` (or `defaults write com.purvt.HomeBase useEmulator -bool YES`): local Firebase emulators, for testing.
        if UserDefaults.standard.bool(forKey: "useEmulator") {
            s.host = "127.0.0.1:8080"; s.isSSLEnabled = false
            Auth.auth().useEmulator(withHost: "127.0.0.1", port: 9099)
        }
        #endif
        Firestore.firestore().settings = s
    }
}

enum Backend {
    /// Household id is cached per user so Siri works instantly and offline.
    static func household() async throws -> DocumentReference {
        FB.setup()
        guard let uid = Auth.auth().currentUser?.uid else { throw AppError(errorDescription: "Open HomeBase and sign in first.") }
        let db = Firestore.firestore(), key = "hid." + uid
        var hid = UserDefaults.standard.string(forKey: key)
        if hid == nil {
            hid = try await db.collection("users").document(uid).getDocument().data()?["householdId"] as? String
            UserDefaults.standard.set(hid, forKey: key)
        }
        guard let hid else { throw AppError(errorDescription: "Open HomeBase and set up your household first.") }
        return db.collection("households").document(hid)
    }
    /// Local write, synced in the background: never waits on the network.
    static func add(_ kind: Kind, _ title: String, date: Date? = nil, amount: Double? = nil, note: String = "") async throws {
        if kind == .groceries, let dup = try await find(kind, title), dup.item.title.lowercased() == title.lowercased() {
            dup.ref.updateData(["qty": (dup.item.qty ?? 1) + 1], completion: nil); return
        }
        var item = Item(title: title, note: note, date: date ?? (kind.dateRequired ? .now : nil), amount: amount, by: Auth.auth().currentUser?.uid)
        item.byName = Item.me
        try await household().collection(kind.rawValue).document().setData(Firestore.Encoder().encode(item), completion: nil)
    }
    static func find(_ kind: Kind, _ title: String) async throws -> (ref: DocumentReference, item: Item)? {
        let q = title.lowercased(), all = try await open(kind)
        return all.first { $0.item.title.lowercased() == q } ?? all.first { $0.item.title.lowercased().contains(q) }
    }
    static func open(_ kind: Kind) async throws -> [(ref: DocumentReference, item: Item)] {
        let snap = try await household().collection(kind.rawValue).whereField("done", isEqualTo: false).getDocuments()
        return snap.documents.compactMap { d in (try? d.data(as: Item.self)).map { (d.reference, $0) } }
            .sorted { ($0.item.date ?? .distantFuture) < ($1.item.date ?? .distantFuture) }
    }
    static func describe(_ i: Item) -> String {
        var s = i.title
        if let a = i.amount { s += " (\(a.formatted(.currency(code: currency))))" }
        if let d = i.date { s += ", \(d.formatted(.dateTime.weekday().month().day().hour().minute()))" }
        return s
    }
}

struct AddItemIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Item"
    static let description = IntentDescription("Add a task, reminder, grocery, note, bill or event to HomeBase.")
    @Parameter(title: "List", default: .groceries) var kind: Kind
    @Parameter(title: "Item", requestValueDialog: "What should I add?") var title: String
    @Parameter(title: "Date") var date: Date?
    @Parameter(title: "Amount") var amount: Double?
    @Parameter(title: "Details") var note: String?
    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$title) to \(\.$kind)") { \.$date; \.$amount; \.$note }
    }
    func perform() async throws -> some IntentResult & ProvidesDialog {
        // "milk, eggs and bread" becomes three groceries.
        let parts = kind == .groceries
            ? title.replacingOccurrences(of: " and ", with: ",").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            : [title]
        for p in parts { try await Backend.add(kind, p, date: date, amount: amount, note: note ?? "") }
        return .result(dialog: "Added \(ListFormatter.localizedString(byJoining: parts)) to \(kind.title).")
    }
}

struct ListItemsIntent: AppIntent {
    static let title: LocalizedStringResource = "Show List"
    static let description = IntentDescription("Read out open items from a HomeBase list.")
    @Parameter(title: "List", default: .tasks) var kind: Kind
    static var parameterSummary: some ParameterSummary { Summary("Show open \(\.$kind)") }
    func perform() async throws -> some IntentResult & ReturnsValue<[String]> & ProvidesDialog {
        let items = try await Backend.open(kind).map { Backend.describe($0.item) }
        let text = items.isEmpty ? "\(kind.title) is empty." : items.prefix(10).joined(separator: "\n")
        return .result(value: items, dialog: IntentDialog(stringLiteral: text))
    }
}

struct CompleteItemIntent: AppIntent {
    static let title: LocalizedStringResource = "Complete Item"
    static let description = IntentDescription("Check off a task, reminder, grocery or bill by name.")
    @Parameter(title: "List", default: .tasks) var kind: Kind
    @Parameter(title: "Item", requestValueDialog: "Which one?") var title: String
    static var parameterSummary: some ParameterSummary { Summary("Check off \(\.$title) in \(\.$kind)") }
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let match = try await Backend.find(kind, title)
        else { return .result(dialog: "I couldn't find \(title) in \(kind.title).") }
        try match.ref.setData(from: match.item.completed, completion: nil)
        return .result(dialog: "Checked off \(match.item.title).")
    }
}

struct ClearBoughtIntent: AppIntent {
    static let title: LocalizedStringResource = "Clear Bought Groceries"
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let snap = try await Backend.household().collection(Kind.groceries.rawValue).whereField("done", isEqualTo: true).getDocuments()
        for d in snap.documents { d.reference.delete(completion: nil) }
        return .result(dialog: "Cleared \(snap.count) bought items.")
    }
}

struct SetMealIntent: AppIntent {
    static let title: LocalizedStringResource = "Plan a Meal"
    static let description = IntentDescription("Set breakfast, lunch or dinner for a day.")
    @Parameter(title: "Meal", default: .dinner) var slot: MealSlot
    @Parameter(title: "Dish", requestValueDialog: "What's on the menu?") var dish: String
    @Parameter(title: "Day") var day: Date?
    static var parameterSummary: some ParameterSummary { Summary("Set \(\.$slot) to \(\.$dish)") { \.$day } }
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let d = day ?? .now
        try await Backend.household().collection("meals").document(dayKey(d)).setData([slot.rawValue: dish], merge: true, completion: nil)
        return .result(dialog: "\(slot.rawValue.capitalized) on \(d.formatted(.dateTime.weekday(.wide))) is \(dish).")
    }
}

struct GetMealsIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Meals"
    static let description = IntentDescription("Hear the meal plan for a day.")
    @Parameter(title: "Day") var day: Date?
    @Parameter(title: "Meal") var slot: MealSlot?
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let d = day ?? .now
        let data = try await Backend.household().collection("meals").document(dayKey(d)).getDocument().data() ?? [:]
        let slots = slot.map { [$0] } ?? [.breakfast, .lunch, .dinner]
        let text = slots.map { s in "\(s.rawValue.capitalized): \((data[s.rawValue] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "not planned")" }
            .joined(separator: "\n")
        return .result(value: text, dialog: IntentDialog(stringLiteral: text))
    }
}

struct DinnerTonightIntent: AppIntent {
    static let title: LocalizedStringResource = "What's for Dinner"
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let data = try await Backend.household().collection("meals").document(dayKey(.now)).getDocument().data()
        let dish = (data?["dinner"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let text = dish.map { "Dinner tonight is \($0)." } ?? "Nothing's planned for dinner tonight."
        return .result(value: dish ?? "", dialog: IntentDialog(stringLiteral: text))
    }
}

struct TodaySummaryIntent: AppIntent {
    static let title: LocalizedStringResource = "Today's Summary"
    static let description = IntentDescription("Meals, tasks, reminders and bills due today.")
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let end = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: .now))!
        let meals = try await Backend.household().collection("meals").document(dayKey(.now)).getDocument().data() ?? [:]
        var lines = ["breakfast", "lunch", "dinner"].compactMap { s in (meals[s] as? String).flatMap { $0.isEmpty ? nil : "\(s.capitalized): \($0)" } }
        let tasks = try await Backend.open(.tasks)
        if !tasks.isEmpty { lines.append("\(tasks.count) open tasks") }
        for k in [Kind.reminders, .bills, .events] {
            let due = try await Backend.open(k).filter { ($0.item.date ?? .distantFuture) < end }
            lines += due.map { "\(k.title): \(Backend.describe($0.item))" }
        }
        let text = lines.isEmpty ? "Nothing on today." : lines.joined(separator: "\n")
        return .result(value: text, dialog: IntentDialog(stringLiteral: text))
    }
}

struct RemoveItemIntent: AppIntent {
    static let title: LocalizedStringResource = "Remove Item"
    static let description = IntentDescription("Delete an item from a HomeBase list by name.")
    @Parameter(title: "List", default: .groceries) var kind: Kind
    @Parameter(title: "Item", requestValueDialog: "Which one?") var title: String
    static var parameterSummary: some ParameterSummary { Summary("Remove \(\.$title) from \(\.$kind)") }
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let match = try await Backend.find(kind, title) else { return .result(dialog: "I couldn't find \(title) in \(kind.title).") }
        match.ref.delete(completion: nil)
        return .result(dialog: "Removed \(match.item.title).")
    }
}

struct CountIntent: AppIntent {
    static let title: LocalizedStringResource = "Count Open Items"
    @Parameter(title: "List", default: .tasks) var kind: Kind
    static var parameterSummary: some ParameterSummary { Summary("Count open \(\.$kind)") }
    func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        let n = try await Backend.open(kind).count
        return .result(value: n, dialog: "\(n) open in \(kind.title).")
    }
}

struct BillsDueIntent: AppIntent {
    static let title: LocalizedStringResource = "Unpaid Bills"
    static let description = IntentDescription("Total of unpaid bills and the next one due.")
    func perform() async throws -> some IntentResult & ReturnsValue<Double> & ProvidesDialog {
        let bills = try await Backend.open(.bills).map(\.item), total = bills.reduce(0) { $0 + ($1.amount ?? 0) }
        guard let next = bills.first else { return .result(value: 0, dialog: "No unpaid bills.") }
        return .result(value: total, dialog: "\(bills.count) unpaid, \(total.formatted(.currency(code: currency))) total. Next: \(Backend.describe(next)).")
    }
}

struct UpcomingIntent: AppIntent {
    static let title: LocalizedStringResource = "What's Coming Up"
    static let description = IntentDescription("Events and reminders in the next few days.")
    @Parameter(title: "Days", default: 7) var days: Int
    func perform() async throws -> some IntentResult & ReturnsValue<[String]> & ProvidesDialog {
        let end = Date.now.addingTimeInterval(Double(days) * 86400)
        let items = (try await Backend.open(.events) + Backend.open(.reminders)).map(\.item)
            .filter { ($0.date ?? .distantFuture) < end }.sorted { $0.date! < $1.date! }.map(Backend.describe)
        return .result(value: items, dialog: IntentDialog(stringLiteral: items.isEmpty ? "Nothing coming up." : items.prefix(8).joined(separator: "\n")))
    }
}

struct InviteCodeIntent: AppIntent {
    static let title: LocalizedStringResource = "Household Invite Code"
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let code = try await Backend.household().getDocument().data()?["joinCode"] as? String ?? ""
        return .result(value: code, dialog: "Your invite code is \(code.map(String.init).joined(separator: " ")).")
    }
}

/// Lets Siri / Shortcuts jump straight to a list.
@MainActor final class AppNav: ObservableObject { static let shared = AppNav(); @Published var open: Kind? }

struct OpenListIntent: AppIntent {
    static let title: LocalizedStringResource = "Open List"
    static let openAppWhenRun = true
    @Parameter(title: "List", default: .groceries) var kind: Kind
    static var parameterSummary: some ParameterSummary { Summary("Open \(\.$kind)") }
    @MainActor func perform() async throws -> some IntentResult { AppNav.shared.open = kind; return .result() }
}

struct HomeBaseShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AddItemIntent(), phrases: [
            "Add to \(\.$kind) in \(.applicationName)",
            "Add something to \(\.$kind) in \(.applicationName)",
            "New \(\.$kind) item in \(.applicationName)",
            "Add an item in \(.applicationName)",
        ])
        AppShortcut(intent: ListItemsIntent(), phrases: [
            "Show my \(\.$kind) in \(.applicationName)",
            "What's on \(\.$kind) in \(.applicationName)",
            "Read my \(\.$kind) from \(.applicationName)",
        ])
        AppShortcut(intent: CompleteItemIntent(), phrases: [
            "Check off \(\.$kind) in \(.applicationName)",
            "Complete an item in \(.applicationName)",
        ])
        AppShortcut(intent: DinnerTonightIntent(), phrases: [
            "What's for dinner in \(.applicationName)",
            "What's for dinner tonight in \(.applicationName)",
        ])
        AppShortcut(intent: GetMealsIntent(), phrases: [
            "What's on the menu in \(.applicationName)",
            "Get meals from \(.applicationName)",
        ])
        AppShortcut(intent: SetMealIntent(), phrases: [
            "Plan \(\.$slot) in \(.applicationName)",
            "Set \(\.$slot) in \(.applicationName)",
        ])
        AppShortcut(intent: TodaySummaryIntent(), phrases: [
            "What's happening today in \(.applicationName)",
            "My day in \(.applicationName)",
            "\(.applicationName) summary",
        ])
        AppShortcut(intent: OpenListIntent(), phrases: [
            "Open \(\.$kind) in \(.applicationName)",
            "Show \(\.$kind) list in \(.applicationName)",
        ])
        AppShortcut(intent: BillsDueIntent(), phrases: [
            "What bills are due in \(.applicationName)",
            "Unpaid bills in \(.applicationName)",
        ])
    }
}

#if DEBUG
/// `-intentSelfTest`: runs every Siri action's perform() and logs what Siri would say. Use with the emulator.
enum IntentSelfTest {
    static func run() async {
        func say<T: AppIntent>(_ i: T) async {
            do {
                let r = try await i.perform()
                NSLog("INTENT %@ -> %@", String(describing: T.self), String(describing: Mirror(reflecting: r).descendant("dialog") ?? r))
            } catch { NSLog("INTENT %@ FAILED %@", String(describing: T.self), error.localizedDescription) }
        }
        var add = AddItemIntent(); add.kind = .groceries; add.title = "milk, apples and rice"; await say(add)
        var bill = AddItemIntent(); bill.kind = .bills; bill.title = "Electricity"; bill.amount = 42.5; await say(bill)
        var list = ListItemsIntent(); list.kind = .groceries; await say(list)
        var done = CompleteItemIntent(); done.kind = .groceries; done.title = "eggs"; await say(done)
        var rm = RemoveItemIntent(); rm.kind = .groceries; rm.title = "bread"; await say(rm)
        var count = CountIntent(); count.kind = .groceries; await say(count)
        await say(BillsDueIntent())
        var meal = SetMealIntent(); meal.slot = .lunch; meal.dish = "Rajma chawal"; await say(meal)
        await say(GetMealsIntent())
        await say(DinnerTonightIntent())
        await say(TodaySummaryIntent())
        var up = UpcomingIntent(); up.days = 7; await say(up)
        await say(InviteCodeIntent())
        await say(ClearBoughtIntent())
        NSLog("INTENT DONE")
    }
}
#endif

import AppIntents
import FirebaseCore
import FirebaseAuth
import FirebaseFirestore

// Siri + Shortcuts via App Intents (iOS 16+). On iOS 15 the app works but has no Siri actions.

@available(iOS 16, *)
extension Kind: AppEnum {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "List"
    static let caseDisplayRepresentations: [Kind: DisplayRepresentation] = [
        .tasks: "Tasks", .reminders: "Reminders", .groceries: "Groceries",
        .notes: "Notes", .bills: "Bills", .events: "Calendar",
    ]
}

@available(iOS 16, *)
enum MealSlot: String, AppEnum {
    case breakfast, lunch, dinner
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Meal"
    static let caseDisplayRepresentations: [MealSlot: DisplayRepresentation] = [
        .breakfast: "Breakfast", .lunch: "Lunch", .dinner: "Dinner",
    ]
}

@available(iOS 16, *)
enum Backend {
    static func household() async throws -> DocumentReference {
        if FirebaseApp.app() == nil { FirebaseApp.configure() }
        guard let uid = Auth.auth().currentUser?.uid else { throw AppError(errorDescription: "Open HomeBase and sign in first.") }
        let db = Firestore.firestore()
        guard let hid = try await db.collection("users").document(uid).getDocument().data()?["householdId"] as? String
        else { throw AppError(errorDescription: "Open HomeBase and set up your household first.") }
        return db.collection("households").document(hid)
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

@available(iOS 16, *)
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
        let item = Item(title: title, note: note ?? "", date: date ?? (kind.dateRequired ? .now : nil), amount: amount)
        let ref = try await Backend.household().collection(kind.rawValue).document()
        try await ref.setData(Firestore.Encoder().encode(item))
        if kind == .reminders { Notify.schedule(ref.documentID, item) }
        return .result(dialog: "Added \(title) to \(kind.title).")
    }
}

@available(iOS 16, *)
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

@available(iOS 16, *)
struct CompleteItemIntent: AppIntent {
    static let title: LocalizedStringResource = "Complete Item"
    static let description = IntentDescription("Check off a task, reminder, grocery or bill by name.")
    @Parameter(title: "List", default: .tasks) var kind: Kind
    @Parameter(title: "Item", requestValueDialog: "Which one?") var title: String
    static var parameterSummary: some ParameterSummary { Summary("Check off \(\.$title) in \(\.$kind)") }
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let q = title.lowercased()
        guard let match = try await Backend.open(kind).first(where: { $0.item.title.lowercased().contains(q) })
        else { return .result(dialog: "I couldn't find \(title) in \(kind.title).") }
        try await match.ref.updateData(["done": true])
        return .result(dialog: "Checked off \(match.item.title).")
    }
}

@available(iOS 16, *)
struct ClearBoughtIntent: AppIntent {
    static let title: LocalizedStringResource = "Clear Bought Groceries"
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let snap = try await Backend.household().collection(Kind.groceries.rawValue).whereField("done", isEqualTo: true).getDocuments()
        for d in snap.documents { try await d.reference.delete() }
        return .result(dialog: "Cleared \(snap.count) bought items.")
    }
}

@available(iOS 16, *)
struct SetMealIntent: AppIntent {
    static let title: LocalizedStringResource = "Plan a Meal"
    static let description = IntentDescription("Set breakfast, lunch or dinner for a day.")
    @Parameter(title: "Meal", default: .dinner) var slot: MealSlot
    @Parameter(title: "Dish", requestValueDialog: "What's on the menu?") var dish: String
    @Parameter(title: "Day") var day: Date?
    static var parameterSummary: some ParameterSummary { Summary("Set \(\.$slot) to \(\.$dish)") { \.$day } }
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let d = day ?? .now
        try await Backend.household().collection("meals").document(Meals.key(d)).setData([slot.rawValue: dish], merge: true)
        return .result(dialog: "\(slot.rawValue.capitalized) on \(d.formatted(.dateTime.weekday(.wide))) is \(dish).")
    }
}

@available(iOS 16, *)
struct GetMealsIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Meals"
    static let description = IntentDescription("Hear the meal plan for a day.")
    @Parameter(title: "Day") var day: Date?
    @Parameter(title: "Meal") var slot: MealSlot?
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let d = day ?? .now
        let data = try await Backend.household().collection("meals").document(Meals.key(d)).getDocument().data() ?? [:]
        let slots = slot.map { [$0] } ?? [.breakfast, .lunch, .dinner]
        let text = slots.map { s in "\(s.rawValue.capitalized): \((data[s.rawValue] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "not planned")" }
            .joined(separator: "\n")
        return .result(value: text, dialog: IntentDialog(stringLiteral: text))
    }
}

@available(iOS 16, *)
struct DinnerTonightIntent: AppIntent {
    static let title: LocalizedStringResource = "What's for Dinner"
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let data = try await Backend.household().collection("meals").document(Meals.key(.now)).getDocument().data()
        let dish = (data?["dinner"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let text = dish.map { "Dinner tonight is \($0)." } ?? "Nothing's planned for dinner tonight."
        return .result(value: dish ?? "", dialog: IntentDialog(stringLiteral: text))
    }
}

@available(iOS 16, *)
struct TodaySummaryIntent: AppIntent {
    static let title: LocalizedStringResource = "Today's Summary"
    static let description = IntentDescription("Meals, tasks, reminders and bills due today.")
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let end = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: .now))!
        let meals = try await Backend.household().collection("meals").document(Meals.key(.now)).getDocument().data() ?? [:]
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

@available(iOS 16, *)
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
        AppShortcut(intent: ClearBoughtIntent(), phrases: [
            "Clear bought groceries in \(.applicationName)",
        ])
    }
}

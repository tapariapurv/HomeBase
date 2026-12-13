import SwiftUI
import FirebaseAuth

let currency = Locale.current.currencyCode ?? "USD"

struct EmptyState: View {
    let title: String, icon: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 44)).foregroundStyle(.tertiary)
            Text(title).font(.headline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }
}

/// iOS 15 stand-in for LabeledContent.
struct Row<V: View>: View {
    let title: String
    @ViewBuilder var value: V
    var body: some View { HStack { Text(title); Spacer(); value.foregroundStyle(.secondary) } }
}
extension Row where V == Text {
    init(_ title: String, _ value: String) { self.init(title: title) { Text(value) } }
}

struct MainView: View {
    @StateObject private var store: Store
    init(hid: String) { _store = StateObject(wrappedValue: Store(hid)) }
    var body: some View {
        NavigationView {
            List {
                NavigationLink { TodayView(store: store) } label: { Label("Today", systemImage: "sun.max") }
                NavigationLink { MealsView(meals: store.meals) } label: { Label("Meals", systemImage: "fork.knife") }
                Section("Lists") {
                    ForEach(Kind.allCases) { k in
                        NavigationLink { ItemsView(kind: k, live: store[k]) } label: { Label(k.title, systemImage: k.icon) }
                    }
                }
                NavigationLink { SettingsView() } label: { Label("Household", systemImage: "house") }
            }
            .listStyle(.sidebar)
            .navigationTitle("HomeBase")
            TodayView(store: store)
        }
    }
}

struct TodayView: View {
    @ObservedObject var store: Store
    var body: some View {
        let m = store.meals.days[Meals.key(.now)] ?? DayMeals()
        let start = Calendar.current.startOfDay(for: .now), week = Date.now.addingTimeInterval(7 * 86400)
        let upcoming = (store[.events].items + store[.reminders].items.filter { !$0.done })
            .filter { $0.date.map { $0 >= start && $0 <= week } ?? false }
            .sorted { $0.date! < $1.date! }
        List {
            Section("Meals today") {
                Row("Breakfast", m.breakfast.isEmpty ? "—" : m.breakfast)
                Row("Lunch", m.lunch.isEmpty ? "—" : m.lunch)
                Row("Dinner", m.dinner.isEmpty ? "—" : m.dinner)
            }
            summary("Coming up this week", upcoming)
            summary("Open tasks", store[.tasks].items.filter { !$0.done })
            summary("Unpaid bills", store[.bills].items.filter { !$0.done })
            summary("Grocery list", store[.groceries].items.filter { !$0.done })
        }
        .listStyle(.insetGrouped)
        .navigationTitle(Date.now.formatted(.dateTime.weekday(.wide).month().day()))
    }
    func summary(_ title: String, _ items: [Item]) -> some View {
        Section(title) {
            if items.isEmpty { Text("Nothing here").foregroundStyle(.secondary) }
            ForEach(items.prefix(6)) { i in
                Row(i.title, i.amount.map { $0.formatted(.currency(code: currency)) }
                    ?? i.date?.formatted(.dateTime.weekday().hour().minute()) ?? "")
            }
        }
    }
}

struct MealsView: View {
    @ObservedObject var meals: Meals
    var body: some View {
        List {
            ForEach(0..<14, id: \.self) { offset in
                let day = Calendar.current.date(byAdding: .day, value: offset, to: .now)!
                let key = Meals.key(day)
                let m = meals.days[key] ?? DayMeals()
                Section(offset == 0 ? "Today" : day.formatted(.dateTime.weekday(.wide).month().day())) {
                    MealField(label: "Breakfast", value: m.breakfast) { var n = m; n.breakfast = $0; meals.set(key, n) }
                    MealField(label: "Lunch", value: m.lunch) { var n = m; n.lunch = $0; meals.set(key, n) }
                    MealField(label: "Dinner", value: m.dinner) { var n = m; n.dinner = $0; meals.set(key, n) }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Meal Plan")
    }
}

/// Edits locally, writes on submit/blur so remote updates don't fight the cursor.
struct MealField: View {
    let label: String, value: String, commit: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool
    var body: some View {
        HStack {
            Text(label).foregroundStyle(.secondary).frame(width: 90, alignment: .leading)
            TextField("Add a dish", text: $text).focused($focused).onSubmit { commit(text) }
        }
        .onAppear { text = value }
        .onChange(of: value) { v in if !focused { text = v } }
        .onChange(of: focused) { f in if !f && text != value { commit(text) } }
    }
}

struct ItemsView: View {
    let kind: Kind
    @ObservedObject var live: Live
    @State private var editing: Item?
    @State private var quick = ""
    var body: some View {
        List {
            if kind == .groceries || kind == .tasks {
                TextField("Quick add…", text: $quick).onSubmit {
                    guard !quick.isEmpty else { return }
                    live.save(Item(title: quick)); quick = ""
                }
            }
            ForEach(live.items) { row($0) }
                .onDelete { $0.map { live.items[$0] }.forEach(live.delete) }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(kind.title)
        .toolbar {
            if kind == .groceries {
                Button("Clear Bought") { live.items.filter(\.done).forEach(live.delete) }
            }
            Button { editing = Item(date: kind.dateRequired ? .now : nil) } label: { Label("Add", systemImage: "plus") }
                .keyboardShortcut("n")
        }
        .overlay { if live.items.isEmpty { EmptyState(title: "No \(kind.title.lowercased()) yet", icon: kind.icon) } }
        .sheet(item: $editing) { ItemEditor(kind: kind, item: $0, save: save) }
    }

    func save(_ item: Item) {
        if let id = live.save(item), kind == .reminders { Notify.schedule(id, item) }
    }

    func row(_ item: Item) -> some View {
        HStack(spacing: 12) {
            if kind.checkable {
                Button { var i = item; i.done.toggle(); save(i) } label: {
                    Image(systemName: item.done ? "checkmark.circle.fill" : "circle").font(.title2)
                        .foregroundStyle(item.done ? Color.green : Color.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.done ? "Mark not done" : "Mark done")
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).strikethrough(item.done).foregroundStyle(item.done ? .secondary : .primary)
                if let d = item.date {
                    Text(d, format: kind == .bills ? .dateTime.month().day() : .dateTime.weekday().month().day().hour().minute())
                        .font(.caption).foregroundStyle(d < .now && !item.done && kind.checkable ? .red : .secondary)
                }
                if !item.note.isEmpty { Text(item.note).font(.caption).foregroundStyle(.secondary).lineLimit(kind == .notes ? 3 : 1) }
            }
            Spacer()
            if let a = item.amount { Text(a, format: .currency(code: currency)).monospacedDigit() }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture { editing = item }
        .animation(.easeOut(duration: 0.2), value: item.done)
    }
}

struct ItemEditor: View {
    let kind: Kind
    @State var item: Item
    let save: (Item) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationView {
            Form {
                TextField("Title", text: $item.title)
                if kind.hasDate {
                    if !kind.dateRequired {
                        Toggle("Due date", isOn: Binding(get: { item.date != nil }, set: { item.date = $0 ? .now : nil }))
                    }
                    if item.date != nil {
                        DatePicker("Date", selection: Binding(get: { item.date ?? .now }, set: { item.date = $0 }),
                                   displayedComponents: kind == .bills ? .date : [.date, .hourAndMinute])
                    }
                }
                if kind == .bills { TextField("Amount", value: $item.amount, format: .number).keyboardType(.decimalPad) }
                Section(kind == .notes ? "Note" : "Details") {
                    TextEditor(text: $item.note).frame(minHeight: kind == .notes ? 300 : 80)
                }
            }
            .navigationTitle(item.id == nil ? "New" : "Edit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(item); dismiss() }
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(item.title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

struct SettingsView: View {
    @EnvironmentObject var session: Session
    var body: some View {
        Form {
            if let h = session.household {
                Section("Household") {
                    Row("Name", h.name)
                    Row("Owner", h.ownerEmail)
                    Row("Members", "\(h.members.count)")
                }
                Section {
                    Row(title: "Join code") { Text(h.joinCode).font(.title3.monospaced()).textSelection(.enabled) }
                    Button { UIPasteboard.general.string = h.joinCode } label: { Label("Copy Code", systemImage: "doc.on.doc") }
                } footer: {
                    Text("New members enter this code; a 6-digit verification code is then emailed to the owner.")
                }
            }
            Section("Siri & Shortcuts") {
                Text("Try “Add to Groceries in HomeBase”, “What's for dinner in HomeBase” or “Show my Tasks in HomeBase”. All actions are also in the Shortcuts app.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section { Row("Signed in as", session.user?.email ?? "") }
            Button("Sign Out", role: .destructive) { try? Auth.auth().signOut() }
        }
        .navigationTitle("Household")
    }
}

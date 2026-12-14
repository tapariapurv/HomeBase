import SwiftUI
import FirebaseAuth
import FirebaseFirestore

let currency = Locale.current.currencyCode ?? "USD"
// Hearth design language (see web/src/styles.css): warm paper, one clay accent, serif display type, arch-shaped icons.
extension Color {
    static let brand = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(Color(hex: 0xE07A55)) : UIColor(Color(hex: 0xB5502F)) })
    static let meal = Color(hex: 0x2B8C82)
    static let paper = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(Color(hex: 0x15120F)) : UIColor(Color(hex: 0xF6F1E9)) })
    static let card = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(Color(hex: 0x1E1A16)) : UIColor(Color(hex: 0xFFFDF9)) })
}
extension Font {
    static func serif(_ style: Font.TextStyle, _ weight: Font.Weight = .semibold) -> Font { .system(style, design: .serif).weight(weight) }
}
extension View {
    /// Warm paper behind lists and forms, with warm rows.
    func paper() -> some View { scrollContentBackground(.hidden).background(Color.paper) }
}

/// The doorway arch from the logo: round top, softly squared bottom.
struct Arch: Shape {
    func path(in r: CGRect) -> Path {
        let w = r.width / 2, b = min(r.width, r.height) * 0.28
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.maxY - b))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + w))
        p.addArc(center: CGPoint(x: r.midX, y: r.minY + w), radius: w, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - b))
        p.addQuadCurve(to: CGPoint(x: r.maxX - b, y: r.maxY), control: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + b, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.maxY - b), control: CGPoint(x: r.minX, y: r.maxY))
        return p
    }
}

/// The HomeBase mark, drawn natively (same artwork as brand/mark.svg).
struct LogoMark: View {
    var size: CGFloat = 56
    var body: some View {
        ZStack(alignment: .bottom) {
            Arch().fill(Color.brand).frame(width: size * 0.56, height: size * 0.64)
            Capsule().fill(Color.paper).frame(width: size * 0.19, height: size * 0.36).offset(y: size * 0.09).clipped()
            Circle().fill(Color(hex: 0xF2B544)).frame(width: size * 0.11).offset(y: -size * 0.37)
        }
        .frame(width: size, height: size * 0.64).clipped()
        .accessibilityHidden(true)
    }
}

// MARK: Building blocks

struct IconTile: View {
    let icon: String, color: Color
    var size: CGFloat = 30
    var body: some View {
        Image(systemName: icon).font(.system(size: size * 0.46, weight: .semibold)).foregroundStyle(.white)
            .frame(width: size, height: size * 1.06).padding(.top, size * 0.06)
            .background(color.gradient, in: Arch())
    }
}

/// Press feedback: scale .97, ~100ms ease-out.
struct Press: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View {
        c.label.foregroundStyle(.primary).scaleEffect(c.isPressed ? 0.97 : 1).animation(.easeOut(duration: 0.1), value: c.isPressed)
    }
}

struct Card<C: View>: View {
    @ViewBuilder var content: C
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

struct CardHeader: View {
    let title: String, icon: String, color: Color
    var trailing = ""
    var body: some View {
        HStack(spacing: 10) {
            IconTile(icon: icon, color: color, size: 24)
            Text(title).font(.headline).lineLimit(1).layoutPriority(1)
            Spacer()
            Text(trailing).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.bottom, 8)
    }
}

struct EmptyState: View {
    let title: String, icon: String
    var color: Color = .gray
    var body: some View {
        VStack(spacing: 10) {
            IconTile(icon: icon, color: color, size: 52)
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

extension Store {
    func open(_ k: Kind) -> [Item] { k.checkable ? self[k].items.filter { !$0.done } : self[k].items }
}

struct ItemRow: View {
    let kind: Kind, item: Item
    let live: Live
    var open: ((Item) -> Void)?
    var body: some View {
        HStack(spacing: 12) {
            if kind.checkable {
                Button { let i = item.completed; UIImpactFeedbackGenerator(style: .light).impactOccurred(); live.save(i) } label: {
                    ZStack {
                        Circle().strokeBorder(item.done ? kind.color : Color(.tertiaryLabel), lineWidth: 1.8)
                        if item.done {
                            Circle().fill(kind.color)
                            Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                        }
                    }
                    .frame(width: 22, height: 22).contentShape(Circle().inset(by: -8))
                }
                .buttonStyle(Press())
                .accessibilityLabel(item.done ? "Mark not done" : "Mark done")
            } else if kind == .events {
                Circle().fill(kind.color).frame(width: 8, height: 8).padding(.horizontal, 7)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).strikethrough(item.done).foregroundStyle(item.done ? .secondary : .primary)
                    .lineLimit(kind.isNote ? 2 : 1)
                if let meta { Text(meta).font(.caption).foregroundStyle(overdue ? Color.red : Color.secondary).lineLimit(kind.isNote ? 3 : 1) }
            }
            Spacer(minLength: 8)
            if let a = item.amount { Text(a, format: .currency(code: currency)).fontWeight(.semibold).monospacedDigit() }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture { open?(item) }
        .animation(.spring(response: 0.28, dampingFraction: 0.72), value: item.done)
    }
    var overdue: Bool { kind.checkable && !item.done && (item.date.map { $0 < .now } ?? false) }
    var meta: String? {
        let p = [item.qtyLabel, item.every.map { "↻ \($0 == "day" ? "daily" : $0 + "ly")" },
                 item.date.map { kind == .bills ? $0.formatted(.dateTime.month().day()) : $0.formatted(.dateTime.weekday().month().day().hour().minute()) },
                 item.note.isEmpty ? nil : item.note,
                 item.doneBy.map { "✓ \($0)" } ?? item.byName.map { "+ \($0)" }].compactMap { $0 }
        return p.isEmpty ? nil : p.joined(separator: " · ")
    }
}

// MARK: Shell: tabs on iPhone, sidebar on iPad.

enum Route: Hashable { case today, meals, list(Kind), household }

struct MainView: View {
    @StateObject private var store: Store
    @EnvironmentObject var session: Session
    @Environment(\.horizontalSizeClass) private var size
    @State private var route: Route? = .today
    @ObservedObject private var nav = AppNav.shared
    init(hid: String) { _store = StateObject(wrappedValue: Store(hid)) }
    var body: some View {
        content
            .onChange(of: nav.open) { k in if let k, size != .compact { route = .list(k); nav.open = nil } }
            .sheet(item: Binding(get: { size == .compact ? nav.open : nil }, set: { nav.open = $0 })) { k in
                NavigationStack { ItemsView(kind: k, live: store[k]).toolbar { Button("Done") { nav.open = nil } } }
            }
    }
    @ViewBuilder var content: some View {
        if size == .compact {
            TabView {
                NavigationStack { TodayView(store: store) }.tabItem { Label("Today", systemImage: "sun.max") }
                NavigationStack { MealsView(meals: store.meals) }.tabItem { Label("Meals", systemImage: "fork.knife") }
                NavigationStack { ListsView(store: store) }.tabItem { Label("Lists", systemImage: "square.grid.2x2") }
                NavigationStack { SettingsView() }.tabItem { Label("Household", systemImage: "house") }
            }
        } else {
            NavigationSplitView {
                List(selection: $route) {
                    nav("Today", "sun.max.fill", .brand).tag(Route.today)
                    nav("Meals", "fork.knife", .meal).tag(Route.meals)
                    Section("Lists") {
                        ForEach(Kind.allCases) { k in nav(k.title, k.icon, k.color).badge(store.open(k).count).tag(Route.list(k)) }
                    }
                    nav("Household", "house.fill", .gray).tag(Route.household)
                }
                .navigationTitle(session.household?.name ?? "HomeBase")
            } detail: {
                NavigationStack {
                    switch route ?? .today {
                    case .today: TodayView(store: store)
                    case .meals: MealsView(meals: store.meals)
                    case .list(let k): ItemsView(kind: k, live: store[k])
                    case .household: SettingsView()
                    }
                }
                .id(route)
            }
        }
    }
    func nav(_ t: String, _ i: String, _ c: Color) -> some View { Label { Text(t) } icon: { IconTile(icon: i, color: c, size: 26) } }
}

// MARK: Today

struct TodayView: View {
    @ObservedObject var store: Store
    @Environment(\.horizontalSizeClass) private var size
    var body: some View {
        let wide = size == .regular
        let m = store.meals.days[dayKey(.now)] ?? DayMeals()
        let start = Calendar.current.startOfDay(for: .now), week = start.addingTimeInterval(8 * 86400)
        let upcoming = (store[.events].items + store.open(.reminders))
            .filter { $0.date.map { $0 >= start && $0 < week } ?? false }.sorted { $0.date! < $1.date! }
        let unpaid = store.open(.bills).reduce(0) { $0 + ($1.amount ?? 0) }
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(Date.now, format: .dateTime.weekday(.wide).month(.wide).day())
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: wide ? 4 : 2), spacing: 12) {
                    stat(.tasks, "\(store.open(.tasks).count)", "Open tasks")
                    stat(.groceries, "\(store.open(.groceries).count)", "To buy")
                    stat(.bills, unpaid.formatted(.currency(code: currency)), "Unpaid")
                    stat(.events, "\(upcoming.count)", "This week")
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: wide ? 2 : 1), spacing: 12) {
                    mealsCard(m)
                    agenda(upcoming)
                    mini(.tasks)
                    mini(.groceries)
                    mini(.bills)
                    if wide { mini(.reminders) }
                }
            }
            .padding()
            .frame(maxWidth: 1100).frame(maxWidth: .infinity)
        }
        .background(Color.paper)
        .navigationTitle(greeting)
    }
    var greeting: String {
        let h = Calendar.current.component(.hour, from: .now)
        return h < 12 ? "Good morning" : h < 18 ? "Good afternoon" : "Good evening"
    }
    func stat(_ k: Kind, _ value: String, _ label: String) -> some View {
        NavigationLink { ItemsView(kind: k, live: store[k]) } label: {
            // Stacked on iPad so four fit in a row; side-by-side on iPhone.
            let layout = size == .regular ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                IconTile(icon: k.icon, color: k.color, size: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text(value).font(.serif(.title2)).monospacedDigit().contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.6)
                    Text(label).font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(Press())
    }
    func mealsCard(_ m: DayMeals) -> some View {
        NavigationLink { MealsView(meals: store.meals) } label: {
            Card {
                CardHeader(title: "Today's meals", icon: "fork.knife", color: .meal, trailing: "Week")
                ForEach([("Breakfast", m.breakfast), ("Lunch", m.lunch), ("Dinner", m.dinner)], id: \.0) { s in
                    Divider()
                    HStack {
                        Text(s.0).foregroundStyle(.secondary)
                        Spacer()
                        Text(s.1.isEmpty ? "Not planned" : s.1).fontWeight(.medium).foregroundStyle(s.1.isEmpty ? .tertiary : .primary)
                    }
                    .padding(.vertical, 10)
                }
            }
        }
        .buttonStyle(Press())
    }
    func agenda(_ items: [Item]) -> some View {
        Card {
            CardHeader(title: "Coming up", icon: "calendar", color: Kind.events.color, trailing: "7 days")
            if items.isEmpty { Text("Nothing scheduled this week").foregroundStyle(.secondary).padding(.vertical, 6) }
            ForEach(items.prefix(5)) { i in
                Divider()
                HStack(spacing: 12) {
                    VStack(spacing: 0) {
                        Text(i.date!, format: .dateTime.weekday(.abbreviated)).font(.caption2.weight(.bold)).foregroundStyle(.red).textCase(.uppercase)
                        Text(i.date!, format: .dateTime.day()).font(.serif(.title2))
                    }
                    .frame(width: 40)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(i.title).lineLimit(1)
                        Text(i.date!, format: .dateTime.hour().minute()).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.vertical, 6)
            }
        }
    }
    func mini(_ k: Kind) -> some View {
        let list = store.open(k)
        return Card {
            NavigationLink { ItemsView(kind: k, live: store[k]) } label: {
                CardHeader(title: k.title, icon: k.icon, color: k.color, trailing: "\(list.count)").contentShape(Rectangle())
            }
            .buttonStyle(Press())
            if list.isEmpty { Text("All clear").foregroundStyle(.secondary).padding(.vertical, 6) }
            ForEach(list.prefix(4)) { i in Divider(); ItemRow(kind: k, item: i, live: store[k]) }
        }
    }
}

// MARK: Meals

struct MealsView: View {
    @ObservedObject var meals: Meals
    @State private var week = 0
    var body: some View {
        List {
            Picker("Week", selection: $week) { Text("This week").tag(0); Text("Next week").tag(1) }
                .pickerStyle(.segmented).listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            ForEach(0..<7, id: \.self) { n in
                let offset = week * 7 + n
                let day = Calendar.current.date(byAdding: .day, value: offset, to: .now)!
                let key = dayKey(day), m = meals.days[key] ?? DayMeals()
                Section {
                    MealField(label: "Breakfast", value: m.breakfast) { var x = m; x.breakfast = $0; meals.set(key, x) }
                    MealField(label: "Lunch", value: m.lunch) { var x = m; x.lunch = $0; meals.set(key, x) }
                    MealField(label: "Dinner", value: m.dinner) { var x = m; x.dinner = $0; meals.set(key, x) }
                } header: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(day, format: .dateTime.weekday(.wide)).font(.headline).foregroundStyle(.primary)
                        Text(day, format: .dateTime.month().day())
                        if offset == 0 { Text("TODAY").font(.caption2.weight(.bold)).foregroundStyle(Color.brand) }
                    }
                    .textCase(nil)
                }
                .id(key)
            }
        }
        .listStyle(.insetGrouped)
        .paper()
        .navigationTitle("Meal plan")
    }
}

/// Edits locally, writes on submit/blur so remote updates don't fight the cursor.
struct MealField: View {
    let label: String, value: String, commit: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool
    var body: some View {
        HStack {
            Text(label).font(.subheadline).foregroundStyle(.secondary).frame(width: 84, alignment: .leading)
            TextField("Add dish", text: $text).focused($focused).onSubmit { commit(text) }
        }
        .onAppear { text = value }
        .onChange(of: value) { v in if !focused { text = v } }
        .onChange(of: focused) { f in if !f && text != value { commit(text) } }
    }
}

// MARK: Lists

struct ListsView: View {
    @ObservedObject var store: Store
    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                ForEach(Kind.allCases) { k in
                    NavigationLink { ItemsView(kind: k, live: store[k]) } label: {
                        VStack(alignment: .leading, spacing: 16) {
                            HStack {
                                IconTile(icon: k.icon, color: k.color, size: 34)
                                Spacer()
                                Text("\(store.open(k).count)").font(.serif(.title)).monospacedDigit().contentTransition(.numericText())
                            }
                            Text(k.title).font(.headline)
                        }
                        .padding(14)
                        .background(Color.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .buttonStyle(Press())
                }
            }
            .padding()
        }
        .background(Color.paper)
        .navigationTitle("Lists")
    }
}

struct ItemsView: View {
    let kind: Kind
    @ObservedObject var live: Live
    @State private var editing: Item?
    @State private var quick = ""
    @State private var showDone = false
    var body: some View {
        let open = kind.checkable ? live.items.filter { !$0.done } : live.items
        let done = kind.checkable ? live.items.filter(\.done) : []
        List {
            if kind == .bills, !live.items.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("Unpaid total").foregroundStyle(.white.opacity(0.85))
                        Spacer()
                        Text(open.reduce(0) { $0 + ($1.amount ?? 0) }, format: .currency(code: currency)).font(.serif(.title)).foregroundStyle(.white)
                    }
                    Text("This month \(live.items.filter { $0.date.map { Calendar.current.isDate($0, equalTo: .now, toGranularity: .month) } ?? false }.reduce(0) { $0 + ($1.amount ?? 0) }, format: .currency(code: currency))")
                        .font(.footnote).foregroundStyle(.white.opacity(0.85))
                }
                .listRowBackground(kind.color)
            }
            if kind == .groceries, !suggestions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack { ForEach(suggestions, id: \.self) { t in Button("\(t) again?") { live.save(Item(title: t)) }.buttonStyle(.bordered).tint(kind.color) } }
                }
            }
            if !kind.isNote {
                HStack(spacing: 12) {
                    Image(systemName: "plus").font(.body.weight(.semibold)).foregroundStyle(kind.color).frame(width: 22)
                    TextField("Add \(kind.singular)…", text: $quick).submitLabel(.done).onSubmit(addQuick)
                }
            }
            if kind == .groceries {
                ForEach(aisles.filter { a in open.contains { ($0.aisle ?? guessAisle($0.title)) == a } }, id: \.self) { a in
                    let l = open.filter { ($0.aisle ?? guessAisle($0.title)) == a }
                    Section(a) { ForEach(l) { row($0) }.onDelete { $0.map { l[$0] }.forEach(live.delete) } }
                }
            } else {
                Section {
                    ForEach(open) { row($0) }.onDelete { $0.map { open[$0] }.forEach(live.delete) }
                }
            }
            if !done.isEmpty {
                Section {
                    if showDone { ForEach(done) { row($0) }.onDelete { $0.map { done[$0] }.forEach(live.delete) } }
                } header: {
                    Button { withAnimation(.easeOut(duration: 0.2)) { showDone.toggle() } } label: {
                        HStack(spacing: 6) {
                            Text(kind == .groceries ? "In cart" : "Completed")
                            Text("\(done.count)").foregroundStyle(.secondary)
                            Image(systemName: "chevron.right").rotationEffect(.degrees(showDone ? 90 : 0))
                        }
                        .font(.footnote.weight(.semibold))
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .paper()
        .navigationTitle(kind.title)
        .toolbar {
            if kind == .groceries, !done.isEmpty {
                Button("Clear bought") { done.forEach(live.delete) }
            }
            Button { editing = Item(date: kind.dateRequired ? .now : nil) } label: { Label("New \(kind.singular)", systemImage: "plus") }
                .keyboardShortcut("n")
        }
        .overlay(alignment: .top) {
            if let t = live.toast {
                Text(t).font(.footnote.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule()).padding(.top, 6).transition(.opacity)
                    .accessibilityAddTraits(.isStaticText)
            }
        }
        .animation(.easeOut(duration: 0.2), value: live.toast)
        .overlay { if live.items.isEmpty { EmptyState(title: "No \(kind.title.lowercased()) yet", icon: kind.icon, color: kind.color) } }
        .sheet(item: $editing) { ItemEditor(kind: kind, item: $0, save: live.save, delete: $0.id == nil ? nil : live.delete) }
    }
    /// Most-bought groceries not already on the list (from items in the cart).
    var suggestions: [String] {
        let have = Set(live.items.filter { !$0.done }.map { $0.title.lowercased() })
        let c = Dictionary(grouping: live.items.filter(\.done), by: \.title).mapValues(\.count)
        return c.filter { !have.contains($0.key.lowercased()) }.sorted { $0.value > $1.value }.prefix(5).map(\.key)
    }
    func addQuick() {
        let t = quick.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        live.save(Item(title: t, date: kind.dateRequired ? .now : nil)); quick = ""
    }
    func row(_ i: Item) -> some View { ItemRow(kind: kind, item: i, live: live) { editing = $0 } }
}

struct ItemEditor: View {
    let kind: Kind
    @State var item: Item
    let save: (Item) -> Void
    var delete: ((Item) -> Void)?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                TextField("Title", text: $item.title).font(.title3.weight(.semibold))
                if kind.hasDate {
                    if !kind.dateRequired {
                        Toggle("Date", isOn: Binding(get: { item.date != nil }, set: { item.date = $0 ? .now : nil }))
                    }
                    if item.date != nil {
                        DatePicker(kind == .bills ? "Due" : kind == .events ? "Starts" : "When",
                                   selection: Binding(get: { item.date ?? .now }, set: { item.date = $0 }),
                                   displayedComponents: kind == .bills ? .date : [.date, .hourAndMinute])
                    }
                }
                if kind.repeats {
                    Picker("Repeat", selection: Binding(get: { item.every ?? "" }, set: { item.every = $0.isEmpty ? nil : $0; if $0 != "", item.date == nil { item.date = .now } })) {
                        ForEach(repeatOptions, id: \.0) { Text($0.1).tag($0.0) }
                    }
                }
                if kind == .groceries {
                    Picker("Aisle", selection: Binding(get: { item.aisle ?? guessAisle(item.title) }, set: { item.aisle = $0 })) {
                        ForEach(aisles, id: \.self) { Text($0) }
                    }
                }
                if kind == .groceries {
                    HStack {
                        Text("Quantity")
                        TextField("1", value: Binding(get: { item.qty ?? 1 }, set: { item.qty = $0 }), format: .number)
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                        Picker("Unit", selection: Binding(get: { item.unit ?? "" }, set: { item.unit = $0.isEmpty ? nil : $0 })) {
                            ForEach(units, id: \.self) { Text($0.isEmpty ? "items" : $0) }
                        }.labelsHidden().fixedSize()
                    }
                }
                if kind == .bills { TextField("Amount", value: $item.amount, format: .number).keyboardType(.decimalPad) }
                Section(kind.isNote ? "Note" : "Notes") {
                    TextEditor(text: $item.note).frame(minHeight: kind.isNote ? 300 : 80)
                }
                if let delete {
                    Button("Delete \(kind.singular)", role: .destructive) { delete(item); dismiss() }
                }
            }
            .paper()
            .navigationTitle(item.id == nil ? "New \(kind.singular)" : "Edit \(kind.singular)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(item); dismiss() }.fontWeight(.semibold)
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(item.title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents(kind.isNote ? [.large] : [.medium, .large])
    }
}

// MARK: Household

struct SettingsView: View {
    @EnvironmentObject var session: Session
    var body: some View {
        Form {
            if let h = session.household {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Invite someone").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        Text(h.joinCode).font(.system(size: 34, weight: .semibold, design: .serif)).tracking(3).textSelection(.enabled)
                        Text("They enter this code in HomeBase, then you get a 6-digit code by email to confirm it's them.")
                            .font(.footnote).foregroundStyle(.secondary)
                        HStack {
                            Button { UIPasteboard.general.string = h.joinCode } label: { Label("Copy", systemImage: "doc.on.doc") }
                                .buttonStyle(.bordered)
                            ShareLink(item: "Join our HomeBase household with code \(h.joinCode)") { Label("Share", systemImage: "square.and.arrow.up") }
                                .buttonStyle(.borderedProminent)
                        }
                    }
                    .padding(.vertical, 6)
                }
                Section {
                    Row("Owner", h.ownerEmail)
                    Row("Members", "\(h.members.count)")
                    Picker("Delete completed items after", selection: Binding(get: { h.cleanupDays ?? 180 }, set: { d in
                        if let id = session.householdId { Firestore.firestore().collection("households").document(id).updateData(["cleanupDays": d]) }
                    })) { ForEach(cleanupOptions, id: \.0) { Text($0.1).tag($0.0) } }
                    Row("Signed in as", session.user?.email ?? "")
                }
            }
            Section("Siri & Shortcuts") {
                Text("Try “Add to Groceries in HomeBase”, “What's for dinner in HomeBase” or “Show my Tasks in HomeBase”.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Button("Sign out", role: .destructive) { try? Auth.auth().signOut() }
        }
        .paper()
        .navigationTitle(session.household?.name ?? "Household")
    }
}

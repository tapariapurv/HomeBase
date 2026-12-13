import WidgetKit
import SwiftUI

// Same source builds the iOS/iPadOS widget extension and the watchOS widget extension.

struct Entry: TimelineEntry { let date: Date; let snap: Snapshot }

struct Provider: TimelineProvider {
    func placeholder(in _: Context) -> Entry { Entry(date: .now, snap: .sample) }
    func getSnapshot(in c: Context, completion: @escaping (Entry) -> Void) {
        completion(Entry(date: .now, snap: c.isPreview ? .sample : .load()))
    }
    func getTimeline(in _: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        // Re-render at each meal boundary and midnight; the app also reloads on every data change.
        let cal = Calendar.current, start = cal.startOfDay(for: .now)
        let marks = [10, 15, 24].compactMap { cal.date(byAdding: .hour, value: $0, to: start) }.filter { $0 > .now }
        let entries = [Entry(date: .now, snap: .load())] + marks.map { Entry(date: $0, snap: .load()) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

extension WidgetFamily {
    #if os(watchOS)
    var rows: Int { 3 }; var large: Bool { false }; var small: Bool { true }
    #else
    var rows: Int { self == .systemLarge ? 10 : self == .systemMedium ? 4 : 3 }
    var large: Bool { self == .systemLarge }
    var small: Bool { self == .systemSmall }
    #endif
}

extension View {
    @ViewBuilder func widgetBG() -> some View {
        if #available(iOS 17, watchOS 10, *) { containerBackground(.fill.tertiary, for: .widget) } else { padding() }
    }
}

// MARK: Today widget

struct TodayView: View {
    @Environment(\.widgetFamily) var family
    let snap: Snapshot
    var body: some View {
        let next = snap.nextMeal, m = snap.today
        switch family {
        case .accessoryInline:
            Label(next.dish.isEmpty ? "\(next.label): not planned" : "\(next.label): \(next.dish)", systemImage: "fork.knife")
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: "checklist").font(.caption)
                    Text("\(snap.items(.tasks).count)").font(.title3.bold())
                }
            }
        case .accessoryRectangular:
            VStack(alignment: .leading) {
                Label(next.label, systemImage: "fork.knife").font(.headline)
                Text(next.dish.isEmpty ? "Not planned" : next.dish).lineLimit(2)
            }
        #if os(watchOS)
        case .accessoryCorner:
            Image(systemName: "fork.knife").widgetLabel(next.dish.isEmpty ? next.label : next.dish)
        #endif
        #if !os(watchOS)
        case .systemSmall:
            VStack(alignment: .leading, spacing: 4) {
                Label(next.label, systemImage: "fork.knife").font(.caption.bold()).foregroundStyle(.orange)
                Text(next.dish.isEmpty ? "Not planned" : next.dish).font(.headline).lineLimit(3)
                Spacer()
                counts
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        #endif
        default:
            VStack(alignment: .leading, spacing: 6) {
                Text(Date.now, format: .dateTime.weekday(.wide).month().day()).font(.caption.bold()).foregroundStyle(.orange)
                meal("Breakfast", m.breakfast); meal("Lunch", m.lunch); meal("Dinner", m.dinner)
                if family.large {
                    Divider()
                    section(.tasks); section(.reminders); section(.groceries)
                }
                Spacer(minLength: 0)
                counts
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    func meal(_ l: String, _ d: String) -> some View {
        HStack { Text(l).foregroundStyle(.secondary).frame(width: 74, alignment: .leading); Text(d.isEmpty ? "—" : d).lineLimit(1) }.font(.subheadline)
    }
    func section(_ k: Kind) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(k.title, systemImage: k.icon).font(.caption.bold()).foregroundStyle(.secondary)
            ForEach(snap.items(k).prefix(3)) { Text("• \($0.title)").font(.caption).lineLimit(1) }
        }
    }
    var counts: some View {
        HStack(spacing: 10) {
            ForEach([Kind.tasks, .groceries, .bills]) { k in
                Label("\(snap.items(k).count)", systemImage: k.icon).font(.caption2)
            }
        }
        .foregroundStyle(.secondary)
    }
}

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "today", provider: Provider()) { TodayView(snap: $0.snap).widgetBG() }
            .configurationDisplayName("Today")
            .description("Today's meals and what's open.")
            .supportedFamilies(todayFamilies)
    }
}

// MARK: List widgets

struct ListView: View {
    @Environment(\.widgetFamily) var family
    let kind: Kind, snap: Snapshot
    var body: some View {
        let items = snap.items(kind)
        let limit = family.rows
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Label(kind.title, systemImage: kind.icon).font(.caption.bold()).foregroundStyle(.orange)
                Spacer()
                Text("\(items.count)").font(.caption.bold()).foregroundStyle(.secondary)
            }
            if items.isEmpty { Text("All clear").font(.subheadline).foregroundStyle(.secondary) }
            ForEach(items.prefix(limit)) { i in
                HStack {
                    Image(systemName: "circle").font(.caption2).foregroundStyle(.secondary)
                    Text(i.title).font(.subheadline).lineLimit(1)
                    Spacer(minLength: 0)
                    if let a = i.amount { Text(a, format: .currency(code: Locale.current.currency?.identifier ?? "USD")).font(.caption) }
                    else if let d = i.date, !family.small { Text(d, format: .dateTime.weekday().hour().minute()).font(.caption).foregroundStyle(.secondary) }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

func listConfig(_ k: Kind) -> some WidgetConfiguration {
    StaticConfiguration(kind: "list-\(k.rawValue)", provider: Provider()) { ListView(kind: k, snap: $0.snap).widgetBG() }
        .configurationDisplayName(k.title)
        .description("Open \(k.title.lowercased()).")
        .supportedFamilies(listFamilies)
}
struct TasksWidget: Widget { var body: some WidgetConfiguration { listConfig(.tasks) } }
struct GroceriesWidget: Widget { var body: some WidgetConfiguration { listConfig(.groceries) } }
struct RemindersWidget: Widget { var body: some WidgetConfiguration { listConfig(.reminders) } }
struct BillsWidget: Widget { var body: some WidgetConfiguration { listConfig(.bills) } }

#if os(watchOS)
let todayFamilies: [WidgetFamily] = [.accessoryRectangular, .accessoryInline, .accessoryCircular, .accessoryCorner]
let listFamilies: [WidgetFamily] = [.accessoryRectangular]
#else
let todayFamilies: [WidgetFamily] = [.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryInline, .accessoryCircular]
let listFamilies: [WidgetFamily] = [.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular]
#endif

@main struct HomeBaseWidgets: WidgetBundle {
    var body: some Widget { TodayWidget(); TasksWidget(); GroceriesWidget(); RemindersWidget(); BillsWidget() }
}

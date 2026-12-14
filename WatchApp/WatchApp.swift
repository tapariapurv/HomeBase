import SwiftUI
import WatchConnectivity
import WidgetKit

// The watch has no Firestore: it shows the phone's snapshot and sends adds/check-offs back to the phone.

final class WatchLink: NSObject, ObservableObject, WCSessionDelegate {
    @Published var snap = Snapshot.load()
    override init() {
        super.init()
        WCSession.default.delegate = self
        WCSession.default.activate()
    }
    func session(_ s: WCSession, activationDidCompleteWith _: WCSessionActivationState, error _: Error?) { receive(s.receivedApplicationContext) }
    func session(_: WCSession, didReceiveApplicationContext c: [String: Any]) { receive(c) }
    private func receive(_ c: [String: Any]) {
        guard let d = c["snap"] as? Data, let s = try? JSONDecoder().decode(Snapshot.self, from: d) else { return }
        s.save()
        WidgetCenter.shared.reloadAllTimelines()
        DispatchQueue.main.async { self.snap = s }
    }
    private func send(_ m: [String: Any]) {
        let s = WCSession.default
        if s.isReachable { s.sendMessage(m, replyHandler: nil) { _ in s.transferUserInfo(m) } } else { s.transferUserInfo(m) }
    }
    func add(_ k: Kind, _ title: String) {
        send(["kind": k.rawValue, "add": title])
        snap.lists[k.rawValue, default: []].append(SnapItem(id: UUID().uuidString, title: title))
    }
    func done(_ k: Kind, _ id: String) {
        send(["kind": k.rawValue, "done": id])
        snap.lists[k.rawValue]?.removeAll { $0.id == id }
    }
}

@main struct HomeBaseWatch: App {
    @StateObject private var link = WatchLink()
    var body: some Scene {
        WindowGroup {
            NavigationStack { HomeView() }.environmentObject(link)
        }
    }
}

struct HomeView: View {
    @EnvironmentObject var link: WatchLink
    var body: some View {
        let m = link.snap.today
        List {
            Section("Meals today") {
                meal("Breakfast", m.breakfast); meal("Lunch", m.lunch); meal("Dinner", m.dinner)
            }
            Section {
                ForEach([Kind.tasks, .groceries, .reminders, .bills]) { k in
                    NavigationLink { WatchList(kind: k) } label: {
                        HStack {
                            Label(k.title, systemImage: k.icon)
                            Spacer()
                            Text("\(link.snap.items(k).count)").foregroundStyle(.secondary)
                        }
                    }
                }
                NavigationLink {
                    List(link.snap.items(.vault)) { i in
                        VStack(alignment: .leading) { Text(i.title).font(.headline); Text(i.note ?? "").font(.caption).foregroundStyle(.secondary) }
                    }.navigationTitle(Kind.vault.title)
                } label: { Label(Kind.vault.title, systemImage: Kind.vault.icon) }
            }
        }
        .navigationTitle("HomeBase")
    }
    func meal(_ l: String, _ d: String) -> some View {
        VStack(alignment: .leading) {
            Text(l).font(.caption2).foregroundStyle(.orange)
            Text(d.isEmpty ? "Not planned" : d).foregroundStyle(d.isEmpty ? .secondary : .primary)
        }
    }
}

struct WatchList: View {
    let kind: Kind
    @EnvironmentObject var link: WatchLink
    var body: some View {
        List {
            if kind != .bills {
                TextFieldLink(prompt: Text("Add to \(kind.title)")) { Label("Add", systemImage: "plus.circle.fill") } onSubmit: {
                    link.add(kind, $0)
                }
            }
            ForEach(link.snap.items(kind)) { i in
                Button { withAnimation { link.done(kind, i.id) } } label: {
                    HStack {
                        Image(systemName: "circle")
                        VStack(alignment: .leading) {
                            Text(i.line)
                            if let d = i.date { Text(d, format: .dateTime.weekday().hour().minute()).font(.caption2).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
        }
        .navigationTitle(kind.title)
        .overlay { if link.snap.items(kind).isEmpty { Text("All clear").foregroundStyle(.secondary) } }
    }
}

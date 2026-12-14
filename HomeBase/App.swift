import SwiftUI
import AppIntents
import FirebaseCore
import FirebaseAuth
import FirebaseFirestore
import FirebaseMessaging
#if !targetEnvironment(macCatalyst)
import WatchConnectivity
#endif

@main struct HomeBaseApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
    let configured = Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist") != nil
    init() {
        if configured { FB.setup() }
        // Hearth: serif (New York) navigation titles everywhere.
        func serif(_ size: CGFloat, _ w: UIFont.Weight) -> UIFont {
            let f = UIFont.systemFont(ofSize: size, weight: w)
            return UIFont(descriptor: f.fontDescriptor.withDesign(.serif) ?? f.fontDescriptor, size: size)
        }
        UINavigationBar.appearance().largeTitleTextAttributes = [.font: serif(34, .semibold)]
        UINavigationBar.appearance().titleTextAttributes = [.font: serif(17, .semibold)]
        #if !targetEnvironment(macCatalyst)
        PhoneLink.shared.start()
        #endif
        #if DEBUG
        if CommandLine.arguments.contains("-intentSelfTest") { Task { await IntentSelfTest.run() } }
        #endif
    }
    var body: some Scene {
        WindowGroup {
            if configured { RootView().tint(.brand) } else {
                EmptyState(title: "Firebase not configured", icon: "exclamationmark.icloud")
            }
        }
    }
}

struct Household: Codable { var name: String; var ownerEmail: String; var joinCode: String; var members: [String]; var cleanupDays: Int? }

struct AppError: LocalizedError { let errorDescription: String? }

final class Session: ObservableObject {
    @Published var user: User?
    @Published var householdId: String?
    @Published var household: Household?
    @Published var loading = true
    private let db = Firestore.firestore()
    private var authHandle: AuthStateDidChangeListenerHandle?
    private var userReg: ListenerRegistration?
    private var hhReg: ListenerRegistration?

    init() {
        #if DEBUG
        if Demo.on { householdId = "demo"; household = Demo.house; loading = false; return }
        #endif
        authHandle = Auth.auth().addStateDidChangeListener { [weak self] _, u in self?.userChanged(u) }
    }

    private func userChanged(_ u: User?) {
        user = u; userReg?.remove(); hhReg?.remove(); householdId = nil; household = nil
        guard let u else { loading = false; return }
        loading = true
        userReg = db.collection("users").document(u.uid).addSnapshotListener { [weak self] snap, _ in
            guard let self else { return }
            let hid = snap?.data()?["householdId"] as? String
            if hid != householdId {
                if hid != nil { PushToken.save() }
                householdId = hid; household = nil; hhReg?.remove()
                UserDefaults.standard.set(hid, forKey: "hid." + (user?.uid ?? ""))
                if let hid {
                    hhReg = db.collection("households").document(hid).addSnapshotListener { [weak self] s, _ in
                        self?.household = try? s?.data(as: Household.self)
                        Live.keepDays = self?.household?.cleanupDays ?? 180
                    }
                }
            }
            loading = false
        }
    }

    func createHousehold(_ name: String) async throws {
        guard let user else { return }
        let ref = db.collection("households").document()
        let code = String((0..<8).map { _ in "ABCDEFGHJKLMNPQRSTUVWXYZ23456789".randomElement()! })
        let batch = db.batch()
        batch.setData(["name": name, "ownerUid": user.uid, "ownerEmail": user.email ?? "",
                       "joinCode": code, "members": [user.uid]], forDocument: ref)
        batch.setData(["householdId": ref.documentID], forDocument: db.collection("users").document(user.uid))
        UserDefaults.standard.set(true, forKey: "welcome")
        try await batch.commit()
    }

    // Join flow runs on the free Apps Script backend (backend/Code.js): requestJoin emails an OTP to the owner, confirmJoin verifies it.
    func requestJoin(code: String) async throws { try await join(["action": "requestJoin", "code": code]) }
    func confirmJoin(code: String, otp: String) async throws {
        try await join(["action": "confirmJoin", "code": code, "otp": otp]); UserDefaults.standard.set(true, forKey: "welcome")
    }
    private func join(_ body: [String: String]) async throws {
        guard let token = try await Auth.auth().currentUser?.getIDToken() else { return }
        var r = URLRequest(url: URL(string: "https://script.google.com/macros/s/AKfycbyKKbPZ5URuBwyJMM7A3y9dry6wTJuZq9dqZm5JmlwVdSs13pvby6kLBqd90QhS2F-NhQ/exec")!)
        r.httpMethod = "POST"
        r.httpBody = try JSONSerialization.data(withJSONObject: body.merging(["idToken": token]) { a, _ in a })
        let (data, _) = try await URLSession.shared.data(for: r)
        let j = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        if let e = j?["error"] as? String { throw AppError(errorDescription: e) }
    }
}

struct RootView: View {
    @StateObject private var session = Session()
    @AppStorage("welcome") private var welcome = false
    var body: some View {
        Group {
            if session.loading { ProgressView() }
            else if session.user == nil && session.householdId != "demo" { AuthView() }
            else if let hid = session.householdId { MainView(hid: hid).id(hid).sheet(isPresented: $welcome) { WelcomeView().background(Color.paper.ignoresSafeArea()) } }
            else { OnboardingView() }
        }
        .environmentObject(session)
    }
}

struct AuthView: View {
    @State private var email = ""
    @State private var password = ""
    @State private var creating = false
    @State private var busy = false
    @State private var error: String?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                LogoMark(size: 64)
                VStack(alignment: .leading, spacing: 6) {
                    Text(creating ? "Create your account" : "Welcome back").font(.serif(.largeTitle))
                    Text("Meals, lists, bills and plans, shared with everyone at home.").foregroundStyle(.secondary)
                }
                Picker("Mode", selection: $creating) { Text("Sign in").tag(false); Text("Create account").tag(true) }
                    .pickerStyle(.segmented)
                VStack(spacing: 0) {
                    TextField("Email", text: $email).textContentType(.emailAddress).keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().padding(14)
                    Divider().padding(.leading, 14)
                    SecureField("Password", text: $password).textContentType(creating ? .newPassword : .password).padding(14)
                }
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                if let error { Text(error).font(.footnote).foregroundStyle(.secondary) }
                Button {
                    run { creating ? try await Auth.auth().createUser(withEmail: email, password: password)
                                   : try await Auth.auth().signIn(withEmail: email, password: password) }
                } label: { Text(creating ? "Create account" : "Sign in").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 4) }
                    .buttonStyle(.borderedProminent).controlSize(.large).disabled(email.isEmpty || password.count < 6 || busy)
                if !creating {
                    Button("Forgot password?") { run { try await Auth.auth().sendPasswordReset(withEmail: email); error = "Reset email sent." } }
                        .font(.subheadline.weight(.medium)).frame(maxWidth: .infinity).disabled(email.isEmpty)
                }
            }
            .padding(24).padding(.top, 32).frame(maxWidth: 440).frame(maxWidth: .infinity)
        }
        .background(Color.paper)
    }
    func run(_ f: @escaping () async throws -> Void) {
        Task { busy = true; defer { busy = false }; do { error = nil; try await f() } catch { self.error = error.localizedDescription } }
    }
}

struct OnboardingView: View {
    @EnvironmentObject var session: Session
    @State private var name = "Our Home"
    @State private var code = ""
    @State private var otp = ""
    @State private var sent = false
    @State private var busy = false
    @State private var message: String?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Set up your home").font(.serif(.largeTitle))
                Text("Signed in as \(session.user?.email ?? "")").foregroundStyle(.secondary)
                option("Start a household", "You'll be the owner and get a code to invite others.", "house.fill", .brand) {
                    TextField("Household name", text: $name).textFieldStyle(.roundedBorder)
                    Button("Create household") { run { try await session.createHousehold(name) } }
                        .buttonStyle(.borderedProminent).disabled(name.isEmpty || busy)
                }
                option("Join with a code", sent ? "We emailed a 6-digit code to the owner. Enter it here." : "Ask the owner for the 8-character household code.",
                       "person.badge.plus", Kind.tasks.color) {
                    if sent {
                        TextField("6-digit code", text: $otp).keyboardType(.numberPad).textFieldStyle(.roundedBorder).font(.body.monospaced())
                        Button("Join household") { run { try await session.confirmJoin(code: code, otp: otp) } }
                            .buttonStyle(.borderedProminent).disabled(otp.count != 6 || busy)
                    } else {
                        TextField("ABCD2345", text: $code).textInputAutocapitalization(.characters).autocorrectionDisabled()
                            .textFieldStyle(.roundedBorder).font(.body.monospaced())
                        Button("Send code to owner") { run { try await session.requestJoin(code: code); sent = true } }
                            .buttonStyle(.bordered).disabled(code.count < 8 || busy)
                    }
                }
                if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                Button("Sign out", role: .destructive) { try? Auth.auth().signOut() }.frame(maxWidth: .infinity)
            }
            .padding(24).padding(.top, 16).frame(maxWidth: 560).frame(maxWidth: .infinity)
        }
        .background(Color.paper)
    }
    func option<C: View>(_ title: String, _ sub: String, _ icon: String, _ color: Color, @ViewBuilder _ content: () -> C) -> some View {
        HStack(alignment: .top, spacing: 14) {
            IconTile(icon: icon, color: color, size: 36)
            VStack(alignment: .leading, spacing: 10) {
                Text(title).font(.headline)
                Text(sub).font(.subheadline).foregroundStyle(.secondary)
                content()
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
    func run(_ f: @escaping () async throws -> Void) {
        Task { busy = true; defer { busy = false }; do { message = nil; try await f() } catch { message = error.localizedDescription } }
    }
}

/// Shown once after creating or joining a household.
struct WelcomeView: View {
    @EnvironmentObject var session: Session
    @Environment(\.dismiss) private var dismiss
    @State private var step = 0
    var body: some View {
        let owner = session.household?.ownerEmail == session.user?.email
        VStack(alignment: .leading, spacing: 16) {
            TabView(selection: $step) {
                page("house.fill", .brand, owner ? "\(session.household?.name ?? "Your home") is ready" : "You're in") {
                    if owner, let code = session.household?.joinCode {
                        Text("Invite the people you live with. They enter this code, then you confirm with a code we email you.").foregroundStyle(.secondary)
                        Text(code).font(.system(size: 34, weight: .bold, design: .monospaced)).tracking(4).textSelection(.enabled)
                        ShareLink(item: "Join our HomeBase household with code \(code)") { Label("Share invite", systemImage: "square.and.arrow.up") }
                            .buttonStyle(.bordered)
                    } else {
                        Text("Everything your household adds shows up here instantly, on all your devices, even offline.").foregroundStyle(.secondary)
                    }
                }.tag(0)
                page("checklist", Kind.groceries.color, "How it works") {
                    Text("Type in the box at the top of any list to add. Add milk twice and the count goes up instead.").foregroundStyle(.secondary)
                    Text("Tap an item to set a quantity in kg, packs or dozens, a due date, or make it repeat.").foregroundStyle(.secondary)
                    Text("Tick it off and everyone sees who did it. Done items clear after 6 months; change that in Settings.").foregroundStyle(.secondary)
                }.tag(1)
                page("waveform", Kind.reminders.color, "Just ask Siri") {
                    Text("Try “Add milk to Groceries in HomeBase” or “What's for dinner in HomeBase”. Every action is also in the Shortcuts app.")
                        .foregroundStyle(.secondary)
                    SiriTipView(intent: AddItemIntent())
                }.tag(2)
                page("square.grid.2x2.fill", Kind.tasks.color, "At a glance") {
                    Text("Add HomeBase widgets to your Home and Lock Screen, and open it on Apple Watch to tick off groceries in the store.")
                        .foregroundStyle(.secondary)
                }.tag(3)
            }
            .tabViewStyle(.page(indexDisplayMode: .always)).indexViewStyle(.page(backgroundDisplayMode: .always))
            Button { step < 3 ? withAnimation { step += 1 } : finish() } label: { Text(step < 3 ? "Next" : "Start using HomeBase").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).controlSize(.large).padding(.horizontal, 24)
            Button("Skip", action: finish).frame(maxWidth: .infinity).opacity(step < 3 ? 1 : 0)
        }
        .padding(.vertical, 24).presentationDetents([.large]).interactiveDismissDisabled()
    }
    func finish() { UserDefaults.standard.set(false, forKey: "welcome"); dismiss() }
    func page<C: View>(_ icon: String, _ color: Color, _ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            IconTile(icon: icon, color: color, size: 52)
            Text(title).font(.serif(.largeTitle))
            c()
            Spacer()
        }.padding(24).frame(maxWidth: 560, alignment: .leading)
    }
}

// MARK: Push (FCM). Tokens live in users/{uid}.fcmTokens; backend/Code.js sends.

final class AppDelegate: NSObject, UIApplicationDelegate, MessagingDelegate, UNUserNotificationCenterDelegate {
    func application(_ app: UIApplication, didFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        guard FirebaseApp.app() != nil else { return true }
        Messaging.messaging().delegate = self
        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { _, _ in }
        app.registerForRemoteNotifications()
        return true
    }
    func application(_: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        Messaging.messaging().apnsToken = token
    }
    func messaging(_: Messaging, didReceiveRegistrationToken token: String?) { PushToken.value = token; PushToken.save() }
    func userNotificationCenter(_: UNUserNotificationCenter, willPresent _: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .sound])
    }
}

enum PushToken {
    static var value: String?
    static func save() {
        guard let t = value, let uid = Auth.auth().currentUser?.uid else { return }
        Firestore.firestore().collection("users").document(uid).updateData(["fcmTokens": FieldValue.arrayUnion([t])])
    }
}

// MARK: Watch link: sends the snapshot to the watch, applies watch adds/check-offs to Firestore.

#if !targetEnvironment(macCatalyst)
final class PhoneLink: NSObject, WCSessionDelegate {
    static let shared = PhoneLink()
    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }
    func push(_ s: Snapshot) {
        let w = WCSession.default
        guard WCSession.isSupported(), w.activationState == .activated, w.isWatchAppInstalled,
              let d = try? JSONEncoder().encode(s) else { return }
        try? w.updateApplicationContext(["snap": d])
    }
    func session(_: WCSession, activationDidCompleteWith _: WCSessionActivationState, error _: Error?) {}
    func sessionDidBecomeInactive(_: WCSession) {}
    func sessionDidDeactivate(_ s: WCSession) { s.activate() }
    func session(_: WCSession, didReceiveMessage m: [String: Any]) { Task { await Self.apply(m) } }
    func session(_: WCSession, didReceiveUserInfo m: [String: Any] = [:]) { Task { await Self.apply(m) } }

    static func apply(_ m: [String: Any]) async {
        guard let k = (m["kind"] as? String).flatMap(Kind.init(rawValue:)),
              let col = try? await Backend.household().collection(k.rawValue) else { return }
        if let t = m["add"] as? String { try? await Backend.add(k, t) }
        if let id = m["done"] as? String, let i = try? await col.document(id).getDocument().data(as: Item.self) {
            try? col.document(id).setData(from: i.completed)
        }
    }
}
#endif

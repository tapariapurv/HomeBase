import SwiftUI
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
        if configured { FirebaseApp.configure() }
        #if !targetEnvironment(macCatalyst)
        PhoneLink.shared.start()
        #endif
    }
    var body: some Scene {
        WindowGroup {
            if configured { RootView() } else {
                EmptyState(title: "Firebase not configured", icon: "exclamationmark.icloud")
            }
        }
    }
}

struct Household: Codable { var name: String; var ownerEmail: String; var joinCode: String; var members: [String] }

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

    init() { authHandle = Auth.auth().addStateDidChangeListener { [weak self] _, u in self?.userChanged(u) } }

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
                if let hid {
                    hhReg = db.collection("households").document(hid).addSnapshotListener { [weak self] s, _ in
                        self?.household = try? s?.data(as: Household.self)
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
        try await batch.commit()
    }

    // Join flow runs on the free Apps Script backend (backend/Code.js): requestJoin emails an OTP to the owner, confirmJoin verifies it.
    func requestJoin(code: String) async throws { try await join(["action": "requestJoin", "code": code]) }
    func confirmJoin(code: String, otp: String) async throws { try await join(["action": "confirmJoin", "code": code, "otp": otp]) }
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
    var body: some View {
        Group {
            if session.loading { ProgressView() }
            else if session.user == nil { AuthView() }
            else if let hid = session.householdId { MainView(hid: hid).id(hid) }
            else { OnboardingView() }
        }
        .environmentObject(session)
    }
}

struct AuthView: View {
    @State private var email = ""
    @State private var password = ""
    @State private var error: String?
    var body: some View {
        Form {
            Section {
                Text("HomeBase").font(.largeTitle.bold())
                Text("Sign in with the household email to share its data, or with your own email and join using a code.")
                    .foregroundStyle(.secondary)
            }
            Section {
                TextField("Email", text: $email).textContentType(.emailAddress).keyboardType(.emailAddress).textInputAutocapitalization(.never)
                SecureField("Password", text: $password).textContentType(.password)
            }
            Section {
                Button("Sign In") { run { try await Auth.auth().signIn(withEmail: email, password: password) } }
                Button("Create Account") { run { try await Auth.auth().createUser(withEmail: email, password: password) } }
                Button("Forgot Password") { run { try await Auth.auth().sendPasswordReset(withEmail: email); error = "Reset email sent." } }
            }.disabled(email.isEmpty)
            if let error { Text(error).foregroundStyle(.red) }
        }
        .frame(maxWidth: 520)
    }
    func run(_ f: @escaping () async throws -> Void) { Task { do { error = nil; try await f() } catch { self.error = error.localizedDescription } } }
}

struct OnboardingView: View {
    @EnvironmentObject var session: Session
    @State private var name = ""
    @State private var code = ""
    @State private var otp = ""
    @State private var sent = false
    @State private var busy = false
    @State private var message: String?
    var body: some View {
        Form {
            Section("Start a new household") {
                TextField("Household name", text: $name)
                Button("Create Household") { run { try await session.createHousehold(name) } }.disabled(name.isEmpty || busy)
            }
            Section {
                TextField("Household code", text: $code).textInputAutocapitalization(.characters).autocorrectionDisabled()
                Button(sent ? "Resend Code to Owner" : "Send Verification Code to Owner") {
                    run { try await session.requestJoin(code: code); sent = true; message = "Ask the owner for the 6-digit code emailed to them." }
                }.disabled(code.count < 8 || busy)
                if sent {
                    TextField("6-digit code", text: $otp).keyboardType(.numberPad)
                    Button("Join Household") { run { try await session.confirmJoin(code: code, otp: otp) } }.disabled(otp.count != 6 || busy)
                }
            } header: { Text("Join an existing household") }
            if let message { Text(message).foregroundStyle(.secondary) }
            Button("Sign Out", role: .destructive) { try? Auth.auth().signOut() }
        }
        .frame(maxWidth: 560)
    }
    func run(_ f: @escaping () async throws -> Void) {
        Task { busy = true; defer { busy = false }; do { try await f() } catch { message = error.localizedDescription } }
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
        if let t = m["add"] as? String {
            let item = Item(title: t, date: k.dateRequired ? .now : nil, by: Auth.auth().currentUser?.uid)
            if let data = try? Firestore.Encoder().encode(item) { try? await col.document().setData(data) }
        }
        if let id = m["done"] as? String { try? await col.document(id).updateData(["done": true]) }
    }
}
#endif

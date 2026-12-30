import StoreKit
import SwiftUI
import UserNotifications
import WhatchaCore

@MainActor
final class FamilyStorefront: ObservableObject {
    @Published private(set) var policy: ReplyPolicy = .checking
    private let current: () async -> String?
    private let updates: () -> AsyncStream<String>

    init(current: @escaping () async -> String? = { await Storefront.current?.countryCode },
         updates: @escaping () -> AsyncStream<String> = {
             AsyncStream { continuation in
                 let listener = Task {
                     for await store in Storefront.updates {
                         continuation.yield(store.countryCode)
                     }
                     continuation.finish()
                 }
                 continuation.onTermination = { _ in listener.cancel() }
             }
         }) {
        self.current = current
        self.updates = updates
    }

    func observe() async {
        let changes = updates()
        let initial = await current()
        guard !Task.isCancelled else { return }
        policy = ReplyPolicy(countryCode: initial)
        // An unavailable storefront is not permission to enable AI.
        // Retry transient StoreKit failures while still listening for changes.
        let retry = Task {
            while policy == .checking {
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
                let code = await current()
                guard !Task.isCancelled, policy == .checking else { return }
                policy = ReplyPolicy(countryCode: code)
            }
        }
        defer { retry.cancel() }
        for await code in changes {
            guard !Task.isCancelled else { return }
            policy = ReplyPolicy(countryCode: code)
        }
    }
}

@main
struct WhatchaApp: App {
    @StateObject private var storefront = FamilyStorefront()
    @AppStorage private var role: String
    @UIApplicationDelegateAdaptor(FamilyNotificationDelegate.self) private var notifications
    #if DEBUG
    private let previewParent = ProcessInfo.processInfo.arguments.contains("-uitest-unpaired")
    #else
    private let previewParent = false
    #endif

    init() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uitest-role-picker") {
            let defaults = UserDefaults(suiteName: "ai.openonion.whatcha.RolePickerTests")!
            defaults.removeObject(forKey: "familyRole")
            UserDefaults(suiteName: "ai.openonion.whatcha.UITests")?
                .removePersistentDomain(forName: "ai.openonion.whatcha.UITests")
            // The photo accessibility fixture starts in its isolated chat.
            let photoFixture = ProcessInfo.processInfo.arguments.contains("-uitest-legacy-photo")
            _role = AppStorage(wrappedValue: photoFixture ? "parent" : "", "familyRole", store: defaults)
            return
        }
        #endif
        _role = AppStorage(wrappedValue: "", "familyRole")
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if role == "parent" || previewParent {
                    ParentScreen { role = "" }
                } else if role == "child" {
                    FamilyAdminScreen { role = "" }
                } else {
                    FamilyEntry(parent: { role = "parent" }, child: { role = "child" })
                }
            }
            .environmentObject(notifications)
            .environmentObject(storefront)
            .task { await storefront.observe() }
            .font(FamilyDesign.body)
            .tint(FamilyDesign.text)
        }
    }
}

final class FamilyNotificationDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate, ObservableObject {
    @Published private(set) var token: String?
    @Published private(set) var registrationFailed = false

    struct Tap: Equatable, Sendable {
        let target: FamilyPush
        let identifier: String
        let date: Date

        init?(response: UNNotificationResponse) {
            let notification = response.notification
            guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
                  let target = FamilyPush(userInfo: notification.request.content.userInfo) else { return nil }
            self.target = target
            identifier = notification.request.identifier
            date = notification.date
        }

        init(launchTarget: FamilyPush) {
            target = launchTarget
            identifier = UUID().uuidString
            date = Date()
        }
    }

    @Published var pendingTap: Tap?
    private var lastResponse: Tap?

    func application(_ application: UIApplication,
                     willFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Legacy launch fallback. A silent delivery must never navigate on its own.
        if application.applicationState != .background,
           let info = launchOptions?[.remoteNotification] as? [AnyHashable: Any],
           let aps = info["aps"] as? [String: Any], aps["alert"] != nil,
           let target = FamilyPush(userInfo: info) {
            pendingTap = Tap(launchTarget: target)
        }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uitest-apns-registration") {
            Task {
                if (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) == true {
                    application.registerForRemoteNotifications()
                }
            }
        }
        if ProcessInfo.processInfo.arguments.contains("-uitest-apns-delivery") {
            Task {
                let notifications = await UNUserNotificationCenter.current().deliveredNotifications()
                let received = notifications.contains { $0.request.content.userInfo["whatcha"] as? String == "handoffs" }
                let path = URL.documentsDirectory.appending(path: "whatcha-apns-test-delivery")
                try? (received ? "received" : "not-received").write(to: path, atomically: true, encoding: .utf8)
            }
        }
        #endif
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        registrationFailed = false
        token = deviceToken.map { String(format: "%02x", $0) }.joined()
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uitest-apns-registration") {
            let path = URL.documentsDirectory.appending(path: "whatcha-apns-test-token")
            try? token?.write(to: path, atomically: true, encoding: .utf8)
        }
        #endif
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        registrationFailed = true
    }

    // iOS 27 calls UIKit follow-up work from the async delegate thunk off the
    // main thread and aborts. Answer the completion-handler forms on the main thread.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let tap = Tap(response: response)
        let finish: @MainActor @Sendable () -> Void = {
            if let tap { self.receive(tap) }
            completionHandler()
        }
        if Thread.isMainThread {
            MainActor.assumeIsolated(finish)
        } else {
            DispatchQueue.main.async { MainActor.assumeIsolated(finish) }
        }
    }

    @MainActor
    private func receive(_ tap: Tap) {
        // Cold start and the center delegate can report the same tap.
        guard lastResponse != tap else { return }
        lastResponse = tap
        pendingTap = tap
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let options: UNNotificationPresentationOptions =
            FamilyPush(userInfo: notification.request.content.userInfo) != nil ? [.banner, .list, .sound] : []
        let finish: @MainActor @Sendable () -> Void = { completionHandler(options) }
        if Thread.isMainThread {
            MainActor.assumeIsolated(finish)
        } else {
            DispatchQueue.main.async { MainActor.assumeIsolated(finish) }
        }
    }
}

private struct ParentScreen: View {
    let switchRole: () -> Void
    @EnvironmentObject private var storefront: FamilyStorefront
    @State private var model: ChatModel?
    @State private var loadFailed = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if let model {
                ChatScreen(model: model, switchRole: switchRole)
            } else if loadFailed {
                ContentUnavailableView {
                    Label("无法使用手机身份", image: "LuLock")
                } description: {
                    Text("无法访问钥匙串中的身份。请解锁手机后重试。")
                } actions: {
                    Button("重试", action: load)
                    Button("选择身份", action: switchRole)
                }
            } else {
                ProgressView().onAppear(perform: load)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model?.cameBack() }
        }
    }

    private func load() {
        do {
            model = ChatModel(identity: try Identity.loadFromKeychain(), storefront: storefront)
        } catch {
            loadFailed = true
        }
    }
}

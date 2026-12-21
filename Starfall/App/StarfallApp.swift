import SwiftUI
import UserNotifications

@main
struct StarfallApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var store = Store()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .preferredColorScheme(.light)
                .tint(OrbPalette.ink)
                // starfall://invite/CODE, from an invite link
                .onOpenURL { url in
                    guard url.scheme == "starfall", url.host == "invite", let code = url.pathComponents.last, code != "/" else { return }
                    Task { await Social.shared.redeem(code) }
                }
                .onChange(of: phase) { _, p in
                    if p != .inactive { Social.shared.setForeground(p == .active) }
                    if p == .active { Social.shared.refreshAll() }
                }
        }
    }
}

/// Push notifications: hand the device token to the server, and refresh when one arrives.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ app: UIApplication, didFinishLaunchingWithOptions o: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }
    func application(_ app: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        Social.shared.pushToken(token)
    }
    // in the app already: no banner, the inbox updates and you feel it
    func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions {
        Social.shared.refreshAll()
        return [.badge]
    }
    func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse) async {
        guard r.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        let info = r.notification.request.content.userInfo
        Social.shared.pendingThread = Self.messageThread(info)
        Social.shared.refreshAll()
    }

    nonisolated static func messageThread(_ info: [AnyHashable: Any]) -> UUID? {
        guard info["kind"] as? String == "message", let raw = info["thread"] as? String else { return nil }
        return UUID(uuidString: raw)
    }
}

struct RootView: View {
    @Environment(Store.self) private var store
    private var session: Session { Session.shared }

    var body: some View {
        Group {
            if session.signedIn || session.offline {
                // One persistent orb field. Onboarding, tabs and everything else happen inside it.
                OrbitRoot()
                    .id(store.epoch)
            } else {
                SignInView { store.epoch += 1 }
            }
        }
        .transition(.opacity)
        .animation(.easeInOut(duration: 0.6), value: store.epoch)
        .animation(.easeInOut(duration: 0.5), value: session.signedIn)
    }
}

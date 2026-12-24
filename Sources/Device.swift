import SwiftUI
import LocalAuthentication
import UserNotifications

/// Face ID lock, drawn in its own window so it also covers sheets without losing what you were typing.
@MainActor
enum AppLock {
    private static var window: UIWindow?
    private static var needsPrompt = false
    private static var asking = false

    static func lock() {
        guard window == nil, UserDefaults.standard.object(forKey: "faceID") as? Bool ?? true,
              let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene else { return }
        let cover = UIWindow(windowScene: scene)
        cover.windowLevel = .alert + 1
        cover.rootViewController = UIHostingController(rootView: LockView().preferredColorScheme(Theme.named(UserDefaults.standard.string(forKey: "appTheme") ?? "black").scheme))
        cover.makeKeyAndVisible()
        window = cover
        needsPrompt = true
    }

    /// Asks once each time the app comes forward locked. After a cancel, use the Unlock button.
    static func promptIfNeeded() {
        guard window != nil, needsPrompt else { return }
        needsPrompt = false
        Task { await unlock() }
    }

    static func unlock() async {
        guard !asking else { return }
        asking = true
        defer { asking = false }
        // Right at launch iOS can cancel Face ID by itself, so wait a moment and try once more if it does.
        for _ in 1...2 {
            try? await Task.sleep(for: .milliseconds(600))
            let context = LAContext()
            var problem: NSError?
            // A phone with no passcode can't check anyone, so don't lock the owner out.
            if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &problem) {
                do {
                    guard try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Open Nova") else { return }
                } catch let error as LAError where error.code == .systemCancel || error.code == .appCancel {
                    continue
                } catch {
                    return
                }
            }
            window?.isHidden = true
            window = nil
            return
        }
    }
}

struct LockView: View {
    var body: some View {
        ZStack {
            GlowBackground()
            VStack(spacing: 20) {
                Image(systemName: "faceid").font(.system(size: 56))
                Text("Nova is locked").font(.title2.bold())
                Button("Unlock") { Task { await AppLock.unlock() } }.buttonStyle(.glassProminent)
            }
        }
    }
}

/// A notification at 9 in the morning on each upcoming date.
func scheduleDateNotifications(_ items: [J]) async {
    let center = UNUserNotificationCenter.current()
    guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
    center.removeAllPendingNotificationRequests()
    let parser = DateFormatter()
    parser.locale = Locale(identifier: "en_US_POSIX")
    parser.dateFormat = "yyyy-MM-dd"
    for item in items.prefix(60) {
        guard let day = parser.date(from: item["due_date"].str),
              let fire = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: day), fire > Date() else { continue }
        let content = UNMutableNotificationContent()
        content.title = item["title"].str
        content.body = item["person"].str.isEmpty ? "Due today" : "Due today · " + item["person"].str
        content.sound = .default
        let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
        try? await center.add(UNNotificationRequest(identifier: "date-\(item["id"].str)", content: content,
                                                    trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
    }
}

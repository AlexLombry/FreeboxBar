import Foundation
import UserNotifications

/// Sends notifications to the macOS Notification Center.
final class Notifier: NSObject, UNUserNotificationCenterDelegate, Sendable {
    static let shared = Notifier()

    /// `UNUserNotificationCenter` crashes outside of an .app bundle (with `swift run` for example).
    private var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier == nil ? nil : .current()
    }

    /// Call at launch: macOS only asks for permission the first time.
    func setUp() {
        guard let center else { return }
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, error in
            if let error { NSLog("Autorisation des notifications : %@", error.localizedDescription) }
        }
    }

    func connectionLost() {
        send(title: "Connexion Internet perdue", body: "La Freebox vient de perdre son accès à Internet.")
    }

    func connectionRestored(after duration: TimeInterval) {
        send(title: "Connexion Internet rétablie",
             body: "Durée de la coupure : \(Fmt.duration(Int(duration.rounded()))).")
    }

    func boxUnreachable() {
        send(title: "Freebox injoignable",
             body: "La box ne répond plus depuis une minute. Elle est peut-être éteinte, ou ce Mac a perdu le réseau.")
    }

    func boxReachable() {
        send(title: "Freebox de nouveau joignable", body: "La box répond à nouveau.")
    }

    private func send(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        // Fixed identifier: each notification replaces the previous one.
        center?.add(UNNotificationRequest(identifier: "connection-lost", content: content, trigger: nil)) { error in
            if let error { NSLog("Envoi de la notification : %@", error.localizedDescription) }
        }
    }

    /// Also shows the banner while the app is active (popover open).
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }
}

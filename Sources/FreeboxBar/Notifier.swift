import Foundation
import UserNotifications

/// Envoie les notifications dans le centre de notifications macOS.
final class Notifier: NSObject, UNUserNotificationCenterDelegate, Sendable {
    static let shared = Notifier()

    /// `UNUserNotificationCenter` plante hors d'un bundle .app (par exemple avec `swift run`).
    private var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier == nil ? nil : .current()
    }

    /// À appeler au lancement : macOS ne demande l'autorisation que la première fois.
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

    /// Affiche aussi la bannière quand l'app est active (popover ouvert).
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }
}

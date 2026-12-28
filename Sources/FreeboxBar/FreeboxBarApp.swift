import AppKit
import Observation
import SwiftUI

@main
struct FreeboxBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // Aucune fenêtre : tout passe par l'élément de barre de menus géré par AppDelegate.
        Settings { EmptyView() }
    }
}

/// Élément de barre de menus + popover AppKit.
/// Contrairement à MenuBarExtra, le popover suit la taille du contenu SwiftUI
/// quand elle augmente comme quand elle diminue.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let store = FreeboxStore()
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    /// Le popover « transient » se ferme dès le clic sur l'icône : on évite de le rouvrir aussitôt.
    private var lastClose = Date.distantPast

    func applicationDidFinishLaunching(_ notification: Notification) {
        Notifier.shared.setUp()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePopover)

        let hosting = NSHostingController(rootView: MenuContentView(store: store))
        hosting.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hosting
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        observeLabel()
    }

    @objc private func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else if Date().timeIntervalSince(lastClose) > 0.3 {
            NSApp.activate()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func popoverDidClose(_ notification: Notification) {
        lastClose = Date()
    }

    // MARK: Libellé de la barre de menus

    /// Met à jour le bouton puis se réabonne à chaque changement des propriétés lues.
    private func observeLabel() {
        withObservationTracking {
            updateLabel()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeLabel() }
        }
    }

    private func updateLabel() {
        guard let button = statusItem.button else { return }
        let connected = store.phase == .connected && !store.isStale
        let offline = connected && store.connection?.isUp == false
        let text: String? = switch (store.labelMode, store.connection) {
        case (.icon, _), (_, nil): nil
        case (.download, let c?): "↓ \(Fmt.compactBits(c.rateDownBits))"
        case (.rates, let c?): "↓\(Fmt.compactBits(c.rateDownBits)) ↑\(Fmt.compactBits(c.rateUpBits))"
        }

        if connected, !offline, let text {
            button.image = nil
            button.attributedTitle = NSAttributedString(
                string: text,
                attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)])
        } else {
            let symbol = offline ? "wifi.exclamationmark" : connected ? "wifi.router.fill" : "wifi.router"
            let image = NSImage(systemSymbolName: symbol,
                                accessibilityDescription: offline ? "FreeboxBar : Internet coupé" : "FreeboxBar")
            image?.isTemplate = true
            button.image = image
            button.title = ""
        }
    }
}

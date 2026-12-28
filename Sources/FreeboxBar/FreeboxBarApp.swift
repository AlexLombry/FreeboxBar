import AppKit
import Observation
import SwiftUI

@main
struct FreeboxBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // No window: everything goes through the menu bar item managed by AppDelegate.
        Settings { EmptyView() }
    }
}

/// Menu bar item with an AppKit popover.
/// Unlike MenuBarExtra, the popover follows the size of the SwiftUI content
/// both when it grows and when it shrinks.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let store = FreeboxStore()
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    /// Clicking the icon already closes the transient popover: avoids reopening it right away.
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

    // MARK: Menu bar label

    /// Updates the button, then subscribes again whenever a property it read changes.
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

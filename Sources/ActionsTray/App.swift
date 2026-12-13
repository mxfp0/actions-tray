import AppKit
import SwiftUI

@main
struct ActionsTrayApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuContent(store: appDelegate.store)
        } label: {
            StatusLabel(store: appDelegate.store)
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = RunStore()
    private var clickMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) { event in
            guard let view = event.window?.contentView?.hitTest(event.locationInWindow),
                  let menu = Self.contextMenu(for: event.type, modifiers: event.modifierFlags, over: view)
            else { return event }

            NSMenu.popUpContextMenu(menu, with: event, for: view)
            return nil
        }
        Updates.shared.start()
        store.notifier.activate()
        store.start()
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [store] _ in
            MainActor.assumeIsolated { store.wake() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
    }

    static func contextMenu(for click: NSEvent.EventType, modifiers: NSEvent.ModifierFlags, over view: NSView) -> NSMenu? {
        guard view is NSStatusBarButton,
              click == .rightMouseDown || (click == .leftMouseDown && modifiers.contains(.control))
        else { return nil }

        let menu = NSMenu()
        let quit = menu.addItem(
            withTitle: "Quit Actions Tray", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"
        )
        quit.target = NSApp
        return menu
    }
}

struct StatusLabel: View {
    let store: RunStore

    var body: some View {
        HStack(spacing: 3) {
            Image(nsImage: Self.icon(for: store.overall, stale: store.isStale))
            if !store.isStale, store.activeCount > 0 {
                Text("\(store.activeCount)").monospacedDigit()
            }
        }
    }

    // MenuBarExtra renders SwiftUI images as templates, so colored states need a non-template NSImage.
    private static func icon(for state: RunState?, stale: Bool) -> NSImage {
        let (symbol, color): (String, NSColor?) = switch state {
        case nil where stale: ("exclamationmark.triangle.fill", .systemOrange)
        case nil: ("bolt.horizontal.circle", nil)
        case .success, .skipped, .cancelled: ("checkmark.circle", nil)
        case .running, .queued: ("arrow.triangle.2.circlepath.circle.fill", .systemOrange)
        case .failure: ("xmark.circle.fill", .systemRed)
        case .actionRequired: ("exclamationmark.circle.fill", .systemYellow)
        }
        var config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        if let color {
            config = config.applying(NSImage.SymbolConfiguration(paletteColors: [.white, color]))
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: stale ? "GitHub Actions data is stale" : "GitHub Actions status")!
            .withSymbolConfiguration(config)!
        image.isTemplate = color == nil
        return image
    }
}

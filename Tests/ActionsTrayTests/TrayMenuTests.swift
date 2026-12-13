import AppKit
import Testing
@testable import ActionsTray

@MainActor
struct TrayMenuTests {
    @Test func secondaryClicksOfferQuitOnTheTrayIcon() throws {
        let app = NSApplication.shared
        let button = NSStatusBarButton(frame: .zero)
        for click in [NSEvent.EventType.rightMouseDown, .leftMouseDown] {
            let modifiers: NSEvent.ModifierFlags = click == .leftMouseDown ? .control : []
            let menu = try #require(AppDelegate.contextMenu(for: click, modifiers: modifiers, over: button))
            let quit = try #require(menu.item(withTitle: "Quit Actions Tray"))
            #expect(quit.action == #selector(NSApplication.terminate(_:)))
            #expect(quit.target === app)
            #expect(quit.keyEquivalent == "q")
        }
    }

    @Test func normalClicksAndRowMenusPassThrough() {
        let button = NSStatusBarButton(frame: .zero)
        #expect(AppDelegate.contextMenu(for: .leftMouseDown, modifiers: [], over: button) == nil)
        #expect(AppDelegate.contextMenu(for: .rightMouseDown, modifiers: [], over: NSView()) == nil)
    }
}

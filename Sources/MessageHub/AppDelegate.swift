import AppKit
import SwiftUI
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    var window: NSWindow!

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()

        let hosting = NSHostingView(rootView: ContentView())
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1240, height: 780),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "Message Hub"
        window.contentView = hosting
        window.isReleasedWhenClosed = false
        window.center()
        window.setFrameAutosaveName("MessageHubMain")
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        if Bundle.main.bundleIdentifier != nil {
            let center = UNUserNotificationCenter.current()
            center.delegate = self
            center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
        }
        HubStore.shared.start()
    }

    // Zatvorenie okna aplikáciu neukončí – beží ďalej na pozadí (badge, notifikácie, AI).
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { return false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        window.makeKeyAndOrderFront(nil)
        return true
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let raw = response.notification.request.content.userInfo["channel"] as? String ?? ""
        DispatchQueue.main.async {
            HubStore.shared.openChannelPane(raw)
            self.window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        completionHandler()
    }

    @objc func toggleChannel(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let ch = Channel(rawValue: raw) else { return }
        HubStore.shared.setEnabled(ch, !Settings.shared.isEnabled(ch))
    }

    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if let raw = item.representedObject as? String, let ch = Channel(rawValue: raw) {
            item.state = Settings.shared.isEnabled(ch) ? .on : .off
        }
        return true
    }

    @objc func refreshAll() { HubStore.shared.refreshAll() }

    private func buildMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "O aplikácii Message Hub",
                        action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Skryť Message Hub", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Ukončiť Message Hub", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        main.addItem(editItem)
        let edit = NSMenu(title: "Úpravy")
        edit.addItem(withTitle: "Vrátiť", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Znova", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(NSMenuItem.separator())
        edit.addItem(withTitle: "Vystrihnúť", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Kopírovať", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Prilepiť", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Vybrať všetko", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit

        let viewItem = NSMenuItem()
        main.addItem(viewItem)
        let view = NSMenu(title: "Zobrazenie")
        let refresh = NSMenuItem(title: "Obnoviť všetky kanály", action: #selector(refreshAll), keyEquivalent: "r")
        refresh.target = self
        view.addItem(refresh)
        viewItem.submenu = view

        let chItem = NSMenuItem()
        main.addItem(chItem)
        let chMenu = NSMenu(title: "Kanály")
        for ch in Channel.allCases {
            let it = NSMenuItem(title: ch.title, action: #selector(toggleChannel(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = ch.rawValue
            chMenu.addItem(it)
        }
        chItem.submenu = chMenu

        let winItem = NSMenuItem()
        main.addItem(winItem)
        let win = NSMenu(title: "Okno")
        win.addItem(withTitle: "Minimalizovať", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        win.addItem(withTitle: "Zatvoriť", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        winItem.submenu = win
        NSApp.windowsMenu = win

        NSApp.mainMenu = main
    }
}

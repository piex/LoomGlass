import AppKit
import LoomGlass

// Keep the Swift entry point independent of the gallery, its inspector and its fixtures.
@MainActor
private final class OrdersApp: NSObject, NSApplicationDelegate {
    let screen: GlassScreen
    private var window: NSWindow?

    init(screen: GlassScreen) {
        self.screen = screen
        super.init()
        screen.onEvent = { [weak screen] name, values in
            guard name == "dispatch", values.count == 6 else { return }
            let number = values[0], requestID = values[5]
            let success = !values[4].isTruthy
            // In a real app this is where the service owns the request.
            // Include the attempt ID so a stale result for the same order cannot
            // complete a newer retry, including after a reset.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak screen] in
                screen?.send("complete", [number, requestID, .bool(success)])
            }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        let application = NSMenu()
        application.addItem(withTitle: "退出订单演示", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let mainItem = NSMenuItem()
        mainItem.submenu = application
        menu.addItem(mainItem)
        let edit = NSMenu(title: "编辑")
        for (title, selector, key) in [
            ("剪切", #selector(NSText.cut(_:)), "x"), ("复制", #selector(NSText.copy(_:)), "c"),
            ("粘贴", #selector(NSText.paste(_:)), "v"), ("全选", #selector(NSText.selectAll(_:)), "a")
        ] {
            edit.addItem(withTitle: title, action: selector, keyEquivalent: key)
        }
        let editItem = NSMenuItem()
        editItem.submenu = edit
        menu.addItem(editItem)
        NSApp.mainMenu = menu

        let window = NSWindow(contentRect: screen.view.bounds,
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "LoomGlass · 订单处理"
        window.contentMinSize = NSSize(width: 944, height: 660)
        window.contentView = screen.view
        self.window = window
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@MainActor
private func run() throws {
    let app = NSApplication.shared
    let check = CommandLine.arguments.contains("--check")
    if !check { app.setActivationPolicy(.regular) }
    let resources: Bundle
    if Bundle.main.bundleURL.pathExtension == "app",
       let url = Bundle.main.url(forResource: "Orders_Orders", withExtension: "bundle"),
       let local = Bundle(url: url) {
        resources = local
    } else {
        resources = .module
    }
    guard let url = resources.url(forResource: "Orders", withExtension: "loom") else {
        throw CocoaError(.fileReadNoSuchFile)
    }
    let page = try GlassScreen(contentsOf: url, frame: NSRect(x: 0, y: 0, width: 968, height: 688))
    if check {
        if let warning = page.document.warnings.first { throw warning }
        guard page.view.element(id: "ship") != nil, page.value("selected") == 0,
              page.value("pending") == false else { throw CocoaError(.coderInvalidValue) }
        try page.set("query", "LG-1047")
        guard page.send("refreshQueue"), page.value("selected") == 1 else { throw CocoaError(.coderInvalidValue) }
        print("Orders passed. Mounted LoomGlass, found the shipping action and filtered the local orders.")
        return
    }
    let delegate = OrdersApp(screen: page)
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}

do {
    try MainActor.assumeIsolated { try run() }
} catch {
    fputs("Orders could not open. \(error)\n", stderr)
    exit(1)
}

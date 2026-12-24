import AppKit
import Foundation
import LoomCompiler
import LoomCore
import LoomGlass
import LoomGlassGallery
import LoomTools
import LoomUI

private let appName = LiquidGlassHostProfile.profile.name

final class LiquidGlassAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    // ARC owns each window and its view host until windowWillClose. AppKit's
    // implicit release-on-close would otherwise release the window a second time.
    private var examples: [ObjectIdentifier: (window: NSWindow, screen: GlassScreen)] = [:]
    private var mainWindow: NSWindow?
    private var controller: LiquidGlassRuntimeController?
    private let launchEditorInitially: Bool

    init(launchEditorInitially: Bool = false) {
        self.launchEditorInitially = launchEditorInitially
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()

        if launchEditorInitially {
            _ = LiquidGlassRuntimeController.presentEditorBrowser()
        } else {
            do {
                LiquidGlassHostProfile.clipboardEnabled = true
                let frame = NSRect(x: 0, y: 0, width: 1440, height: 920)
                let ctrl = try LiquidGlassRuntimeController(frame: frame, dark: false)
                self.controller = ctrl

                let window = LiquidGlassWindow(
                    contentRect: frame,
                    styleMask: [.titled, .closable, .miniaturizable, .resizable],
                    backing: .buffered,
                    defer: false
                )
                window.isReleasedWhenClosed = false
                LoomEditorWindowStyle.configure(window)
                window.titlebarSeparatorStyle = .none
                window.title = appName
                window.contentMinSize = NSSize(width: 1120, height: 720)
                window.contentView = ctrl.view
                window.center()
                window.makeKeyAndOrderFront(nil)
                self.mainWindow = window
            } catch {
                fputs("Failed to start \(appName) window: \(error)\n", stderr)
                let alert = NSAlert()
                alert.alertStyle = .critical
                alert.messageText = "\(appName) couldn’t open"
                alert.informativeText = error.localizedDescription
                alert.addButton(withTitle: "Quit")
                alert.runModal()
                NSApplication.shared.terminate(nil)
                return
            }
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    @objc private func toggleThemeAction(_ sender: Any?) {
        guard let controller else { return }
        _ = controller.view.handle("toggleTheme", [])
    }

    @objc private func openEditorAction(_ sender: Any?) {
        _ = LiquidGlassRuntimeController.presentEditorBrowser()
    }

    @objc private func openComponentMenuItem(_ sender: NSMenuItem) {
        guard let slug = sender.representedObject as? String else { return }
        controller?.openSlug(slug)
    }

    @MainActor @objc private func openExample(_ sender: NSMenuItem) {
        guard let slug = sender.representedObject as? String else { return }
        do {
            let frame = NSRect(x: 0, y: 0, width: 560, height: 520)
            let screen = try GlassScreen(document: GalleryExamples.document(slug), frame: frame)
            let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .resizable, .miniaturizable],
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentMinSize = NSSize(width: 380, height: 400)
            window.title = "\(appName) · \(sender.title)"
            window.contentView = screen.view
            examples[ObjectIdentifier(window)] = (window, screen)
            window.center()
            window.makeKeyAndOrderFront(nil)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow {
            examples.removeValue(forKey: ObjectIdentifier(window))
        }
    }

    private func installMainMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit \(appName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: NSSelectorFromString("undo:"), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: NSSelectorFromString("redo:"), keyEquivalent: "z")
            .keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu

        let viewItem = NSMenuItem()
        mainMenu.addItem(viewItem)
        let viewMenu = NSMenu(title: "View")
        viewMenu.addItem(withTitle: "Toggle Light / Dark Theme", action: #selector(toggleThemeAction(_:)), keyEquivalent: "t")
        viewMenu.addItem(withTitle: "Open Loom Live Inspector", action: #selector(openEditorAction(_:)), keyEquivalent: "e")
        viewItem.submenu = viewMenu

        let compItem = NSMenuItem()
        mainMenu.addItem(compItem)
        let compMenu = NSMenu(title: "Components")
        let intro = NSMenuItem(title: "Introduction (22-Tile Grid)", action: #selector(openComponentMenuItem(_:)), keyEquivalent: "0")
        intro.representedObject = "introduction"
        compMenu.addItem(intro)
        compMenu.addItem(.separator())
        for comp in LiquidGlassRuntimeController.allComponentSlugs {
            let item = NSMenuItem(title: comp.title, action: #selector(openComponentMenuItem(_:)), keyEquivalent: "")
            item.representedObject = comp.slug
            compMenu.addItem(item)
        }
        compItem.submenu = compMenu

        let examplesItem = NSMenuItem()
        mainMenu.addItem(examplesItem)
        let samples = NSMenu(title: "\(appName) Examples")
        for (slug, title) in LiquidGlassRuntimeController.allComponentSlugs {
            let item = NSMenuItem(title: title, action: #selector(openExample(_:)), keyEquivalent: "")
            item.representedObject = slug
            item.target = self
            samples.addItem(item)
        }
        examplesItem.submenu = samples

        NSApplication.shared.mainMenu = mainMenu
    }
}

private func runStrictCheck(emitDocument: URL? = nil) throws {
    var warnings: [CompileError] = []
    let doc = try LiquidGlassHostProfile.compileDocsDocument { warnings.append($0) }
    print("Compiled docs.loom cleanly: \(doc.state.count) state slots, \(warnings.count) warnings.")
    if !warnings.isEmpty {
        for w in warnings {
            fputs("Warning [\(w.file ?? "docs.loom"):\(w.line)]: \(w.message)\n", stderr)
        }
        throw NSError(domain: "LoomGlassCheck", code: 2, userInfo: [
            NSLocalizedDescriptionKey: "Expected 0 warnings, got \(warnings.count)"
        ])
    }
    if let emitDocument {
        let data = doc.encoded()
        guard try Document(data: data, limits: .bundled) == doc else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: emitDocument, options: .withoutOverwriting)
        return
    }
    if let url = LiquidGlassHostProfile.bundledDocsURL {
        guard try Document(data: Data(contentsOf: url), limits: .bundled) == doc else {
            throw CocoaError(.fileReadCorruptFile)
        }
        print("Verified the bundled gallery document against its source.")
    }
    let components = LiquidGlassRuntimeController.allComponentSlugs
    for (slug, _) in components {
        do {
            let sample = try GalleryExamples.document(slug)
            if let warning = sample.warnings.first { throw warning }
        } catch {
            fputs("Example \(slug).loom failed: \(error)\n", stderr)
            throw error
        }
    }
    print("Verified \(components.count) standalone LoomGlass screens.")
    for name in LiquidGlassMetalShaders.shaderNames where !LoomShaders.hasPipeline(name) {
        throw NSError(domain: "LoomGlassCheck", code: 3, userInfo: [
            NSLocalizedDescriptionKey: "Metal pipeline unavailable for " + name
        ])
    }
    print("Verified \(LiquidGlassMetalShaders.shaderNames.count) Metal shaders: \(LiquidGlassMetalShaders.shaderNames.joined(separator: ", "))")
}

private func runFixtureTests() throws {
    try LiquidGlassHostProfile.install()
    let rootURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let tools = LoomDeveloperTools(root: rootURL, profile: LiquidGlassHostProfile.profile, trust: .app)
    let report = try tools.test(LiquidGlassHostProfile.docsTestURL())
    for res in report.tests {
        let icon = res.passed ? "PASS" : "FAIL"
        let scen = res.scenario.map { " [\($0)]" } ?? ""
        print("[\(icon)] \(res.name)\(scen)\(res.error.map { " — \($0)" } ?? "")")
    }
    print("Fixture summary: \(report.passed) passed, \(report.failed) failed.")
    if report.failed > 0 {
        throw NSError(domain: "LoomGlassTest", code: 3, userInfo: [
            NSLocalizedDescriptionKey: "\(report.failed) .test.loom fixture test(s) failed"
        ])
    }
}

private func runExportShots(directoryPath: String) throws {
    _ = NSApplication.shared
    let outDir = URL(fileURLWithPath: directoryPath, isDirectory: true)
    let ctrl = try LiquidGlassRuntimeController(
        frame: NSRect(x: 0, y: 0, width: 1440, height: 920),
        dark: false,
        attachOffscreenWindow: true
    )
    let files = try ctrl.exportShowcaseScreenshots(to: outDir, scale: 2.0)
    print("Exported \(files.count) 2x Retina Metal PNG screenshots to \(outDir.path)")
}

let args = Array(CommandLine.arguments.dropFirst())

do {
    if args.first == "--compile-gallery", args.count == 2 {
        try runStrictCheck(emitDocument: URL(fileURLWithPath: args[1]))
        exit(0)
    } else if args.contains("--check") {
        try runStrictCheck()
        exit(0)
    } else if args.contains("--test") {
        try runFixtureTests()
        exit(0)
    } else if let idx = args.firstIndex(of: "--export-shots"), idx + 1 < args.count {
        try runExportShots(directoryPath: args[idx + 1])
        exit(0)
    } else {
        ProcessInfo.processInfo.processName = appName
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = LiquidGlassAppDelegate(launchEditorInitially: args.contains("--editor"))
        app.delegate = delegate
        app.run()
    }
} catch {
    fputs("Error: \(error)\n", stderr)
    exit(1)
}

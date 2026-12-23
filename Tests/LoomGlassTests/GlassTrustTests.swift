import AppKit
import XCTest
import LoomCompiler
import LoomCore
@_spi(LoomTools) import LoomUI
@testable import LoomGlass

final class GlassTrustTests: XCTestCase {
    private let restricted: [GlassTrust] = [.user, .untrusted]

    @MainActor
    func testTrustFollowsSourceDocumentAndView() throws {
        _ = NSApplication.shared
        let source = "state value = 1\nText(str(value))"
        let bundled = try GlassScreen(source: source)
        XCTAssertEqual(bundled.trust, .app)
        XCTAssertEqual(bundled.view.trust, .app)
        XCTAssertNotNil(bundled.view.plugin(GlassInteraction.self))
        XCTAssertTrue(bundled.document.document.functions.contains("lg.composingField"))
        XCTAssertNil(GlassLibrary.makeContext().libraries.function("glassBinding.change"))

        for trust in restricted {
            let page = try GlassScreen(source: source, trust: trust, initialState: ["value": 10])
            XCTAssertEqual(page.document.trust, trust)
            XCTAssertEqual(page.trust, trust)
            XCTAssertEqual(page.view.trust, trust)
            XCTAssertEqual(page.view.runtime.trust, trust)
            XCTAssertTrue(page.document.document.sources.isEmpty)
            XCTAssertFalse(page.document.document.functions.contains("lg.composingField"))
            XCTAssertNil(page.view.plugin(GlassInteraction.self))
            XCTAssertNil(page.view.nativeGesture)
            XCTAssertNil(page.view.layerInput)
            let context = GlassLibrary.makeContext(dark: true, trust: trust)
            XCTAssertTrue(context.libraries.refusesSensitive)
            XCTAssertNil(context.libraries.function("lg.composingField"))
            XCTAssertNil(context.libraries.function("glassUI.change"))
            XCTAssertEqual(context.libraries.function("glassBinding.change")?.access, .public)
            XCTAssertTrue(page.document.warnings.isEmpty)
            XCTAssertEqual(page.value("value"), 10)
            try page.set("value", 12)
            XCTAssertEqual(page.value("value"), 12)
            XCTAssertEqual(bundled.value("value"), 1)
            page.appearance = .dark
            page.reduceMotion = true
            XCTAssertEqual(page.view.runtime.value(of: "__glassDark"), true)
            XCTAssertEqual(page.view.runtime.value(of: "__glassReduced"), true)
            XCTAssertThrowsError(try page.set("__glassDark", false))
            XCTAssertNil(page.value("__glassDark"))
        }
    }

    func testHostControlsLibraryAccessEvenWithIdenticalSource() throws {
        let extra = LoomLibraries([LoomLibrary(name: "business", summary: "", functions: [
            LoomFunction("title", access: .user, summary: ""),
            LoomFunction("internalTitle", access: .app, summary: ""),
            LoomFunction("account", kind: .action, sensitive: .account, summary: "")
        ])])
        extra.implement("business.title") { _ in "User" }
        extra.implement("business.internalTitle") { _ in "App" }
        let user = "import business\nText(business.title())"
        let app = "import business\nText(business.internalTitle())"
        let sensitive = "import business\nText(\"Edit\").onTap { business.account() }"
        XCTAssertNoThrow(try GlassDocument(source: user, trust: .user, libraries: extra))
        XCTAssertThrowsError(try GlassDocument(source: user, trust: .untrusted, libraries: extra))
        XCTAssertNoThrow(try GlassDocument(source: app, libraries: extra))
        XCTAssertNoThrow(try GlassDocument(source: sensitive, libraries: extra))
        for trust in restricted {
            XCTAssertThrowsError(try GlassDocument(source: app, trust: trust, libraries: extra))
            XCTAssertThrowsError(try GlassDocument(source: sensitive, trust: trust, libraries: extra))
            for source in [
                "import lg\nstate composing = \"\" from lg.composingField()\nText(composing)",
                "import glassUI\nText(\"x\").onTap { glassUI.change(\"id\",true) }",
                "Text(\"x\").layerEffect(\"lg_surface\")"
            ] {
                XCTAssertNoThrow(try GlassDocument(source: source))
                XCTAssertThrowsError(try GlassDocument(source: source, trust: trust), source)
            }
        }
    }

    @MainActor
    func testHostActionsReceiveOriginatingViewAndTrust() throws {
        _ = NSApplication.shared
        let extra = LoomLibraries([LoomLibrary(name: "business", summary: "", functions: [
            LoomFunction("record", ["enabled"], kind: .action, summary: "")
        ])])
        let source = """
        import business
        import "glass:ui"
        state enabled = false
        GlassSwitch(id: "s",isOn: $enabled).onChange { business.record(enabled) }
        """
        for trust in GlassTrust.allCases {
            var calls: [GlassTrust] = []
            weak var origin: LoomView?
            extra.implementAction("business.record") { values, call in
                calls.append(call.trust)
                origin = call.origin as? LoomView
                XCTAssertEqual(values, [true])
            }
            let doc = try GlassDocument(source: source, trust: trust, libraries: extra)
            let page = try GlassScreen(document: doc)
            XCTAssertTrue(page.view.automationTap(try XCTUnwrap(page.view.element(id: "s"))))
            XCTAssertEqual(calls, [trust])
            XCTAssertTrue(origin === page.view)
        }
    }

    @MainActor
    func testFileAndRelativeImportsRetainTrust() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let pages = root.appendingPathComponent("Pages")
        try FileManager.default.createDirectory(at: pages, withIntermediateDirectories: false)
        let entry = pages.appendingPathComponent("Main.loom")
        let row = pages.appendingPathComponent("Row.loom")
        try "import \"./Row.loom\"\nRow()".write(to: entry, atomically: true, encoding: .utf8)
        try "component Row() { Text(\"File\").id(\"row\") }".write(to: row, atomically: true, encoding: .utf8)
        for trust in restricted {
            XCTAssertThrowsError(try GlassDocument(source: "import \"./Row.loom\"\nRow()", trust: trust))
            let page = try GlassScreen(contentsOf: entry, trust: trust)
            XCTAssertEqual(page.document.trust, trust)
            XCTAssertEqual(page.view.runtime.trust, trust)
            XCTAssertNotNil(page.view.element(id: "row"))
        }
        try "component Row() { Text(\"File\").layerEffect(\"lg_surface\") }"
            .write(to: row, atomically: true, encoding: .utf8)
        XCTAssertNoThrow(try GlassDocument(contentsOf: entry))
        let outside = root.appendingPathComponent("Other.loom")
        try "component Other() { Text(\"Other\") }".write(to: outside, atomically: true, encoding: .utf8)
        let link = pages.appendingPathComponent("Link.loom")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        let oversize = pages.appendingPathComponent("Large.loom")
        try Data(repeating: 32, count: LoomRuntimeLimits.sourceBytes + 1).write(to: oversize)
        try #"<svg width="20" height="20"><rect width="10" height="10"/></svg>"#
            .write(to: pages.appendingPathComponent("stamp.svg"), atomically: true, encoding: .utf8)
        XCTAssertNoThrow(try GlassDocument(source: "Svg(\"stamp.svg\")", directory: pages))
        for trust in restricted {
            XCTAssertThrowsError(try GlassDocument(contentsOf: entry, trust: trust))
            XCTAssertThrowsError(try GlassDocument(contentsOf: oversize, trust: trust))
            for source in ["import \"../Other.loom\"\nOther()", "import \"./Link.loom\"\nOther()", "Svg(\"stamp.svg\")"] {
                XCTAssertThrowsError(try GlassDocument(source: source, trust: trust, directory: pages), source)
            }
        }
    }
}

extension GlassTrustTests {
    @MainActor
    func testToastUsesTheDocumentClockAndCancelsWhenHiddenOrRemoved() throws {
        _ = NSApplication.shared
        for trust in restricted {
            let page = try GlassScreen(source: """
            import "glass:ui"
            state mounted = true
            state shown = false
            state seconds = 3
            state changes = 0
            state extra = false
            ZStack {
                if mounted {
                    GlassToast(id: "notice",presented: $shown,message: "Saved",duration: seconds)
                        .onChange { changes += 1 }
                }
                if extra { GlassBadge(id: "badge",label: "New") }
            }
            """, trust: trust)
            var times: [Double] = []
            var fires: [() -> Void] = []
            var cancellations = 0
            page.view.runtime.actionTimerClock = { kind, seconds, fire in
                XCTAssertEqual(kind, .after)
                times.append(seconds)
                fires.append(fire)
                return { cancellations += 1 }
            }
            try page.set("shown", true)
            try page.set("extra", true)
            try page.set("seconds", 5)
            XCTAssertEqual(times, [3, 5])
            XCTAssertEqual(cancellations, 1)
            try page.set("mounted", false)
            XCTAssertEqual(cancellations, 2)
            try page.set("mounted", true)
            try page.set("shown", false)
            XCTAssertEqual(cancellations, 3)
            try page.set(["shown": true, "seconds": 0])
            XCTAssertEqual(times, [3, 5, 5])
            try page.set("seconds", 2)
            XCTAssertEqual(times, [3, 5, 5, 2])
            for stale in fires.dropLast() { stale() }
            XCTAssertEqual(page.value("shown"), true)
            try XCTUnwrap(fires.last)()
            page.view.updateNow()
            XCTAssertEqual(page.value("shown"), false)
            XCTAssertEqual(page.value("changes"), 1)
        }
    }

    func testRestrictedCompletionsMatchPublicContracts() throws {
        func signatures(_ data: LoomCompletionData) -> [String: [LoomParameterDoc]] {
            let entries = LoomCompletion.browserSections(source: "import \"glass:ui\"\nText(\"OK\")", data: data)
                .flatMap(\.items).filter { $0.category == "Module · glass:ui" }
            return Dictionary(uniqueKeysWithValues: entries.map { ($0.name, $0.parameters) })
        }
        let expected = signatures(GlassLibrary.completionData())
        XCTAssertEqual(expected.count, 22)
        for trust in restricted {
            let data = GlassLibrary.completionData(trust: trust)
            XCTAssertEqual(data.trust, trust)
            XCTAssertFalse(data.libraries.contains { $0.name == "lg" || $0.name == "glassUI" })
            XCTAssertFalse(try XCTUnwrap(data.prelude).contains("layerEffect"))
            XCTAssertNil(data.hostModules["glass:layer"])
            XCTAssertEqual(signatures(data), expected)
            let prefix = "import g from \"glass:ui\"\ng.Glass"
            let result = LoomCompletion.complete(prefix, cursor: prefix.utf16.count, data: data)
            XCTAssertEqual(Set(result.items.map(\.label)), Set(expected.keys))
        }
    }

    @MainActor
    func testNestedScreensKeepTrustBindingsAndEventsLocal() throws {
        _ = NSApplication.shared
        let source = """
        import "glass:ui"
        state active = false
        state changes = 0
        GlassCard(id: "form",width: 280,height: 96) {
            GlassSwitch(id: "toggle",isOn: $active,label: "Notify")
                .onChange { changes += 1; emit("changed",active,newValue) }
        }
        """
        let host = try GlassScreen(source: source)
        let window = NSWindow(contentRect: host.view.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host.view
        defer { window.contentView = nil }
        var hostEvents = 0
        host.onEvent = { _, _ in hostEvents += 1 }

        for trust in restricted {
            let doc = try GlassDocument(source: source, trust: trust)
            let child = try GlassScreen(document: doc, frame: NSRect(x: 16, y: 16, width: 320, height: 240))
            let second = try GlassScreen(document: doc)
            host.view.addSubview(child.view)
            defer { child.view.removeFromSuperview() }
            var events: [[Value]] = []
            child.onEvent = { event, args in
                XCTAssertEqual(event, "changed")
                events.append(args)
            }
            child.view.updateNow()
            XCTAssertTrue(child.view.automationTap(try XCTUnwrap(child.view.element(id: "toggle"))))
            child.view.updateNow()
            XCTAssertEqual(events, [[true, true]])
            XCTAssertEqual(child.value("changes"), 1)
            XCTAssertEqual(second.value("active"), false)
            XCTAssertEqual(host.value("active"), false)
            XCTAssertEqual(hostEvents, 0)
            XCTAssertEqual(child.view.runtime.trust, trust)
            XCTAssertEqual(host.view.runtime.trust, .app)
            XCTAssertNil(child.view.plugin(GlassInteraction.self))
            XCTAssertNil(host.view.plugin(GlassBindings.self))
        }
    }

    @MainActor
    func testChildDialogDoesNotTakeKeyboardFromParentEditor() throws {
        _ = NSApplication.shared
        let form = """
        import "glass:ui"
        state name = "Parent"
        state prompt = false
        ZStack {
            GlassInput(id: "name",text: $name,clearable: true)
            GlassDialog(id: "ask",presented: $prompt,title: "Confirm?")
        }.fillWidth().fillHeight()
        """
        let parent = try GlassScreen(source: form)
        let window = NSWindow(contentRect: parent.view.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = parent.view
        defer { window.contentView = nil }
        XCTAssertTrue(parent.view.focusField(id: "name.glassField"))
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        for trust in restricted {
            // A slot with the app plugin's name must not opt this document in.
            let child = try GlassScreen(source: form + "\nstate __glassMounts = nil", trust: trust,
                                        initialState: ["name": "Child"])
            XCTAssertNil(child.view.plugin(GlassInteraction.self))
            parent.view.addSubview(child.view)
            defer { child.view.removeFromSuperview() }
            try child.set("prompt", true)
            XCTAssertNotNil(child.view.element(id: "ask.panel"))
            XCTAssertTrue(window.firstResponder === editor)
            try child.set("prompt", false)
            XCTAssertTrue(window.firstResponder === editor)
            XCTAssertTrue(child.view.automationTap(try XCTUnwrap(child.view.element(id: "name.clear"))))
            XCTAssertEqual(child.value("name"), "")
            XCTAssertEqual(parent.value("name"), "Parent")
            XCTAssertEqual(editor.string, "Parent")
        }
    }

    @MainActor
    func testRestrictedIDValidationTracksDynamicChanges() throws {
        _ = NSApplication.shared
        for trust in restricted {
            let page = try GlassScreen(source: """
            import "glass:ui"
            state ids = ["one","two"]
            VStack {
                for item in slice(ids,0,4) key item {
                    GlassButton(id: item,label: item)
                }
                GlassButton(id: "save",label: "Save")
            }
            """, trust: trust)
            XCTAssertThrowsError(try page.set("ids", ["save"]))
            try page.set("ids", ["ready"])
            XCTAssertThrowsError(try page.set("ids", [""]))
            try page.set("ids", [])
            try page.validateIDs()
            XCTAssertThrowsError(try page.set("__glassPopup", "other"))
        }
    }

    @MainActor
    func testRestrictedPopupYieldsToDisabledControlAndModal() throws {
        _ = NSApplication.shared
        for trust in restricted {
            let page = try GlassScreen(source: """
            import "glass:ui"
            state index = 0
            state locked = false
            state prompt = false
            ZStack {
                GlassSelect(id: "pick",items: ["One","Two","Three"],selection: $index,
                    disabled: locked).offset(y: 140)
                GlassDialog(id: "ask",presented: $prompt,title: "Apply changes?")
            }.fillWidth().fillHeight()
            """, trust: trust, frame: NSRect(x: 0, y: 0, width: 440, height: 380))
            let view = page.view
            func openMenu() throws {
                let trigger = try XCTUnwrap(view.element(id: "pick"))
                view.focus(trigger)
                XCTAssertTrue(view.automationKey("down"))
                view.updateNow()
                let panel = try XCTUnwrap(view.element(id: "pick.panel"))
                XCTAssertLessThan(view.rect(of: panel).maxY, view.rect(of: trigger).minY)
            }
            try openMenu()
            try page.set("locked", true)
            XCTAssertNil(view.element(id: "pick.panel"))
            try page.set("locked", false)
            try openMenu()
            try page.set("prompt", true)
            XCTAssertNil(view.element(id: "pick.panel"))
            XCTAssertEqual(view.focused?.style.id, "ask.cancel")
            XCTAssertTrue(view.automationKey("tab"))
            XCTAssertEqual(view.focused?.style.id, "ask.confirm")
            XCTAssertTrue(view.automationKey("tab"))
            XCTAssertEqual(view.focused?.style.id, "ask.cancel")
            XCTAssertTrue(view.automationKey("escape"))
            XCTAssertEqual(page.value("prompt"), false)
            XCTAssertEqual(view.focused?.style.id, "pick")
            XCTAssertEqual(page.value("index"), 0)
        }
    }

    @MainActor
    func testRestrictedInputCommitsIMETextOnlyOnce() throws {
        _ = NSApplication.shared
        for trust in restricted {
            let page = try GlassScreen(source: """
            import "glass:ui"
            state name = ""
            state edits = 0
            GlassInput(id: "name",text: $name,placeholder: "Your name",clearable: true)
                .onChange { edits += 1 }
            """, trust: trust)
            let window = NSWindow(contentRect: page.view.bounds, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = page.view
            defer { window.contentView = nil }
            XCTAssertTrue(page.view.focusField(id: "name.glassField"))
            let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
            editor.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0),
                                 replacementRange: editor.selectedRange())
            page.appearance = .dark
            XCTAssertTrue(editor.hasMarkedText())
            XCTAssertEqual(page.value("edits"), 0)
            XCTAssertEqual(page.value("name"), "")
            editor.insertText("你", replacementRange: editor.markedRange())
            page.view.updateNow()
            XCTAssertEqual(page.value("name"), "你")
            XCTAssertEqual(page.value("edits"), 1)
            XCTAssertTrue(page.view.automationTap(try XCTUnwrap(page.view.element(id: "name.clear"))))
            page.view.updateNow()
            XCTAssertEqual(page.value("name"), "")
            XCTAssertEqual(page.value("edits"), 2)
            XCTAssertEqual(editor.string, "")
        }
    }
}

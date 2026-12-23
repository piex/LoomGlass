import AppKit
import XCTest
@_spi(LoomTools) import LoomCompiler
import LoomCore
@_spi(LoomTools) import LoomUI
@testable import LoomGlass

extension GlassModuleTests {
    func testRepeatedCompilationKeepsWarningsAndIsolatesMutableState() throws {
        let source = """
        import "glass:ui"
        state value = false
        VStack {
            GlassSwitch(id: "switch",isOn: $value)
            Text("Label").color(.unknownGlassColor)
        }
        """
        let first = try GlassDocument(source: source)
        let symbols = try XCTUnwrap(first.document.symbols)
        let sites = symbols.nodeSites
        XCTAssertFalse(sites.isEmpty)
        symbols.nodeSites.removeAll()
        first.libraries.modules.removeAll()
        first.libraries.implement("lg.waveDuration") { _ in 99 }
        let second = try GlassDocument(source: source)
        XCTAssertFalse(first.warnings.isEmpty)
        XCTAssertEqual(second.warnings.map(\.description), first.warnings.map(\.description))
        XCTAssertEqual(second.document.symbols?.nodeSites, sites)
        XCTAssertNotNil(second.libraries.modules["glass:ui"])
        XCTAssertNotEqual(second.libraries.callPure("lg.waveDuration", [0]), 99)
    }

    func testSourceCachePreservesExactLiteralBytes() throws {
        for text in ["\u{e9}", "e\u{301}", "\u{e9}"] {
            let doc = try GlassDocument(source: "state caption = \"\(text)\"\nText(caption)")
            let initial = try XCTUnwrap(doc.document.state.first { $0.name == "caption" }?.initial.asString)
            XCTAssertEqual(Array(initial.utf8), Array(text.utf8))
        }
    }

    func testCompiledScreenRevalidatesHostModuleBytes() throws {
        let compiler = try LoomAppCompiler(prelude: "", theme: GlassLibrary.themeVocabulary) {
            LoomModules.fileResolver(root: $0)
        }
        let host = LoomLibraries()
        let source = "import \"sample:copy\"\nstate caption = title\nText(caption)"
        // The two spellings of the angstrom sign even have the same byte count.
        for text in ["\u{e9}", "e\u{301}", "\u{212B}", "A\u{30A}", "\u{212B}"] {
            host.modules["sample:copy"] = "let title = \"\(text)\""
            let doc = try compiler.compile(source, directory: nil, libraries: host)
            let value = try XCTUnwrap(doc.state.first { $0.name == "caption" }?.initial.asString)
            XCTAssertEqual(Array(value.utf8), Array(text.utf8))
        }
        host.modules.removeAll()
        XCTAssertThrowsError(try compiler.compile(source, directory: nil, libraries: host))
    }

    func testChangingModuleAndSVGContentsInvalidatesCompilation() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("Title.loom")
        let source = "import \"./Title.loom\"\nText(title)"
        try "let title = \"one\"".write(to: file, atomically: true, encoding: .utf8)
        let original = try GlassDocument(source: source, directory: root)
        try "let title = \"two\"".write(to: file, atomically: true, encoding: .utf8)
        let updated = try GlassDocument(source: source, directory: root)
        XCTAssertNotEqual(original.document, updated.document)
        try FileManager.default.removeItem(at: file)
        XCTAssertThrowsError(try GlassDocument(source: source, directory: root))

        let image = root.appendingPathComponent("stamp.svg")
        let svg = "Svg(\"stamp.svg\")"
        try #"<svg width="20" height="20"><rect width="10" height="10"/></svg>"#
            .write(to: image, atomically: true, encoding: .utf8)
        XCTAssertEqual(try GlassDocument(source: svg, directory: root).document.vectors.count, 1)
        try FileManager.default.removeItem(at: image)
        XCTAssertThrowsError(try GlassDocument(source: svg, directory: root))
    }

    func testCachedImportsRespectTheCurrentDirectoryAndSymlinks() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = "import \"./Title.loom\"\nstate name = title\nText(name)"
        let folders = ["one","two"].map { root.appendingPathComponent($0) }
        for folder in folders {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try "let title = \"\(folder.lastPathComponent)\"".write(
                to: folder.appendingPathComponent("Title.loom"), atomically: true, encoding: .utf8)
        }
        for folder in [folders[0],folders[0],folders[1],folders[0]] {
            let doc = try GlassDocument(source: source, directory: folder)
            XCTAssertEqual(doc.document.state.first { $0.name == "name" }?.initial, .string(folder.lastPathComponent))
        }
        let file = folders[0].appendingPathComponent("Title.loom")
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: folders[1].appendingPathComponent("Title.loom"))
        XCTAssertThrowsError(try GlassDocument(source: source, directory: folders[0]))
        XCTAssertThrowsError(try GlassDocument(source: source))
    }

    func testCustomModulesNeverLeakIntoOtherDocuments() throws {
        let source = "import \"glass:ui\"\nText(domainLabel)"
        let host = LoomLibraries()
        host.modules["glass:ui"] = "let domainLabel = \"one\""
        let first = try GlassDocument(source: source, libraries: host)
        host.modules["glass:ui"] = "let domainLabel = \"two\""
        let second = try GlassDocument(source: source, libraries: host)
        XCTAssertNotEqual(first.document, second.document)
        XCTAssertThrowsError(try GlassDocument(source: source))
    }
}

@MainActor
extension GlassLibraryTests {
    func testUnchangedWritesSkipCleanRendersAndDrainPendingChanges() throws {
        let screen = try mount("""
        import "glass:ui"
        state title = "Done"
        state sound = true
        VStack {
            Text(title).id("heading")
            GlassSwitch(id: "sound",isOn: $sound)
        }
        """)
        let view = screen.view
        let before = view.runtime.stats.flushes
        try screen.set("title", "Done")
        try screen.set(["title": "Done", "sound": true])
        try screen.set([:])
        XCTAssertEqual(view.runtime.stats.flushes, before)
        view.runtime.set("title", "Saved")
        try screen.set("sound", true)
        XCTAssertEqual(view.element(id: "heading")?.style.text, "Saved")
        XCTAssertGreaterThan(view.runtime.stats.flushes, before)
        XCTAssertThrowsError(try screen.set(["missing": 0, "sound": false]))
        XCTAssertEqual(screen.value("sound"), true)
    }

    func testEnvironmentOnlyChangeStillSchedulesAnUpdate() throws {
        _ = NSApplication.shared
        var reading = 10
        let host = LoomLibraries([LoomLibrary(name: "meter", summary: "Current reading", functions: [
            LoomFunction("level", [], access: .app, summary: "Volume")
        ])])
        host.implement("meter.level") { _ in .int(reading) }
        let doc = try GlassDocument(source: """
        import meter
        import "glass:ui"
        GlassSlider(id: "volume",value: meter.level())
        """, libraries: host)
        let page = try GlassScreen(document: doc, reduceMotion: false)
        let driver = try XCTUnwrap(page.view.plugin(GlassInteraction.self))
        XCTAssertEqual(driver.controls["volume"]?.target, 0.1)
        reading = 70
        page.view.runtime.refreshEnvironment()
        XCTAssertTrue(page.view.hasPendingUpdate)
        try page.set([:])
        XCTAssertEqual(driver.controls["volume"]?.target, 0.7)
    }

    func testIncrementalBindingSurvivesReorderingAndReusedIDs() throws {
        let page = try mount("""
        import "glass:ui"
        state rows = ["A","B","C"]
        state selected = "B"
        state name = "slider"
        state value = 10
        VStack {
            GlassSlider(id: name,value: $value)
            for row in slice(rows,0,16) key row {
                GlassSwitch(id: row,isOn: row == selected)
            }
        }
        """, reduced: false)
        let driver = try XCTUnwrap(page.view.plugin(GlassInteraction.self))
        let b = try XCTUnwrap(driver.controls["B"])
        let lens = try XCTUnwrap(b.part("lens"))
        try page.set("value", 72)
        XCTAssertEqual(driver.controls["slider"]?.target, 0.72)
        XCTAssertTrue(lens === b.part("lens"))
        try page.set(["rows": ["C", "B", "D"], "selected": "D"])
        XCTAssertTrue(driver.controls["B"] === b)
        XCTAssertNil(driver.controls["A"])
        XCTAssertEqual(b.target, 0)
        XCTAssertEqual(driver.controls["D"]?.target, 1)
        guard case let .record(mounts) = page.view.runtime.value(of: "__glassMounts") else {
            return XCTFail("Missing mounts")
        }
        XCTAssertEqual(Set(mounts.keys), Set(driver.controls.keys))
        XCTAssertThrowsError(try page.set("name", "B"))
        XCTAssertThrowsError(try page.set("name", "B"))
        try page.set("name", "amount")
        XCTAssertEqual(Set(driver.controls.keys), ["B", "C", "D", "amount"])
        try page.set("value", 36)
        XCTAssertEqual(driver.controls["amount"]?.target, 0.36)
    }

    func testLazyRowsReplaceTheirBindingsAfterScrolling() throws {
        let page = try mount("""
        import "glass:ui"
        state selected = 0
        ScrollView {
            List(spacing: 6) {
                for i in range(400) key i {
                    GlassSwitch(id: "row"+str(i),isOn: i == selected)
                }
            }
        }.id("list")
        """, width: 320, height: 260)
        let view = page.view
        let driver = try XCTUnwrap(view.plugin(GlassInteraction.self))
        let scroll = try XCTUnwrap(view.element(id: "list"))
        let first = Set(driver.controls.keys)
        XCTAssertTrue(first.contains("row0"))
        XCTAssertLessThan(first.count, 400)
        for delta in [4000, 12000, -16000] as [CGFloat] {
            view.scroll(scroll, by: delta)
            view.updateNow()
            var ids = Set<String>()
            view.runtime.root.forEachDescendant { element in
                guard case let .record(data) = element.style.hostData, data.string("glass") == "toggle" else { return }
                let id = data.string("id")
                ids.insert(id)
                XCTAssertTrue(driver.controls[id]?.element === element)
            }
            XCTAssertEqual(Set(driver.controls.keys), ids)
            if delta > 0 { XCTAssertNotEqual(ids, first) }
            let id = try XCTUnwrap(ids.sorted().first)
            try page.set("selected", .int(try XCTUnwrap(Int(id.dropFirst(3)))))
            XCTAssertEqual(driver.controls[id]?.target, 1)
        }
    }

    func testSliderWidthAndAccessibilityStayInSyncWithoutRelayout() throws {
        try XCTSkipUnless(LoomShaders.isAvailable, "Requires Metal")
        let page = try mount("""
        import "glass:ui"
        state volume = 50
        state length = 263
        GlassSlider(id: "volume",value: $volume,width: length)
        """, reduced: false)
        let view = page.view
        let driver = try XCTUnwrap(view.plugin(GlassInteraction.self))
        let slider = try XCTUnwrap(driver.controls["volume"])
        let host = try XCTUnwrap(slider.element)
        let fill = try XCTUnwrap(slider.part("trackFill"))
        let layer = try XCTUnwrap(fill.renderObject as? CALayer)
        let x = layer.frame.minX
        for value in [82, 100, 0, 2, 54] {
            try page.set("volume", .int(value))
            XCTAssertEqual(host.style.accessibilityValue, .string(String(value)))
            XCTAssertEqual(host.style.value, CGFloat(value))
            let flushes = view.runtime.stats.flushes
            for _ in 0..<90 {
                driver.advance(view, dt: 1.0 / 60)
                let width = try XCTUnwrap(fill.style.width)
                XCTAssertEqual(fill.frame.width, width)
                XCTAssertEqual(layer.frame.minX, x, accuracy: 0.001)
                XCTAssertEqual(layer.bounds.width, width, accuracy: 0.5)
                XCTAssertEqual(layer.cornerRadius, min(6, layer.bounds.width / 2), accuracy: 0.001)
            }
            XCTAssertEqual(fill.frame.width, value > 0 ? max(12, 263 * Double(value) / 100) : 0, accuracy: 0.001)
            XCTAssertEqual(view.runtime.stats.flushes, flushes)
        }
        try page.set("length", 200)
        for _ in 0..<90 { driver.advance(view, dt: 1.0 / 60) }
        XCTAssertEqual(fill.frame.width, 108, accuracy: 0.001)
        page.reduceMotion = true
        try page.set("volume", 0)
        XCTAssertEqual(fill.frame.width, 0)
    }

    func testResizingACenteredFillReflowsTheLayout() throws {
        let page = try mount("""
        ZStack {
            Rect().fill(.accent).frame(width: 40,height: 10).id("center")
        }.frame(width: 100,height: 30)
        """)
        let view = page.view
        let fill = try XCTUnwrap(view.element(id: "center"))
        XCTAssertEqual(fill.frame.width, 40)
        XCTAssertEqual(fill.frame.midX, view.bounds.midX)
        var batch = LoomPresentation(view)
        batch.resizeLeadingFill(fill, width: 70)
        batch.commit()
        XCTAssertEqual(fill.frame.width, 70)
        XCTAssertEqual(fill.frame.midX, view.bounds.midX)
    }

    func testSettledSpinnerResumesSpringAndPhaseUpdates() throws {
        let page = try mount("""
        import "glass:ui"
        state phase = "pending"
        GlassActionButton(id: "save",label: "Save",phase: phase)
        """, reduced: false)
        let driver = try XCTUnwrap(page.view.plugin(GlassInteraction.self))
        let action = try XCTUnwrap(driver.controls["save"])
        let spinner = try XCTUnwrap(action.part("spinner"))
        let t = action.elapsed
        driver.advance(page.view, dt: 1.0 / 60)
        XCTAssertGreaterThan(action.elapsed, t)
        XCTAssertEqual(spinner.style.rotation, action.elapsed * 450, accuracy: 0.001)
        action.press.v = 1
        driver.advance(page.view, dt: 1.0 / 60)
        XCTAssertGreaterThan(action.press.x, 0)
        try page.set("phase", "success")
        driver.advance(page.view, dt: 1.0 / 60)
        XCTAssertEqual(action.target, 2)
        XCTAssertLessThan(action.elapsed, 0.1)
        for _ in 0..<300 { driver.advance(page.view, dt: 1.0 / 60) }
        XCTAssertFalse(action.needsFrame)
        XCTAssertEqual(action.press.x, 0)
    }

    func testShaderRefreshIsLocalAndIncludesCapturingAncestors() throws {
        try XCTSkipUnless(LoomShaders.isAvailable, "Requires Metal")
        let page = try mount("""
        import "glass:ui"
        state alpha = 0.5
        state shift = 0
        state title = "App"
        VStack {
            Text(title).id("title")
            GlassButton(id: "one",label: "One",width: 150) {
                slot backdrop { Rect().fill(.accent).fillWidth().fillHeight().opacity(alpha) }
            }.offset(x: shift)
            GlassButton(id: "two",label: "Two",width: 150)
        }.fillWidth().fillHeight()
        """)
        let view = page.view
        let driver = try XCTUnwrap(view.plugin(GlassInteraction.self))
        let lens = try XCTUnwrap(driver.controls["one"]?.part("surface"))
        var sampled = [Element]()
        view.layerInput = { _, element in sampled.append(element); return .zero }
        try page.set("alpha", 0.8)
        XCTAssertEqual(sampled.count, 1)
        XCTAssertTrue(sampled.first === lens)
        sampled.removeAll()
        try page.set("shift", 20)
        XCTAssertTrue(sampled.contains { $0 === lens })
        sampled.removeAll()
        try page.set("title", "Web")
        XCTAssertTrue(sampled.isEmpty)
    }

    func testPointerRefreshesCoalesceWithinOneView() throws {
        try XCTSkipUnless(LoomShaders.isAvailable, "Requires Metal")
        let source = """
        import "glass:ui"
        GlassButton(id: "button",label: "Save")
        """
        let first = try mount(source)
        let second = try mount(source)
        RunLoop.current.run(until: Date().addingTimeInterval(0.04))
        var samples = [0, 0]
        first.view.layerInput = { _, _ in samples[0] += 1; return .zero }
        second.view.layerInput = { _, _ in samples[1] += 1; return .zero }
        for _ in 0..<12 { first.view.refreshLayerInputs() }
        RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        XCTAssertEqual(samples, [1, 0])
        second.view.refreshLayerInputs()
        RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        XCTAssertEqual(samples, [1, 1])
    }
}

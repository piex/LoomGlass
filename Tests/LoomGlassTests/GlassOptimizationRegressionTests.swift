import AppKit
import XCTest
import LoomCore
@_spi(LoomTools) @testable import LoomUI
@testable import LoomGlass

final class GlassOptimizationRegressionTests: XCTestCase {
    // P2 #1: Dual-theme shader color strings ("#light|#dark") must resolve per theme.
    @MainActor
    func testDualThemeShaderColorPackingRespectsTheme() throws {
        _ = NSApplication.shared
        let dual: [Value] = [.string("#ff0000|#00ff00")]

        let light = LoomShaderState.pack(dual, theme: GlassLibrary.lightTheme)
        XCTAssertEqual(light[0], 1, accuracy: 1e-5)
        XCTAssertEqual(light[1], 0, accuracy: 1e-5)
        XCTAssertEqual(light[2], 0, accuracy: 1e-5)
        XCTAssertEqual(light[3], 1, accuracy: 1e-5)

        let dark = LoomShaderState.pack(dual, theme: GlassLibrary.darkTheme)
        XCTAssertEqual(dark[0], 0, accuracy: 1e-5)
        XCTAssertEqual(dark[1], 1, accuracy: 1e-5)
        XCTAssertEqual(dark[2], 0, accuracy: 1e-5)
        XCTAssertEqual(dark[3], 1, accuracy: 1e-5)

        // Verify in-place scratch reuse also switches themes cleanly.
        var reused: [Float] = []
        LoomShaderState.pack([.string("#ff000080|#00ff00ff")], into: &reused, theme: GlassLibrary.lightTheme)
        XCTAssertEqual(reused[0], 1, accuracy: 1e-5)
        XCTAssertEqual(reused[1], 0, accuracy: 1e-5)
        XCTAssertEqual(reused[3], Float(0x80) / 255, accuracy: 1e-5)

        LoomShaderState.pack([.string("#ff000080|#00ff00ff")], into: &reused, theme: GlassLibrary.darkTheme)
        XCTAssertEqual(reused[0], 0, accuracy: 1e-5)
        XCTAssertEqual(reused[1], 1, accuracy: 1e-5)
        XCTAssertEqual(reused[3], 1, accuracy: 1e-5)

        // Mount real GlassButton screens in light then dark appearance.
        let doc = try GlassDocument(source: """
        import "glass:ui"
        GlassButton(id: "btn", label: "Tint", color: "#ff0000|#00ff00")
        """)
        let lightScreen = try GlassScreen(document: doc, appearance: .light, reduceMotion: true)
        let darkScreen = try GlassScreen(document: doc, appearance: .dark, reduceMotion: true)
        let lightSurface = try XCTUnwrap(lightScreen.view.plugin(GlassInteraction.self)?.controls["btn"]?.part("surface"))
        let darkSurface = try XCTUnwrap(darkScreen.view.plugin(GlassInteraction.self)?.controls["btn"]?.part("surface"))
        if let lightLayer = lightSurface.renderObject as? LoomLayer, let lightShader = lightLayer.shader,
           let darkLayer = darkSurface.renderObject as? LoomLayer, let darkShader = darkLayer.shader {
            // lg_surface packs color in arg slot 2 (float indices 8..11).
            XCTAssertEqual(lightShader.args[8], 1, accuracy: 1e-3)
            XCTAssertEqual(lightShader.args[9], 0, accuracy: 1e-3)
            XCTAssertEqual(darkShader.args[8], 0, accuracy: 1e-3)
            XCTAssertEqual(darkShader.args[9], 1, accuracy: 1e-3)
        }
    }

    // P2 #2: Reloading a document via LoomView.update(context:document:) replaces plugins;
    // validateIDs(), layerInput, and nativeGesture must follow the newly attached plugin.
    @MainActor
    func testDocumentReloadRefreshesPluginReferences() throws {
        _ = NSApplication.shared
        let validSource = """
        import "glass:ui"
        GlassButton(id: "ok", label: "OK")
        """
        let duplicateSource = """
        import "glass:ui"
        VStack {
            GlassButton(id: "dup", label: "One")
            GlassButton(id: "dup", label: "Two")
        }
        """

        for trust in GlassTrust.allCases {
            let validDoc = try GlassDocument(source: validSource, trust: trust)
            let dupDoc = try GlassDocument(source: duplicateSource, trust: trust)
            let screen = try GlassScreen(document: validDoc, appearance: .light, reduceMotion: true)
            XCTAssertNoThrow(try screen.validateIDs())

            var ctx = LoomUIContext(theme: GlassLibrary.lightTheme, localize: { $0 })
            ctx.libraries = dupDoc.libraries
            screen.view.update(context: ctx, document: dupDoc.document)
            screen.view.updateNow()
            XCTAssertThrowsError(try screen.validateIDs(), "Expected duplicate ID error after reload in \(trust)") { error in
                guard case .invalidID("dup") = error as? GlassScreenError else {
                    return XCTFail("Expected .invalidID(\"dup\"), got \(error)")
                }
            }
        }

        // In .app mode, also verify layerInput and nativeGesture route to the new GlassInteraction plugin.
        let reloadedSource = """
        import "glass:ui"
        GlassButton(id: "ok", label: "Reloaded")
        """
        let doc1 = try GlassDocument(source: validSource, trust: .app)
        let doc2 = try GlassDocument(source: reloadedSource, trust: .app)
        let screen = try GlassScreen(document: doc1, frame: NSRect(x: 0, y: 0, width: 320, height: 120),
                                     appearance: .light, reduceMotion: false)
        let oldPlugin = try XCTUnwrap(screen.view.plugin(GlassInteraction.self))

        var ctx = LoomUIContext(theme: GlassLibrary.lightTheme, localize: { $0 })
        ctx.libraries = doc2.libraries
        screen.view.update(context: ctx, document: doc2.document)
        screen.view.updateNow()

        let newPlugin = try XCTUnwrap(screen.view.plugin(GlassInteraction.self))
        XCTAssertTrue(oldPlugin !== newPlugin)
        XCTAssertNoThrow(try screen.validateIDs())

        // Verify layerInput reads lighting from the newly mounted plugin.
        let surface = try XCTUnwrap(newPlugin.controls["ok"]?.part("surface"))
        let rect = screen.view.rect(of: surface)
        newPlugin.mouseMoved(screen.view, at: CGPoint(x: rect.midX, y: rect.midY))
        let input = try XCTUnwrap(screen.view.layerInput)("lg_surface", surface)
        XCTAssertNotEqual(input, .zero)
        XCTAssertEqual(input.z, 1)
        XCTAssertEqual(input.w, 1)

        // Verify nativeGesture hits the new plugin instead of the detached old one.
        let button = try XCTUnwrap(screen.view.element(id: "ok"))
        let pressAction = try XCTUnwrap(button.style.onPress)
        let handled = try XCTUnwrap(screen.view.nativeGesture)(button, pressAction, .press(true, CGPoint(x: 10, y: 10)))
        XCTAssertTrue(handled)
        XCTAssertEqual(newPlugin.nativeSamples, 1)
        XCTAssertEqual(oldPlugin.nativeSamples, 0)
    }

    // P2 #3: Calendar and DateFormatter must track TimeZone.current changes.
    @MainActor
    func testCalendarAndReelSummaryFollowTimeZoneChanges() throws {
        _ = NSApplication.shared
        let saved = NSTimeZone.default
        defer { NSTimeZone.default = saved }

        let tzWest = try XCTUnwrap(TimeZone(secondsFromGMT: -8 * 3600))
        let tzEast = try XCTUnwrap(TimeZone(secondsFromGMT: 8 * 3600))
        // 2025-01-01 20:00:00 UTC -> 2025-01-01 12:00 in UTC-8, 2025-01-02 04:00 in UTC+8.
        let source = """
        import lg
        state tick = 0
        VStack {
            Text(str(lg.datePreset("tomorrow", 1735761600)[1])).id("day")
            Text(lg.reelSummary(2025, 1, 1, 9, 0)).id("summary")
        }
        """

        NSTimeZone.default = tzWest
        let westScreen = try GlassScreen(source: source, reduceMotion: true)
        XCTAssertEqual(westScreen.view.element(id: "day")?.style.text, "1")
        XCTAssertEqual(westScreen.view.element(id: "summary")?.style.text, "Wednesday, January 1 at 9:00 AM")

        NSTimeZone.default = tzEast
        let eastScreen = try GlassScreen(source: source, reduceMotion: true)
        XCTAssertEqual(eastScreen.view.element(id: "day")?.style.text, "2")
        XCTAssertEqual(eastScreen.view.element(id: "summary")?.style.text, "Wednesday, January 1 at 9:00 AM")
    }

    // P2 #4: Restricted-mode popup must recover after a rejected __glassPopup write.
    @MainActor
    func testRestrictedPopupRecoversAfterStateBudgetRejection() throws {
        _ = NSApplication.shared
        let source = """
        import "glass:ui"
        state choice = 0
        state filler = []
        GlassSelect(id: "pick", items: ["One", "Two", "Three"], selection: $choice, width: 180)
        """

        // Build chunks of 1 MiB strings so we can fill nearly all of LoomRuntimeLimits.stateBytes (16 MiB).
        let maxChunk = String(repeating: "a", count: LoomRuntimeLimits.stringBytes)

        for trust in [GlassTrust.user, .untrusted] {
            let screen = try GlassScreen(source: source, trust: trust,
                                         frame: NSRect(x: 0, y: 0, width: 400, height: 320),
                                         appearance: .light, reduceMotion: true)
            let fillerSlot = try XCTUnwrap(screen.document.document.slot(named: "filler"))

            // Fill state memory down to just under 100 bytes so __glassPopup write is rejected.
            var chunks: [Value] = []
            for _ in 0..<15 { chunks.append(.string(maxChunk)) }
            var tailSize = LoomRuntimeLimits.stringBytes
            while tailSize > 0 {
                let candidate = chunks + [.string(String(repeating: "b", count: tailSize))]
                if screen.view.runtime.set(slot: fillerSlot, .list(candidate)) {
                    chunks = candidate
                    break
                }
                tailSize -= 1024
            }
            // Top up to leave < 64 bytes available.
            var step = 512
            while step >= 16 {
                let candidate = chunks + [.string(String(repeating: "c", count: step))]
                if screen.view.runtime.set(slot: fillerSlot, .list(candidate)) {
                    chunks = candidate
                } else {
                    step /= 2
                }
            }
            screen.view.updateNow()

            // Attempt to open GlassSelect while state memory is exhausted.
            let trigger = try XCTUnwrap(screen.view.element(id: "pick"))
            XCTAssertTrue(screen.view.automationTap(trigger))
            screen.view.updateNow()
            XCTAssertTrue(screen.view.runtime.value(of: "__glassPopup")?.isNull ?? true,
                          "Popup write should have been rejected under full state budget in \(trust)")

            // Free state space and re-render; popup must now recover and publish.
            XCTAssertTrue(screen.view.runtime.set(slot: fillerSlot, .list([])))
            screen.view.updateNow()
            let published = try XCTUnwrap(screen.view.runtime.value(of: "__glassPopup"))
            XCTAssertFalse(published.isNull, "Popup should recover after freeing state budget in \(trust)")
            if case let .record(rec) = published {
                XCTAssertEqual(rec["id"]?.asString, "pick")
            } else {
                XCTFail("Expected popup record in \(trust), got \(published)")
            }
        }
    }

    // P3 #5: Accordion line layout cache must not collide when title/body contain delimiters.
    @MainActor
    func testAccordionLinesCacheAvoidsDelimiterCollisions() throws {
        _ = NSApplication.shared
        let first = try GlassScreen(source: """
        import lg
        Text(lg.accordionLines("A", "B.|C", 400)[0]).id("line")
        """, reduceMotion: true)
        let second = try GlassScreen(source: """
        import lg
        Text(lg.accordionLines("A.|B", "C", 400)[0]).id("line")
        """, reduceMotion: true)

        XCTAssertEqual(first.view.element(id: "line")?.style.text, "B.|C")
        XCTAssertEqual(second.view.element(id: "line")?.style.text, "C")
    }

    // P3 #6: Accordion cache must distinguish canonically equivalent Unicode strings with distinct UTF-8 bytes.
    @MainActor
    func testAccordionLinesCachePreservesDistinctUTF8Bytes() throws {
        _ = NSApplication.shared
        let kelvinASCII = "K"         // U+004B
        let kelvinSign = "\u{212A}"   // U+212A (canonically equivalent to "K")
        let nfc = "\u{00E9}"          // é (NFC)
        let nfd = "e\u{0301}"         // e + U+0301 (NFD)

        func run(_ body: String) throws -> String {
            let screen = try GlassScreen(source: """
            import lg
            state body = ""
            Text(lg.accordionLines("T", body, 400)[0]).id("line")
            """, initialState: ["body": .string(body)], reduceMotion: true)
            return try XCTUnwrap(screen.view.element(id: "line")?.style.text)
        }

        let outASCII = try run(kelvinASCII)
        let outSign = try run(kelvinSign)
        XCTAssertEqual(Array(outASCII.utf8), Array(kelvinASCII.utf8))
        XCTAssertEqual(Array(outSign.utf8), Array(kelvinSign.utf8))

        let outNFC = try run(nfc)
        let outNFD = try run(nfd)
        XCTAssertEqual(Array(outNFC.utf8), Array(nfc.utf8))
        XCTAssertEqual(Array(outNFD.utf8), Array(nfd.utf8))
    }

    // P3 #7: Public lg.waveFrame must keep exact particle coordinates even when opacity is 0.
    @MainActor
    func testWaveFramePreservesInvisibleParticleCoordinates() throws {
        _ = NSApplication.shared
        let direction = GlassWave.Direction.left
        // One transparent dot per sample from the original 640 x 420 left sweep.
        let samples: [(progress: Double, index: Int, x: Double, y: Double)] = [
            (0.0, 0, 70.5159175, 97.4919457),
            (0.5, 1, 851.9361063, 10.2126092),
            (0.8, 0, 943.1777011, 105.8522375)
        ]
        for (progress, index, x, y) in samples {
            let wave = GlassWave(direction: direction, progress: progress, width: 640, height: 420,
                                 x: 0, y: 210, sourceRadius: 24, dark: false)
            let dots = wave.dots
            XCTAssertEqual(dots.count, 64, "progress=\(progress)")
            let atOrigin = dots.filter { $0.x == 0 && $0.y == 0 }.count
            XCTAssertEqual(atOrigin, 0, "Transparent particles must retain computed coordinates at progress=\(progress)")

            // Also verify the public Loom lg.waveFrame entry point returns the exact same dots.
            let screen = try GlassScreen(source: """
            import lg
            state p = 0.0
            VStack {
                let frame = lg.waveFrame(\(direction.rawValue), p, 640, 420, 0, 210, 24, false)
                Text(str(len(frame.dots))).id("count")
                    .hostData(frame)
            }
            """, initialState: ["p": .double(progress)], reduceMotion: true)
            let host = try XCTUnwrap(screen.view.element(id: "count")?.style.hostData)
            guard case let .record(record) = host, let valueDots = record["dots"]?.asList else {
                return XCTFail("Expected waveFrame dots list")
            }
            XCTAssertEqual(valueDots.count, dots.count)
            for (i, item) in valueDots.enumerated() {
                guard dots.indices.contains(i), let fields = item.asList, fields.count == 4 else {
                    return XCTFail("Invalid wave dot at index \(i)")
                }
                let dot = dots[i]
                let expected = [dot.x, dot.y, dot.size, dot.opacity]
                for j in fields.indices {
                    XCTAssertEqual(try XCTUnwrap(fields[j].asDouble), expected[j], accuracy: 1e-12,
                                   "progress=\(progress), dot=\(i), field=\(j)")
                }
            }
            guard dots.indices.contains(index) else { return XCTFail("Missing reference dot") }
            XCTAssertEqual(dots[index].opacity, 0)
            XCTAssertEqual(dots[index].x, x, accuracy: 1e-6)
            XCTAssertEqual(dots[index].y, y, accuracy: 1e-6)

            // Visible particles must remain identical when skipInvisible is enabled for internal sweep rendering.
            var skipped: [GlassWave.Dot] = []
            wave.forEachDot(skipInvisible: true) { x, y, size, opacity in
                skipped.append(GlassWave.Dot(x: x, y: y, size: size, opacity: opacity))
            }
            XCTAssertEqual(skipped.count, dots.count)
            for (full, fast) in zip(dots, skipped) {
                XCTAssertEqual(fast.opacity, full.opacity, accuracy: 1e-12)
                if full.opacity > 0 {
                    XCTAssertEqual(fast.x, full.x, accuracy: 1e-12)
                    XCTAssertEqual(fast.y, full.y, accuracy: 1e-12)
                    XCTAssertEqual(fast.size, full.size, accuracy: 1e-12)
                }
            }
        }
    }
}

import AppKit
import LoomCore
@_spi(LoomTools) import LoomUI

extension GlassAudit {
    /// Use the same controls at every size. Only the unrelated, eagerly
    /// mounted grid grows. The window stays offscreen, like the frame audit.
    @MainActor static func measureUpdates(rows: Int, runs: Int) throws {
        let source = """
        import "glass:ui"
        state alpha = 0.5
        state title = "Ready"
        state volume = 10
        state sound = false
        VStack(spacing: 8) {
            Rect().fill(.accent).frame(width: 120,height: 6).opacity(alpha).id("status")
            Text(title).font(.ui).color(.text).id("title")
            GlassSlider(id: "level",value: $volume)
            GlassSwitch(id: "check",isOn: $sound)
            ScrollView {
                VStack(spacing: 8) {
                    for r in range(\(rows)) key r {
                        HStack(spacing: 12) {
                            for j in range(4) key j {
                                GlassActionButton(id: "b"+str(r*4+j),label: "Deploy",phase: "idle")
                            }
                        }
                    }
                }
            }.fillHeight()
        }.fillWidth().fillHeight().background(.stage)
        """
        let doc = try GlassDocument(source: source)
        if let warning = doc.warnings.first { throw warning }

        func time(_ name: String, _ run: Int, samples: Int = 64, _ work: (Int) throws -> Void) rethrows {
            var times: [Double] = []
            times.reserveCapacity(samples)
            for i in 0..<(samples + 4) {
                let start = CACurrentMediaTime()
                try work(i)
                let elapsed = (CACurrentMediaTime() - start) * 1e6
                if i >= 4 { times.append(elapsed) }
            }
            for (i, us) in times.enumerated() { print("\(name),\(rows*4),\(run),\(i),\(us)") }
            CATransaction.flush()
        }

        if rows == 0 {
            for run in 1...runs {
                let revisions = (0..<12).map { source.replacingOccurrences(of: "Ready", with: "Revision \(run)-\($0)") }
                try time("documentChanged", run, samples: 8) { i in _ = try GlassDocument(source: revisions[i]) }
                try time("documentRepeat", run, samples: 8) { _ in _ = try GlassDocument(source: source) }
            }
        }
        let size = NSRect(x: 0, y: 0, width: 900, height: 680)
        let page = try GlassScreen(document: doc, frame: size, appearance: .light, reduceMotion: false)
        let view = page.view
        let window = NSWindow(contentRect: size, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.contentView = nil }
        view.updateNow()
        let driver = view.plugin(GlassInteraction.self)!
        precondition(driver.controls.count == rows * 4 + 2)
        CATransaction.flush()
        for run in 1...runs {
            try autoreleasepool {
                try time("unchanged", run) { _ in try page.set("sound", false) }
                try time("opacity", run) { i in try page.set("alpha", .double(Double(i % 50 + 10) / 80)) }
                precondition(view.element(id: "status")?.style.opacity == 27.0 / 80)
                try time("text", run) { i in try page.set("title", i % 2 == 0 ? "Ready" : "Saved") }
                precondition(view.element(id: "title")?.style.text == "Saved")
                try time("slider", run) { i in try page.set("volume", .int(i % 60 + 12)) }
                precondition(driver.controls["level"]?.target == 0.19)
                try time("sliderFrame", run) { i in
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    try page.set("volume", .int(85 - i % 60))
                    driver.advance(view, dt: 1.0 / 120)
                    CATransaction.commit()
                    CATransaction.flush()
                }
                precondition(driver.controls["level"]?.target == 0.78)
                try time("toggle", run) { i in try page.set("sound", .bool(i % 2 == 0)) }
                precondition(driver.controls["check"]?.target == 0 && page.value("sound") == false)
            }
        }
    }
}

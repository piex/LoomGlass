import AppKit
import LoomCore
@_spi(LoomTools) import LoomUI

extension GlassAudit {
    struct AuditFailure: Error, CustomStringConvertible {
        let description: String
        init(_ reason: String) { description = reason }
    }

    /// Uses the same view and its own display link, without calling advance(),
    /// disabling occlusion, adding a second subscriber, or taking snapshots.
    /// The counter is a callback counter. Compositor presentation is separate.
    @MainActor
    static func runLive(_ scenes: [Scene], output: URL) throws {
        let requested = ProcessInfo.processInfo.environment["GLASS_HZ"].flatMap(Int.init)
        let display = requested.map { hz in NSScreen.screens.first { $0.maximumFramesPerSecond == hz } } ?? NSScreen.main
        guard !scenes.isEmpty, let screen = display else { throw AuditFailure("No scenes or matching display") }
        print("Requested screen   \(screen.maximumFramesPerSecond) Hz   \(screen.backingScaleFactor)x")
        NSApp.setActivationPolicy(.accessory)
        NSApp.finishLaunching()
        @MainActor func makePanel() -> NSPanel {
            let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 456, height: 410),
                                 styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.hidesOnDeactivate = false
            window.level = .floating
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
            window.ignoresMouseEvents = true
            window.title = "LoomGlass"
            return window
        }
        var window = makePanel()
        defer {
            LoomView.frameClockProbe = nil
            window.orderOut(nil)
            window.close()
        }
        let record = CommandLine.arguments.contains("--record")
        let target = output.appendingPathComponent(record ? "recording-clock.csv" : "display.csv")
        var rows = "component,frame,elapsed_ms,interval_ms,period_ms,callback_us,margin_ms,native_hz,divisor,capped\n"
        struct Occluded: Error {}
        @MainActor func measure(_ scene: Scene, attempt: Int) throws {
            try autoreleasepool {
                let grid = scene.name.hasPrefix("spinner-")
                let size = NSSize(width: grid ? 860 : 456, height: grid ? 600 : 410)
                window.setContentSize(size)
                let bounds = screen.visibleFrame
                let left = attempt % 2 == 0
                let x = left ? bounds.minX + 20 : bounds.maxX - size.width - 20
                let y = attempt > 2 ? bounds.minY + size.height + 56 : bounds.maxY - 24
                window.setFrameTopLeftPoint(NSPoint(x: x, y: y))
                window.title = "LoomGlass   ·   \(scene.name)"
                let doc = try GlassDocument(source: scene.source)
                let page = try GlassScreen(document: doc, frame: NSRect(origin: .zero, size: size),
                                           appearance: .light, reduceMotion: false)
                let view = page.view
                let driver = view.plugin(GlassInteraction.self)!
                window.contentView = view
                defer {
                    LoomView.frameClockProbe = nil
                    window.contentView = nil
                }
                window.orderFrontRegardless()
                view.updateNow()
                var obscured = false
                @MainActor func spin(_ seconds: Double) {
                    let until = CACurrentMediaTime() + seconds
                    while CACurrentMediaTime() < until {
                        let step = Date(timeIntervalSinceNow: min(0.004, until - CACurrentMediaTime()))
                        if let event = NSApp.nextEvent(matching: .any, until: step, inMode: .default, dequeue: true) {
                            NSApp.sendEvent(event)
                        }
                        NSApp.updateWindows()
                        if !view.loomIsVisible { obscured = true }
                    }
                }
                spin(0.22)
                for _ in 0..<30 where !view.loomIsVisible { spin(0.05) }
                guard view.loomIsVisible else { throw Occluded() }
                @MainActor func location(_ id: String) throws -> NSRect {
                    guard let element = view.element(id: id) else { throw AuditFailure("Missing \(id)") }
                    return view.rect(of: element)
                }
                @MainActor func pointer(_ type: NSEvent.EventType, _ p: NSPoint) throws {
                    guard let event = NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil),
                        modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
                    else { throw AuditFailure("Cannot create pointer event") }
                    switch type {
                    case .leftMouseDown: view.mouseDown(with: event)
                    case .leftMouseDragged: view.mouseDragged(with: event)
                    default: view.mouseUp(with: event)
                    }
                }
                obscured = false
                let recorder = Process()
                let url = output.appendingPathComponent(scene.name + ".mp4")
                let temporary = output.appendingPathComponent(".attempt-" + UUID().uuidString + ".mp4")
                defer { if record { try? FileManager.default.removeItem(at: temporary) } }
                if record {
                    guard let path = ProcessInfo.processInfo.environment["GLASS_RECORDER"] else {
                        throw AuditFailure("Missing recording tool")
                    }
                    guard !FileManager.default.fileExists(atPath: url.path) else {
                        throw AuditFailure("Recording already exists at " + url.path)
                    }
                    recorder.executableURL = URL(fileURLWithPath: path)
                    recorder.arguments = [String(window.windowNumber), temporary.path, "6.1"]
                    try recorder.run()
                    spin(1.6)
                }
                var samples: [LoomFrameSample] = []
                samples.reserveCapacity(600)
                LoomView.frameClockProbe = { samples.append($0) }
                let start = CACurrentMediaTime()
                let duration = min(4.45, Double(scene.ticks) / (grid ? 120 : 60))
                switch scene.event {
                case .press(let id), .tap(let id):
                    let r = try location(id)
                    let p = NSPoint(x: r.midX, y: r.midY)
                    try pointer(.leftMouseDown, p)
                    if case .press = scene.event { spin(0.25) }
                    try pointer(.leftMouseUp, p)
                case .drag(let x, let dx):
                    let r = try location("x")
                    var p = NSPoint(x: r.minX + x, y: r.midY)
                    try pointer(.leftMouseDown, p)
                    for i in 1...90 {
                        spin(start + Double(i) / 120 - CACurrentMediaTime())
                        p.x = r.minX + x + dx * Double(i) / 90
                        try pointer(.leftMouseDragged, p)
                    }
                    try pointer(.leftMouseUp, p)
                case .slide:
                    let r = try location("x")
                    var p = NSPoint(x: r.minX + 32, y: r.midY)
                    try pointer(.leftMouseDown, p)
                    for i in 1...34 {
                        spin(start + Double(i) / 120 - CACurrentMediaTime())
                        p.x += 7.25
                        try pointer(.leftMouseDragged, p)
                    }
                    try pointer(.leftMouseUp, p)
                case .set(let key, let value): try page.set(key, value)
                case .loop: break
                }
                view.updateNow()
                if scene.name == "ActionInSweep" {
                    spin(start + 14.0/60 - CACurrentMediaTime())
                    try page.set("level", 58)
                    spin(start + 40.0/60 - CACurrentMediaTime())
                    try page.set("level", 6)
                }
                spin(start + duration - CACurrentMediaTime())
                if record {
                    while recorder.isRunning { spin(0.02) }
                    guard recorder.terminationStatus == 0 else { throw AuditFailure("Recording failed") }
                }
                guard !obscured && view.loomIsVisible else { throw Occluded() }
                if let requested, !samples.allSatisfy({ Int($0.nativeRate.rounded()) == requested }) {
                    throw AuditFailure("Window left the \(requested) Hz display")
                }
                guard samples.count > 5 else {
                    throw AuditFailure("Missing display callbacks for \(scene.name) (\(samples.count))")
                }
                if let c = driver.controls["x"] {
                    let ok: Bool
                    switch c.kind {
                    case .menu, .select, .popover, .dropdown: ok = c.open
                    case .accordion, .toggle, .checkbox, .slide, .toast, .dialog, .carousel: ok = c.target == 1
                    case .tabs, .action: ok = c.target == 2
                    case .slider: ok = abs(c.target - 0.8) < 0.001
                    case .sweep: ok = c.elapsed > 0.1
                    default: ok = true
                    }
                    guard ok else { throw AuditFailure("Input did not reach \(scene.name)") }
                }
                try page.validateIDs()
                if record { try FileManager.default.moveItem(at: temporary, to: url) }
                var previous: CFTimeInterval?
                for (index, sample) in samples.enumerated() {
                    let gap = previous.map { String((sample.start - $0) * 1_000) } ?? ""
                    let time = (sample.start - start) * 1_000
                    let period = (sample.target - sample.timestamp) * 1_000
                    let work = (sample.end - sample.start) * 1_000_000
                    let margin = (sample.target - sample.end) * 1_000
                    rows += "\(scene.name),\(index),\(time),\(gap),\(period),\(work),\(margin),\(sample.nativeRate),\(sample.divisor),\(sample.capped)\n"
                    previous = sample.start
                }
                print("\(scene.name)  \(samples.count) display callbacks")
                fflush(stdout)
                try rows.write(to: target, atomically: true, encoding: .utf8)
            }
        }
        for scene in scenes {
            for attempt in 1...4 {
                do {
                    try measure(scene, attempt: attempt)
                    break
                } catch is Occluded {
                    // Never force a hidden clock to run. A panel ordered out
                    // during a Space change can remain occluded when reused.
                    // Keep the same screen and replay the full scene.
                    print("Discarded occluded run of \(scene.name), attempt \(attempt).")
                    if attempt == 4 { throw AuditFailure("Lost visibility during \(scene.name)") }
                    window.orderOut(nil)
                    window.close()
                    window = makePanel()
                }
            }
        }
    }
}

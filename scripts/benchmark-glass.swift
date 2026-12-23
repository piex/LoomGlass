import AppKit
import LoomCore
@_spi(LoomTools) import LoomUI

/// This driver is compiled with the selected library sources. It does not link
/// the gallery. One benchmark can therefore exercise two unmodified checkouts.
@main
struct GlassAudit {
    enum Event {
        case press(String), tap(String), slide, drag(Double, Double), set(String, Value), loop
    }
    struct Scene {
        let name: String
        let source: String
        let event: Event
        let ticks: Int
        init(_ name: String, _ control: String, _ event: Event, _ frames: Int = 48) {
            self.name = name
            self.event = event
            ticks = frames
            source = """
            import "glass:ui"
            state flag = false
            state i = 0
            state level = 22
            state phase = "pending"
            state name = ""
            state date = [2024,2,29]
            state items = ["Today","Week","Month"]
            ZStack {
                \(control)
            }.fillWidth().fillHeight().background(.stage)
            """
        }
    }
    static let catalog: [Scene] = [
        Scene("GlassButton", ##"GlassButton(id:"x",label:"Send",symbol:"paperplane.fill",color:"#0a6cff")"##, .press("x")),
        Scene("GlassActionButton", ##"GlassActionButton(id:"x",label:"Send",pending:"Deploying update",success:"Deployed",phase:phase)"##, .set("phase","success"),90),
        Scene("GlassSwitch", ##"GlassSwitch(id:"x",isOn:$flag,label:"Reminders")"##, .tap("x")),
        Scene("GlassCheckbox", ##"GlassCheckbox(id:"x",checked:$flag,label:"Notifications")"##, .tap("x")),
        Scene("GlassSlider", ##"GlassSlider(id:"x",value:$level,label:"Volume")"##, .set("level",80),26),
        Scene("GlassCard", ##"GlassCard(id:"x",width:242,height:130,interactive:true) { Text("Card") }"##, .press("x.face")),
        Scene("GlassBadge", ##"GlassBadge(id:"x",label:"Active",moving:true)"##, .loop,90),
        Scene("GlassTabs", ##"GlassTabs(id:"x",items:items,selection:$i)"##, .tap("x.item.2")),
        Scene("GlassButtonGroup", ##"GlassButtonGroup(id:"x",items:items,selection:$i)"##, .press("x.item.1")),
        Scene("GlassInput", ##"GlassInput(id:"x",text:$name,placeholder:"Name of recipient or company for this delivery",width:198)"##, .loop,90),
        Scene("GlassSearch", ##"GlassSearch(id:"x",text:$name,placeholder:"Search across all archived messages and replies",width:204)"##, .loop,90),
        Scene("GlassSlideToConfirm", ##"GlassSlideToConfirm(id:"x",confirmed:$flag)"##, .slide,56),
        Scene("GlassAccordion", ##"GlassAccordion(id:"x",expanded:$flag,title:"Options") { Text("Custom content") }"##, .tap("x.header")),
        Scene("GlassSelect", ##"GlassSelect(id:"x",items:items,selection:$i,placement:"top")"##, .tap("x"),58),
        Scene("GlassMenu", ##"GlassMenu(id:"x",items:items)"##, .tap("x")),
        Scene("GlassDropdownMenu", ##"GlassDropdownMenu(id:"x",label:"Create",items:items)"##, .tap("x"),60),
        Scene("GlassPopover", ##"GlassPopover(id:"x",label:"Details",presented:$flag) { Text("Details") }"##, .tap("x"),60),
        Scene("GlassDialog", ##"GlassDialog(id:"x",presented:$flag,title:"Save changes?",message:"Your local settings will update.")"##, .set("flag",true),32),
        Scene("GlassToast", ##"GlassToast(id:"x",presented:$flag,message:"Changes saved",duration:0,action:"Undo")"##, .set("flag",true),32),
        Scene("GlassSweep", ##"GlassSweep(id:"x",trigger:i,anchor:"go") { GlassButton(id:"go",label:"Ripple",color:"#0a6cff") }"##, .set("i",1),252),
        Scene("GlassDateReel", ##"GlassDateReel(id:"x",date:$date)"##, .set("date",[2025,5,27])),
        Scene("GlassCarousel", """
            GlassCarousel(id:"x",items:items,selection:$i) {
                slot slide(item,j) {
                    ZStack {
                        Rect().fill(j == 0 ? "#70bcdf" : (j == 1 ? "#66adb1" : "#c696ef")).fillWidth().fillHeight()
                        Text(item).font(.tileTitle).color(.text)
                    }
                }
            }
            """, .set("i",1),50),
        Scene("ActionInSweep", """
            GlassSweep(id:"x",trigger:i,anchor:"send") {
                GlassActionButton(id:"send",label:"Deploy",pending:"Deploying update",success:"Deployed",
                                  phase:i == 0 ? "pending" : "success")
                    .offset(x:18,y:level-22)
            }
            """, .set("i",1),254),
        Scene("SideSweep", """
            GlassSweep(id:"x",trigger:i,direction:"right") {
                GlassCard(id:"c",width:252,height:132) { Text("Changes saved").font(.tileTitle).color(.text) }
            }
            """, .set("i",1),220),
        Scene("SliderDrag", ##"GlassSlider(id:"x",value:$level,width:260,step:1)"##, .drag(57.2,150.8),90),
        Scene("SwitchDrag", ##"GlassSwitch(id:"x",isOn:$flag)"##, .drag(16,24),90)
    ]
    static func busy(_ count: Int, _ active: Int) -> Scene {
        let cols = count == 1 ? 1 : 4
        return Scene("spinner-\(count)-\(active)", """
        VStack(spacing: 12) {
            for r in range(\(count / cols)) key r {
                HStack(spacing: 12) {
                    for j in range(\(cols)) key j {
                        let k = r * \(cols) + j
                        GlassActionButton(id: "b"+str(k), label:"Deploy", pending:"Deploying",
                                          phase:k < \(active) ? "pending" : "idle")
                    }
                }
            }
        }
        """,.loop,240)
    }

    @MainActor
    static func main() {
        do { try run() }
        catch {
            FileHandle.standardError.write(Data("Glass benchmark failed. \(error)\n".utf8))
            exit(1)
        }
    }

    @MainActor
    static func run() throws {
        let args = CommandLine.arguments
        let scenes = catalog + [busy(1,1), busy(12,1), busy(12,12), busy(36,1)]
        let only = Set((ProcessInfo.processInfo.environment["GLASS_FILTER"] ?? "").split(separator: ",").map(String.init))
        let chosen = scenes.filter { only.isEmpty || only.contains($0.name) }
        if args[1] == "--list" {
            for scene in chosen { print(scene.name) }
            return
        }
        _ = NSApplication.shared
        let folder = URL(fileURLWithPath: args[1], isDirectory: true)
        if args.contains("--updates") {
            try measureUpdates(rows: Int(args.last!)!, runs: max(1, Int(args[2])!))
            return
        }
        if args.contains("--live") || args.contains("--record") {
            try runLive(chosen, output: folder)
            return
        }
        let runs = Int(args[2])!
        let tracing = args.contains("--trace")
        let pictures = args.contains("--pictures") || tracing
        var log = "component,mode,run,frame,cpu_us,evaluations,flushes\n"
        for scene in chosen {
            let doc = try GlassDocument(source: scene.source)
            if let warning = doc.warnings.first { throw warning }
            if pictures {
                for mode in ["light","dark","reduced"] {
                    try autoreleasepool {
                        _ = try exercise(scene,doc,mode:mode,run:0,folder:folder)
                    }
                }
            }
            if runs > 0 {
                for run in 0...runs {
                    let output = try autoreleasepool {
                        try exercise(scene,doc,mode:"light",run:run,folder:nil)
                    }
                    if run > 0 { log += output }
                    RunLoop.current.run(until: Date().addingTimeInterval(0.008))
                }
            }
            print(scene.name)
            fflush(stdout)
        }
        if runs > 0 {
            try log.write(to:folder.appendingPathComponent("frames.csv"),atomically:true,encoding:.utf8)
        }
    }

    @MainActor static func exercise(_ scene: Scene, _ doc: GlassDocument, mode: String, run: Int, folder: URL?) throws -> String {
        let grid = scene.name.hasPrefix("spinner-")
        let size = NSRect(x:0,y:0,width:grid ? 860 : 456,height:grid ? 600 : 410)
        let page = try GlassScreen(document:doc,frame:size,appearance:mode == "dark" ? .dark : .light,
                                   reduceMotion:mode == "reduced")
        let view = page.view
        let window = NSWindow(contentRect:size,styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.contentView = nil }
        view.updateNow()
        let driver = view.plugin(GlassInteraction.self)!
        let dt = 1 / (grid ? 120.0 : 60.0)
        func step() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            // A live carousel uses elapsed wall time so it can catch up after
            // loading a slide. A paired, manual-clock run must not integrate
            // PNG encoding or process scheduling into either version.
            if scene.name == "GlassCarousel" { driver.controls["x"]?.carousel?.glideTimestamp = 0 }
            driver.advance(view,dt:dt)
            CATransaction.commit()
            CATransaction.flush()
        }
        for _ in 0..<(grid ? 55 : 6) { step() }
        var start = CGPoint.zero
        func send(_ type: NSEvent.EventType,dx:Double=0,dy:Double=0) {
            let location = CGPoint(x:start.x+dx,y:start.y+dy)
            let event = NSEvent.mouseEvent(with:type,location:view.convert(location,to:nil),modifierFlags:[],
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,
                eventNumber:1,clickCount:1,pressure:type == .leftMouseUp ? 0 : 1)!
            switch type {
            case .leftMouseDown: view.mouseDown(with:event)
            case .leftMouseDragged: view.mouseDragged(with:event)
            default: view.mouseUp(with:event)
            }
        }
        let trace = CommandLine.arguments.contains("--trace")
        var geometry = "frame,center_x,center_y,radius_x,radius_y,mask_x,mask_y,mask_radius_x,mask_radius_y,mark_progress\n"
        @MainActor func capture(_ frame:Int) throws {
            guard let folder else { return }
            if trace {
                if let row = try geometryRow(scene, view: view, frame: frame) { geometry += row }
                return
            }
            let file = folder.appendingPathComponent("\(scene.name)-\(mode)-\(frame).png")
            guard let data = view.snapshotPNG(scale:2,drawsNativeControls:true) else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to:file)
        }
        try capture(0)
        switch scene.event {
        case .tap(let id): precondition(view.automationTap(view.element(id:id)!),id)
        case .set(let key,let value): try page.set(key,value)
        case .press(let id):
            let r = view.rect(of:view.element(id:id)!)
            start = CGPoint(x:r.midX,y:r.midY)
            send(.leftMouseDown)
        case .drag(let x, _):
            let r = view.rect(of:view.element(id:"x")!)
            start = CGPoint(x:r.minX+x,y:r.midY)
            send(.leftMouseDown)
        case .slide:
            let r = view.rect(of:view.element(id:"x")!)
            start = CGPoint(x:r.minX+32,y:r.midY)
            send(.leftMouseDown)
        case .loop: break
        }
        view.updateNow()
        if view.hasPendingUpdate { view.updateNow() }
        let dense = trace || (folder != nil && CommandLine.arguments.contains("--dense") && !grid && mode != "reduced")
        let samples: Set<Int> = mode == "reduced" ? [6,scene.ticks] :
            (grid ? [10,21] : [1,4,9,15,21,28,36,44,60,92,160,scene.ticks])
        var log = ""
        for frame in 1...scene.ticks {
            try autoreleasepool {
                let evaluations = view.runtime.stats.evaluations
                let flushes = view.runtime.stats.flushes
                let t = CACurrentMediaTime()
                switch scene.event {
                case .press:
                    if frame == 15 { send(.leftMouseUp) }
                case .drag(_, let distance):
                    if frame <= 45 { send(.leftMouseDragged, dx: distance * Double(frame) / 45) }
                    if frame == 46 { send(.leftMouseUp, dx: distance) }
                case .slide:
                    if frame <= 17 { send(.leftMouseDragged,dx:Double(frame)*14.5) }
                    if frame == 18 { send(.leftMouseUp,dx:246.5) }
                default: break
                }
                if scene.name == "ActionInSweep" {
                    if frame == 14 { try page.set("level", 58) }
                    if frame == 40 { try page.set("level", 6) }
                }
                step()
                let time = (CACurrentMediaTime()-t)*1_000_000
                if folder != nil {
                    if dense || samples.contains(frame) { try capture(frame) }
                } else {
                    log += "\(scene.name),\(mode),\(run),\(frame),\(time),\(view.runtime.stats.evaluations-evaluations),\(view.runtime.stats.flushes-flushes)\n"
                }
            }
        }
        if trace, let folder {
            let file = folder.appendingPathComponent("\(scene.name)-\(mode).csv")
            try geometry.write(to: file, atomically: true, encoding: .utf8)
        }
        try page.validateIDs()
        if scene.name == "SliderDrag" && page.value("level")?.asDouble != 80 { throw AuditFailure("Incomplete slider gesture") }
        if scene.name == "SwitchDrag" && page.value("flag") != true { throw AuditFailure("Incomplete switch gesture") }
        return log
    }
}

extension GlassAudit {
    /// Read the submitted Metal parameters, independently of the driver's
    /// springs. This also works on the unmodified 1.1.0 package.
    @MainActor static func geometryRow(_ scene: Scene, view: LoomView, frame: Int) throws -> String? {
        func shader(_ name: String) -> (Element, [Value])? {
            var result: (Element, [Value])?
            view.runtime.root.forEachDescendant { e in
                if case let .record(s) = e.style.shader, s["value"]?.asString == name, let v = s["args"]?.asList,
                   name != "lg_control_lens" || v.count == 8 {
                    result = (e, v)
                }
            }
            return result
        }
        if scene.name == "GlassSlideToConfirm" {
            guard let (_, args) = shader("lg_control_lens"), args.count == 8,
                  let progress = args[2].asList?[1].asDouble else { throw AuditFailure("Missing mark") }
            return "\(frame),,,,,,,,,\(progress)\n"
        }
        guard let (_, wave) = shader("lg_sweep_wave") else { return nil }
        guard let (canvas, pill) = shader("lg_surface"), let body = pill[0].asList, let size = wave[1].asList,
              let host = wave[7].asList?[1].asList else { throw AuditFailure("Missing wave or body geometry") }
        let box = view.rect(of: canvas)
        let values = [box.minX + (body[0].asDouble ?? 0), box.minY + (body[1].asDouble ?? 0),
                      body[2].asDouble, body[3].asDouble, host[0].asDouble, host[1].asDouble,
                      size[1].asDouble, size[2].asDouble]
        let numbers = try values.map { value -> String in
            guard let value, value.isFinite else { throw AuditFailure("Non-finite geometry") }
            return String(value)
        }
        return "\(frame)," + numbers.joined(separator: ",") + ",\n"
    }
}

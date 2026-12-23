// Record the actual Loom view. Run from the package root with .build/record-window installed.
import AppKit
import LoomGlass
import LoomGlassGallery
@_spi(LoomTools) import LoomUI

let args = CommandLine.arguments
let buttons = ["clear","props","tinted","link","scrim","corners","pull","scroll","relay","edge"].flatMap { ["button-"+$0, "button-"+$0+"-dark"] }
let toasts = ["basic","types","custom","promise"].flatMap { ["toast-"+$0, "toast-"+$0+"-dark"] }
let dialogs = ["basic","stack","inline","alert"].flatMap { ["dialog-"+$0, "dialog-"+$0+"-dark"] }
let dialog = dialogs.contains(args.dropFirst().first ?? "")
let groups = ["button-group-basic","button-group-split","button-group-vertical"].flatMap { [$0, $0+"-dark"] }
let surfaces = ["badge-basic","badge-colors","badge-palette","badge-product","badge-dock",
                "badge-tint","badge-inline","card-basic","card-widgets"].flatMap { [$0,$0+"-dark"] }
guard args.count == 4, dialog || toasts.contains(args[1]) || buttons.contains(args[1]) || groups.contains(args[1]) || surfaces.contains(args[1]) || ["action-button-pull","action-button-pull-dark","sweep-pull","sweep-pull-dark",
                        "date-reel-basic","date-reel-basic-dark","accordion-basic","accordion-basic-dark","accordion-tiles","accordion-tiles-dark",
                        "action-button-basic","action-button-basic-dark","action-button-reset","action-button-reset-dark",
                        "sweep-basic","sweep-basic-dark","sweep-options","sweep-options-dark","input-basic","input-basic-dark","search-basic","search-basic-dark","search-flow","search-flow-dark",
                        "slide-to-confirm-mirror","slide-to-confirm-compact",
                        "slide-to-confirm-mirror-dark","slide-to-confirm-compact-dark","switch","checkbox","switch-dark","checkbox-dark","switch-colors","checkbox-colors","switch-colors-dark","checkbox-colors-dark",
                       "range-slider","range-slider-dark","range-slider-colors","range-slider-colors-dark",
                       "tabs-basic","tabs-icons","tabs-vertical","tabs-hold",
                       "tabs-basic-dark","tabs-icons-dark","tabs-vertical-dark","tabs-hold-dark"].contains(args[1]) else {
    print("Usage: record-controls <demo> <output-folder> <prefix>")
    exit(1)
}
let name = args[1]
let toast = toasts.contains(name)
let isSwitch = name.hasPrefix("switch")
let confirm = name.hasPrefix("slide-to-confirm-")
let sendSlide = name.contains("-compact")
let slider = name.hasPrefix("range-slider")
let colors = name.contains("-colors")
let tabs = name.hasPrefix("tabs-")
let vertical = name.hasPrefix("tabs-vertical")
let icons = name.hasPrefix("tabs-icons")
let input = name.hasPrefix("input-")
let fields = input || name.hasPrefix("search-")
let options = name.hasPrefix("sweep-options")
let payment = name.hasPrefix("sweep-")
let actions = payment || name.hasPrefix("action-button-")
let retry = name.hasPrefix("action-button-reset")
let accordion = name.hasPrefix("accordion-")
let tiles = name.hasPrefix("accordion-tiles")
let scene = name.replacingOccurrences(of:"-dark",with:"")
let reel = name.hasPrefix("date-reel-")
let badge = name.hasPrefix("badge-")
let card = name.hasPrefix("card-")
let surfaceDuration = scene.hasSuffix("-basic") ? "7.4" : scene == "card-widgets" ? "1.8" : "3.8"
let button = buttons.contains(name)
let group = groups.contains(name)
let example = String(scene.split(separator:"-").last!)
let groupDuration = example == "split" ? "7.3" : example == "vertical" ? "8.4" : "10.9"
let slug = toast ? "toast" : dialog ? "dialog" : button ? "button" : group ? "button-group" : badge ? "badge" : card ? "card" : accordion ? "accordion" : actions ? (payment ? "sweep" : "action-button") : fields ? (input ? "input" : "search") : confirm ? "slide-to-confirm" : slider ? "slider" : tabs ? "tabs" : isSwitch ? "switch" : "checkbox"
let duration = scene == "toast-promise" ? "9.8" : toast ? "3.9" : dialog ? "4.8" : button ? "4.6" : group ? groupDuration : reel ? "15.9" : badge || card ? surfaceDuration : accordion || actions || fields || confirm ? "8.5" : slider && !colors ? "6.2" : tabs ? "7.0" : isSwitch && !colors ? "6" : "4.5"
let folder = URL(fileURLWithPath: args[2], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let target = folder.appendingPathComponent(args[3] + "-" + name + ".mp4")
guard !FileManager.default.fileExists(atPath: target.path) else { print("Recording exists"); exit(1) }
_ = NSApplication.shared
// ScreenCaptureKit records a non-key window. Keep this benchmark responsive
// while the window is occluded or another application has keyboard focus.
let recordingActivity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
                                                              reason: "Record a short Loom animation")
func recordingDate() throws -> Date? {
    guard ["date-reel-basic", "slide-to-confirm-mirror", "card-basic", "badge-basic"].contains(scene) else { return nil }
    let data = try Data(contentsOf: URL(fileURLWithPath: "scripts/recording-calendar.json"))
    let parts = try JSONDecoder().decode(DateComponents.self, from: data)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    guard let date = calendar.date(from: parts) else { throw CocoaError(.coderInvalidValue) }
    return date
}
let controller = try LiquidGlassRuntimeController(dark: name.hasSuffix("-dark"), initialSlug: reel ? "introduction" : slug,
                                                  attachOffscreenWindow: true, calendarDate: recordingDate())
let view = controller.view
guard let window = view.window else { exit(2) }
window.setFrameOrigin(.zero)
window.orderFrontRegardless()
// orderFrontRegardless doesn't make the recorder key. NSWindow receives the
// event for pointer lighting but may skip its normal dispatch to NSView.
// Repeated delivery to the same hover target is a no-op in LoomView.
func sendPointerMove(_ event: NSEvent) {
    window.sendEvent(event)
    view.mouseMoved(with: event)
}
func wait(_ seconds: Double) {
    if seconds > 0 { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
}
let ids: [String]
if toast {
    ids = [example == "basic" ? "stage-toast-notify" : example == "types" ? "type-trigger-1" : example == "promise" ? "type-trigger-4" : "receive-message"]
} else if dialog {
    switch example {
    case "basic": ids = ["stage-dialog-trigger","stage-dialog-cancel","stage-dialog-save"]
    case "inline": ids = ["album-trigger","album-cancel","album-copy"]
    case "stack": ids = ["draft-trigger","draft-cancel","draft-discard","draft-save"]
    default: ids = ["stage-alert-trigger","stage-alert-cancel","stage-alert-confirm"]
    }
} else if button {
    switch example {
    case "clear": ids = ["stage-play-btn"]
    case "props":
        let rows = ["material","tint","size","icon","pull"]
        ids = rows.enumerated().flatMap { row, label in
            (0..<[4,5,4,3,2][row]).map { "button-prop-"+label+"-"+String($0) }
        }
    case "tinted": ids = (0..<8).map { "tinted-button-"+String($0) }
    case "link": ids = ["scene-pill-53"]
    case "scrim": ids = ["scene-pill-54","scene-pill-55"]
    case "corners": ids = ["button-corners-new","button-corners-open"]
    default: ids = ["pull-ruler-0","pull-ruler-1","pull-ruler-2"]
    }
} else if group {
    ids = [example == "vertical" ? "stage-group-map" : example == "split" ? "stage-group-split" : "stage-group"]
} else if reel {
    ids = (0..<6).map { "date-wheel-" + String($0) } + ["stage-reel-hour","stage-reel-tomorrow","stage-reel-monday"]
} else if badge || card {
    let targets = ["badge-basic":["stage-badge-card"],"badge-colors":["badge-colour-0"],
                   "badge-palette":["badge-palette-0","badge-palette-5"],"badge-product":["badge-product"],
                   "badge-dock":["badge-dock-3"],"badge-tint":["badge-tint"],"badge-inline":["badge-plan-1"],
                   "card-basic":["stage-card-stage"],"card-widgets":["card-wallpaper-widgets"]]
    ids = targets[scene]!
} else if accordion {
    ids = tiles ? ["stage-accordion-tiles"] : ["stage-acc-shahada","stage-acc-hajj"]
} else if actions {
    ids = options ? ["sweep-play"] : retry ? ["example-action-cart","example-action-fail"] : [payment ? "stage-sweep-pay" : "stage-action-btn"]
} else if fields {
    ids = input ? ["stage-input-field", "stage-input-submit"] : ["stage-search-input"]
} else if confirm {
    ids = [sendSlide ? "send-slide-track" : "stage-slide-track"]
} else if slider {
    ids = colors ? ["Blue","Green","Orange","Pink"].map { "color-slider-" + $0 } : ["stage-slider"]
} else if tabs {
    if vertical { ids = ["select","crop","type","layers"].map { "vertical-tab-" + $0 } }
    else if icons { ids = ["list","grid","rows"].map { "layout-tab-" + $0 } }
    else { ids = ["day","week","month","year"].map { "stage-tab-" + $0 } }
} else {
    ids = colors ? ["Blue", "Green", "Orange", "Pink"].map { "color-" + slug + "-" + $0 }
    : (isSwitch ? ["stage-switch"] : ["stage-checkbox-1","stage-checkbox-2"])
}
func bounds(_ id: String) -> NSRect {
    guard let item = view.element(id: id) else { print("Missing",id); exit(3) }
    return view.rect(of: item)
}
let centerY: CGFloat = button ? (example == "scrim" ? 596 : example == "link" ? 506 : example == "tinted" ? 456 : 460) : scene == "badge-colors" ? 444 : actions && !retry && !payment ? 438 : confirm && !sendSlide ? 514 : slider ? 473.75 : tabs && !vertical ? (icons ? 536 : 526) : 460
if dialog {
    controller.scrollMain(toOffset: max(0, bounds(ids[0]).midY - (example == "inline" ? 612 : 460)))
} else if !reel { controller.scrollMain(toOffset: max(0, (bounds(ids.first!).midY + bounds(ids.last!).midY) / 2 - centerY)) }
wait(0.6)
func saveBounds() throws {
    let boxes = (dialog ? [ids[0]] : ids).map { id -> [String:Double] in
        let box = bounds(id)
        return ["x":box.midX,"y":box.midY,"width":box.width,"height":box.height]
    }
    print(name, boxes)
    try JSONEncoder().encode(boxes).write(to: target.deletingPathExtension().appendingPathExtension("json"))
}
if !reel { try saveBounds() }
let capture = Process(), pipe = Pipe()
capture.executableURL = URL(fileURLWithPath: ".build/record-window")
capture.arguments = [String(window.windowNumber), target.path, duration]
capture.standardOutput = pipe
try capture.run()
let signal = String(decoding: pipe.fileHandleForReading.availableData, as: UTF8.self)
guard signal.contains("READY") else { print(signal); exit(4) }
let origin = ProcessInfo.processInfo.systemUptime
// Retain both clocks. The runtime can keep advancing through a gap in
// ScreenCaptureKit's variable-rate movie, or block on first-use GPU work.
var waveTrace = [[String: Double]]()
var actionInput = [[String: Any]]()
var waveTimer: Timer?
if actions && !retry && !name.contains("-pull") {
    waveTimer = Timer.scheduledTimer(withTimeInterval: 1.0/120, repeats: true) { _ in
        MainActor.assumeIsolated {
            let elapsed = (ProcessInfo.processInfo.systemUptime - origin) * 1000
            let model = view.runtime
            let phase: Double
            if payment {
                let ready = model.value(of: options ? "sweepTurned" : "sweepPaid")?.isTruthy == true
                let working = model.value(of: options ? "sweepRunning" : "sweepBusy")?.isTruthy == true
                phase = ready ? 2 : working ? 1 : 0
            } else {
                phase = model.value(of: "actionPhase")?.asDouble ?? 0
            }
            let progress = model.value(of: payment ? "sweepProg" : "actionSweepProg")?.asDouble ?? 0
            let visible = model.value(of: payment ? "sweepEnergy" : "actionSweepEnergy")?.asDouble ?? 0
            guard let host = view.element(id:ids[0]) else { return }
            let box = view.rect(of:host)
            var row = ["ms":elapsed,"phase":phase,"visible":visible,"progress":progress,
                       "x":Double(box.midX),"y":Double(box.midY),"w":Double(box.width),"h":Double(box.height)]
            if !options, let word = view.element(id: payment ? "glass-action-word-3" : "glass-action-word-2") {
                let rect = view.rect(of: word)
                row["labelLeft"] = Double((rect.minX - box.minX) * 48 / max(1,box.height))
                row["labelY"] = Double(rect.midY - box.midY)
                row["labelWidth"] = Double(rect.width * 48 / max(1,box.height))
            }
            waveTrace.append(row)
        }
    }
}
func until(_ ms: Int) {
    wait(origin + Double(ms)/1000 - ProcessInfo.processInfo.systemUptime)
}
func press(_ index: Int, at ms: Int, hold: Int, offset: Double = 0, label: Bool = false,
           moves: [(Int,Double)] = [], expect: Bool) {
    let box = bounds(ids[index])
    let x = label ? box.maxX + 27 : box.midX + offset
    func send(_ type: NSEvent.EventType, _ delta: Double = 0) {
        let point = NSPoint(x: x + delta, y: box.midY)
        let event = NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            eventNumber: 1, clickCount: 1, pressure: 1)!
        switch type {
        case .mouseMoved: sendPointerMove(event)
        case .leftMouseDown: view.mouseDown(with: event)
        case .leftMouseDragged: view.mouseDragged(with: event)
        default: view.mouseUp(with: event)
        }
    }
    until(ms-45)
    send(.mouseMoved)
    until(ms)
    send(.leftMouseDown)
    for (delay,delta) in moves {
        until(ms + delay)
        send(.leftMouseDragged, delta)
    }
    until(ms + hold)
    send(.leftMouseUp, moves.last?.1 ?? 0)
    until(ms + hold + 250)
    let i = index + (colors ? (isSwitch ? 1 : 2) : 0)
    let value = view.runtime.value(of: isSwitch ? "switchOn" : "cbOn")?.asList?[i].isTruthy
    print(name, ms, value == expect ? "PASS" : "FAIL", "expected", expect)
    if value != expect { success = false }
}
func gesture(_ index: Int, time: Int, hold: Int, expected: Int, cancel: Bool = false, drag: Bool = false) {
    func center(_ i: Int) -> NSPoint {
        let box = bounds(ids[i])
        return NSPoint(x: box.midX, y: box.midY)
    }
    var point = center(index)
    func send(_ type: NSEvent.EventType) {
        let event = NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            eventNumber: 1, clickCount: 1, pressure: 1)!
        switch type {
        case .mouseMoved: sendPointerMove(event)
        case .leftMouseDown: view.mouseDown(with: event)
        case .leftMouseDragged: view.mouseDragged(with: event)
        default: view.mouseUp(with: event)
        }
    }
    func checkHover(_ expected: Int) {
        let group = vertical ? 2 : icons ? 1 : 0
        let actual = view.runtime.value(of: "tabHover")?.asList?[group].asInt
        if actual != expected {
            print(name, time, "hover expected", expected, "got", actual as Any)
            success = false
        }
    }
    until(time-45)
    send(.mouseMoved)
    until(time)
    checkHover(index)
    send(.leftMouseDown)
    if cancel {
        until(time+330)
        if vertical { point.x += 85 } else { point.y += 60 }
        send(.leftMouseDragged)
        checkHover(-1)
    } else if drag {
        for (offset, from, to) in [(100,ids.count-1,0),(500,0,1)] {
            let a = center(from), b = center(to)
            for i in 1...18 {
                until(time + offset + i*20)
                let f = CGFloat(i)/18
                point = NSPoint(x:a.x*(1-f)+b.x*f, y:a.y*(1-f)+b.y*f)
                send(.leftMouseDragged)
            }
        }
    }
    until(time+hold)
    send(.leftMouseUp)
    until(time+hold+110)
    let selection = vertical ? "vTabIndex" : icons ? "layoutTabIndex" : "tabIndex"
    let actual = view.runtime.value(of: selection)?.asInt ?? -1
    print(name, time, actual == expected ? "PASS" : "FAIL", "expected", expected, "got", actual)
    if actual != expected { success = false }
}
struct SliderGesture: Decodable {
    let row, start, hold, at, expected: Int
    let moves: [[Int]]
}
func scrub() throws {
    let file = URL(fileURLWithPath:"scripts/slider-gestures.json")
    let groups = try JSONDecoder().decode([String:[SliderGesture]].self, from: Data(contentsOf:file))
    for gesture in groups[colors ? "colors" : "brightness"]! {
        let box = bounds(ids[gesture.row])
        let startX = box.minX + box.width * Double(gesture.at)/100
        func send(_ type: NSEvent.EventType, _ dx: Double = 0) {
            let pt = NSPoint(x:startX+dx, y:box.midY)
            let event = NSEvent.mouseEvent(with:type, location:view.convert(pt, to:nil), modifierFlags:[],
                timestamp:ProcessInfo.processInfo.systemUptime, windowNumber:window.windowNumber,
                context:nil, eventNumber:1, clickCount:1, pressure:1)!
            switch type {
            case .mouseMoved: sendPointerMove(event)
            case .leftMouseDown: view.mouseDown(with:event)
            case .leftMouseDragged: view.mouseDragged(with:event)
            default: view.mouseUp(with:event)
            }
        }
        until(gesture.start-45)
        send(.mouseMoved)
        until(gesture.start)
        send(.leftMouseDown)
        var last = 0, dx = 0
        for move in gesture.moves {
            let steps = max(1, Int(ceil(Double(abs(move[1]-dx))/12)))
            for j in 1...steps {
                let f = Double(j)/Double(steps)
                until(gesture.start+last+Int((Double(move[0]-last)*f).rounded()))
                send(.leftMouseDragged, Double(dx)+Double(move[1]-dx)*f)
            }
            last = move[0]
            dx = move[1]
        }
        until(gesture.start+gesture.hold)
        send(.leftMouseUp, Double(dx))
        until(gesture.start+gesture.hold+150)
        let i = gesture.row + (colors ? 1 : 0)
        let actual = view.runtime.value(of:"sliderValues")?.asList?[i].asInt
        print(name,gesture.start,actual == gesture.expected ? "PASS" : "FAIL",gesture.expected,actual ?? -1)
        if actual != gesture.expected { success = false }
    }
}
struct ConfirmGesture: Decodable {
    let start, lift: Int
    let moves: [[Double]]
}
func confirmSlide() throws {
    let file = URL(fileURLWithPath:"scripts/confirm-gestures.json")
    let gestures = try JSONDecoder().decode([ConfirmGesture].self, from: Data(contentsOf:file))
    let travel = sendSlide ? 160.0 : 192.0
    for g in gestures {
        until(g.start - 55)
        let start = bounds(ids[0])
        func send(_ type: NSEvent.EventType, _ fraction: Double) {
            let pt = NSPoint(x:start.midX + travel*fraction, y:start.midY)
            let event = NSEvent.mouseEvent(with:type, location:view.convert(pt,to:nil), modifierFlags:[],
                timestamp:ProcessInfo.processInfo.systemUptime, windowNumber:window.windowNumber,
                context:nil, eventNumber:1, clickCount:1, pressure:1)!
            switch type {
            case .mouseMoved: sendPointerMove(event)
            case .leftMouseDown: view.mouseDown(with:event)
            case .leftMouseDragged: view.mouseDragged(with:event)
            default: view.mouseUp(with:event)
            }
        }
        send(.mouseMoved,0)
        until(g.start)
        send(.leftMouseDown,0)
        var last = 0.0, dx = 0.0
        for move in g.moves {
            let steps = dx == move[1] ? 1 : Int(((move[0]-last)/20).rounded())
            for j in 1...steps {
                let f = Double(j)/Double(steps)
                until(g.start + Int((last+(move[0]-last)*f).rounded()))
                send(.leftMouseDragged,dx+(move[1]-dx)*f)
            }
            last = move[0]
            dx = move[1]
        }
        until(g.start + g.lift)
        send(.leftMouseUp,dx)
    }
    for (ms, expected) in [(3470,sendSlide ? "pending" : "success"),(4700,"success"),(7970,"idle")] {
        until(ms)
        let stopState = view.runtime.value(of:"slideArrived")?.isTruthy == true ? "success" : "idle"
        let phase = sendSlide ? view.runtime.value(of:"sendPhase")?.text : stopState
        let p = view.runtime.value(of:sendSlide ? "sendX" : "slideProg")?.asDouble ?? -1
        let distance = sendSlide ? p/160 : p
        let ok = phase == expected && abs(distance - (expected == "idle" ? 0 : 1)) < 0.005
        print(name,ms,ok ? "PASS" : "FAIL",phase ?? "unknown",distance)
        if !ok { success = false }
    }
}
func recordToastPromise() throws -> Bool {
    var trace = [[Any]]()
    func elapsed() -> Double { (ProcessInfo.processInfo.systemUptime-origin)*1000 }
    func advance(_ ms: Int) {
        while elapsed() < Double(ms) {
            let kinds = view.runtime.value(of:"typeKinds")?.asList ?? []
            var cards = [[Any]]()
            for i in 0..<min(3,kinds.count) {
                guard let card = view.element(id:"type-card-\(i)") else { continue }
                let r = view.rect(of:card)
                cards.append([r.midX,r.midY,r.width,r.height,kinds[i].asDouble ?? -1])
            }
            trace.append([elapsed(),cards])
            wait(min(0.012,(Double(ms)-elapsed())/1000))
        }
    }
    func click(_ id:String, at ms:Int) -> Bool {
        advance(ms-105)
        guard let item = view.element(id:id) else { return false }
        let rect = view.rect(of:item)
        let at = NSPoint(x:rect.midX,y:rect.midY)
        func event(_ type:NSEvent.EventType, _ point:NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with:type,location:view.convert(point,to:nil),modifierFlags:[],
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,
                context:nil,eventNumber:1,clickCount:1,pressure:1)!
        }
        view.mouseMoved(with:event(.mouseMoved,at))
        advance(ms-48)
        view.mouseDown(with:event(.leftMouseDown,at))
        advance(ms)
        view.mouseUp(with:event(.leftMouseUp,at))
        view.mouseMoved(with:event(.mouseMoved,NSPoint(x:720,y:230)))
        return true
    }
    func kind() -> Double? { view.runtime.value(of:"typeKinds")?.asList?.first?.asDouble }
    func failed(_ stage: String) throws -> Bool {
        print("Upload check failed", stage, "at", Int(elapsed()), "ms")
        for key in ["typeIDs","typeKinds","typeLives","typeAge","typeSeats","typeFocused"] {
            print(key, String(describing: view.runtime.value(of:key)))
        }
        try JSONSerialization.data(withJSONObject:trace).write(to:target.deletingPathExtension().appendingPathExtension("failed.json"))
        return false
    }
    guard click(ids[0],at:750) else { return try failed("click") }
    advance(3160)
    guard kind() == 5, click(ids[0],at:3600) else { return try failed("first result") }
    advance(6100)
    guard kind() == 6, click("type-retry-0",at:6600) else { return try failed("retry") }
    advance(9370)
    try JSONSerialization.data(withJSONObject:trace).write(to:folder.appendingPathComponent("\(args[3])-\(name)-trace.json"))
    return kind() == 5 && view.element(id:"type-retry-0") == nil
}

func recordToast() throws -> Bool {
    let card = example == "basic" ? "stage-toast-pile-0" : example == "types" ? "type-card-0" : "message-card-0"
    let gestures = try JSONDecoder().decode([String:[[Int]]].self, from:
        Data(contentsOf: URL(fileURLWithPath:"scripts/toast-gestures.json")))[example]!
    var trace = [[Any]]()
    func elapsed() -> Double { (ProcessInfo.processInfo.systemUptime-origin)*1000 }
    func advance(_ ms: Int) {
        while elapsed() < Double(ms) {
            let box: Any = view.element(id:card).map { item -> [CGFloat] in
                let r = view.rect(of:item)
                return [r.midX,r.midY,r.width,r.height]
            } as Any? ?? NSNull()
            trace.append([elapsed(),box])
            wait(min(0.012,(Double(ms)-elapsed())/1000))
        }
    }
    advance(350)
    guard view.automationTap(view.element(id:ids[0])!) else { return false }
    advance(1310)
    let r = bounds(card)
    func send(_ type:NSEvent.EventType,_ dx:Double = 0,_ dy:Double = 0) {
        let p = NSPoint(x:r.minX+10,y:r.midY+dy)
        let event = NSEvent.mouseEvent(with:type,location:view.convert(NSPoint(x:p.x+dx,y:p.y),to:nil),
            modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,
            context:nil,eventNumber:1,clickCount:1,pressure:1)!
        switch type {
        case .mouseMoved: view.mouseMoved(with:event)
        case .leftMouseDown: view.mouseDown(with:event)
        case .leftMouseDragged: view.mouseDragged(with:event)
        default: view.mouseUp(with:event)
        }
    }
    for g in gestures {
        advance(g[0]-80); send(.mouseMoved)
        advance(g[0]); send(.leftMouseDown)
        for j in 1...12 {
            advance(g[0]+20*j)
            send(.leftMouseDragged,Double(g[1]*j)/12,Double(g[2]*j)/12)
        }
        advance(g[0]+480); send(.leftMouseUp,Double(g[1]),Double(g[2]))
    }
    advance(3630)
    try JSONSerialization.data(withJSONObject:trace).write(to:folder.appendingPathComponent("\(args[3])-\(name)-trace.json"))
    return view.element(id:card) == nil
}
var success = true
if toast {
    success = try example == "promise" ? recordToastPromise() : recordToast()
} else if dialog {
    func center(_ r:NSRect) -> NSPoint { NSPoint(x:r.midX,y:r.midY) }
    func send(_ type:NSEvent.EventType,_ p:NSPoint,_ ms:Int) {
        until(ms)
        let event = NSEvent.mouseEvent(with:type,location:view.convert(p,to:nil),modifierFlags:[],
            timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,
            context:nil,eventNumber:1,clickCount:1,pressure:1)!
        switch type {
        case .mouseMoved: view.mouseMoved(with:event)
        case .leftMouseDown: view.mouseDown(with:event)
        case .leftMouseDragged: view.mouseDragged(with:event)
        default: view.mouseUp(with:event)
        }
    }
    func sample() -> [[String:Double]] {
        ids.dropFirst().map { id in
            let b = bounds(id)
            return ["x":b.midX,"y":b.midY,"width":b.width,"height":b.height]
        }
    }
    let p = center(bounds(ids[0]))
    send(.mouseMoved,p,400); send(.leftMouseDown,p,600); send(.leftMouseUp,p,740)
    until(1500)
    let pane = bounds("dialog-pane")
    let cancel = center(bounds(ids[1])), action = center(bounds(ids[2]))
    let away = NSPoint(x:pane.minX+32, y:pane.minY+34)
    var results: [String:Any] = ["rest":sample(), "pane":["x":pane.minX,"y":pane.minY,"width":pane.width,"height":pane.height]]
    send(.mouseMoved,cancel,1690); send(.leftMouseDown,cancel,1960)
    until(2035); results["mid"] = sample()
    until(2260); results["pressed"] = sample()
    send(.leftMouseDragged,away,2320); send(.leftMouseUp,away,2460)
    until(2820); results["returned"] = sample()
    if example == "alert" {
        let box = center(bounds("stage-alert-checkbox"))
        send(.mouseMoved,box,2825); send(.leftMouseDown,box,2840); send(.leftMouseUp,box,2870)
    }
    send(.mouseMoved,action,3080); send(.leftMouseDown,action,3380)
    until(3710); results["final"] = sample()
    send(.leftMouseUp,action,3760)
    until(4270)
    success = view.runtime.value(of:"dialogOpen")?.isTruthy == false
    if example == "alert" { success = success && view.runtime.value(of:"alertSuppressed")?.isTruthy == true }
    if example == "stack" { success = success && view.runtime.value(of:"draftOutcome")?.text == "Closed without saving" }
    if example == "inline" { success = success && view.runtime.value(of:"albumLinkCopied")?.isTruthy == true }
    results["success"] = success
    try JSONSerialization.data(withJSONObject:results).write(to:URL(fileURLWithPath:target.deletingPathExtension().path+"-pane.json"))
    print(name,success ? "PASS" : "FAIL",pane)
} else if button {
    let data = try Data(contentsOf: URL(fileURLWithPath:"scripts/button-gestures.json"))
    let tracks = try JSONSerialization.jsonObject(with:data) as! [String:[[Any]]]
    let boxes = ids.map(bounds)
    var point = NSPoint.zero
    var held = false
    let originY = view.runtime.value(of: "mainScrollY")?.asDouble ?? 0
    var samples: [[String:Double]] = []
    let trace = ["pull","scrim","edge"].contains(example)
    var frames = [[Any]](), events = [[Any]]()
    func elapsed() -> Double { (ProcessInfo.processInfo.systemUptime-origin)*1000 }
    func advance(_ ms:Int) {
        guard trace else { until(ms); return }
        while elapsed() < Double(ms) {
            var row: [Any] = [elapsed()]
            for id in ids {
                let r = bounds(id)
                row.append([r.midX,r.midY,r.width,r.height])
            }
            frames.append(row)
            wait(min(0.007,(Double(ms)-elapsed())/1000))
        }
    }
    for item in tracks[example]! {
        advance(item[0] as! Int)
        let action = item[1] as! String
        if action == "scroll" {
            controller.scrollMain(toOffset: originY + (item[2] as! Double))
            continue
        }
        if action == "sample" {
            let i = item[2] as! Int
            let offset = (view.runtime.value(of: "mainScrollY")?.asDouble ?? 0) - originY
            let box = bounds(ids[i])
            guard abs(offset-(item[3] as! Double)) < 0.5 else { print("Unexpected scroll",offset); exit(4) }
            samples.append(["ms":item[0] as! Double, "index":Double(i),"offset":offset,
                            "x":box.midX-boxes[i].midX, "pull":box.midY+offset-boxes[i].midY,"height":box.height])
            continue
        }
        if action == "move" {
            let box = boxes[item[2] as! Int]
            point.x = box.midX + (item.count > 3 ? item[3] as! Double : 0)
            point.y = box.midY + (item.count > 4 ? item[4] as! Double : 0)
        } else if action == "out" { point = NSPoint(x:341,y:350) }
        let type: NSEvent.EventType = action == "down" ? .leftMouseDown : action == "up" ? .leftMouseUp : held ? .leftMouseDragged : .mouseMoved
        let event = NSEvent.mouseEvent(with:type,location:view.convert(point,to:nil),modifierFlags:[],
            timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,
            context:nil,eventNumber:1,clickCount:1,pressure:1)!
        if trace { events.append([elapsed(),"pointer"+action,point.x,point.y]) }
        switch type {
        case .leftMouseDown:
            held = true
            view.mouseDown(with:event)
            let key = "propsHeld"
            if view.runtime.value(of:key)?.isTruthy != true { success = false }
        case .leftMouseUp: held = false; view.mouseUp(with:event)
        case .leftMouseDragged: view.mouseDragged(with:event)
        default: view.mouseMoved(with:event)
        }
    }
    if !samples.isEmpty {
        let file = target.deletingPathExtension().path + (example == "relay" ? "-relay.json" : "-scroll.json")
        try JSONEncoder().encode(samples).write(to: URL(fileURLWithPath: file))
    }
    advance(4440)
    if trace {
        let file = target.deletingPathExtension().path + "-bounds.json"
        try JSONSerialization.data(withJSONObject:["frames":frames,"events":events]).write(to:URL(fileURLWithPath:file))
    }
    print(name, success ? "PASS" : "FAIL")
} else if group {
    let data = try Data(contentsOf: URL(fileURLWithPath:"scripts/group-gestures.json"))
    let tracks = try JSONSerialization.jsonObject(with:data) as! [String:[[Any]]]
    let controls = example == "basic" ? ["back","archive","report","snooze","more"].map{"stage-bg-"+$0}
        : example == "vertical" ? ["map-zoom-in","map-zoom-out","map-location"]
        : ["0-0","0-1","1-1","2-0","2-1","2-2","3-0","3-1","3-2","4-0","4-1","4-2"].map{"split-item-"+$0}
    let stable = controls.map(bounds)
    var point = NSPoint(x:390,y:350)
    var trace = [[Any]]()
    var zoom = Set<Int>()
    var opened = false
    func sample() {
        let time = (ProcessInfo.processInfo.systemUptime-origin)*1000
        let level = view.runtime.value(of:"mapZoom")!.asInt!
        zoom.insert(level)
        let menu = view.runtime.value(of:"menuOpen")!.isTruthy
        opened = opened || menu
        let boxes = controls.map { id -> [Double] in
            let box = bounds(id)
            return [box.midX,box.midY,box.width,box.height]
        }
        trace.append([time,boxes,level,menu,view.runtime.value(of:"menuProg")!.asDouble!,
                      view.runtime.value(of:"bgLastAction")!.text,view.runtime.value(of:"btnPropsPressedIdx")!.asInt!])
    }
    func advance(_ ms:Int) {
        while ProcessInfo.processInfo.systemUptime+0.012 < origin+Double(ms)/1000 {
            sample()
            wait(0.012)
        }
        until(ms)
    }
    for item in tracks[example]! {
        advance(item[0] as! Int)
        let action = item[1] as! String
        if action == "point" || action == "menu" {
            let rect = action == "menu" ? bounds("stage-menu-group-Add label") : stable[item[2] as! Int]
            point = NSPoint(x:rect.midX,y:rect.midY)
        } else if action == "out" { point = NSPoint(x:390,y:350) }
        let type: NSEvent.EventType = action == "down" ? .leftMouseDown : action == "up" ? .leftMouseUp : .mouseMoved
        let event = NSEvent.mouseEvent(with:type,location:view.convert(point,to:nil),modifierFlags:[],
            timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,
            context:nil,eventNumber:1,clickCount:1,pressure:1)!
        switch type {
        case .leftMouseDown: view.mouseDown(with:event)
        case .leftMouseUp: view.mouseUp(with:event)
        default: view.mouseMoved(with:event)
        }
    }
    advance(Int(Double(duration)!*1000)-280)
    try JSONSerialization.data(withJSONObject:trace).write(to:target.deletingPathExtension().appendingPathExtension("trace.json"))
    if example == "basic" {
        success = opened && view.runtime.value(of:"menuOpen")?.isTruthy == false && view.runtime.value(of:"bgLastAction")?.text == "Add label"
    } else if example == "vertical" { success = zoom == Set(1...5) }
    print(name, success ? "PASS" : "FAIL", zoom, trace.last!)
} else if reel {
    let data = try Data(contentsOf: URL(fileURLWithPath:"scripts/reel-gestures.json"))
    let gestures = try JSONSerialization.jsonObject(with:data) as! [[Any]]
    // Play the pointer samples actually delivered by Chrome. Its event loop
    // can coalesce a move, changing the 60 ms velocity and the landing row.
    let logURL = folder.appendingPathComponent("retina-"+name+"-pointer.json")
    let delivered = FileManager.default.fileExists(atPath: logURL.path)
        ? try JSONSerialization.jsonObject(with: Data(contentsOf: logURL)) as! [[Any]] : []
    var trace = [[Any]]()
    var pointer = [[Any]]()
    func sample() {
        let time = (ProcessInfo.processInfo.systemUptime-origin)*1000
        let positions = view.runtime.value(of:"reelPositions")!.asList!.map { $0.asDouble! }
        let modes = view.runtime.value(of:"reelModes")!.asList!.map { $0.text }
        trace.append([time,positions,view.runtime.value(of:"reelSummary")!.text,modes])
    }
    func advance(_ ms: Int) {
        while ProcessInfo.processInfo.systemUptime + 0.012 < origin + Double(ms)/1000 {
            sample()
            wait(0.012)
        }
        until(ms)
    }
    until(300)
    view.handle("openSlug", [.string("date-reel")])
    controller.settle()
    controller.scrollMain(toOffset: bounds(ids[0]).midY - 414)
    try saveBounds()
    for gesture in gestures {
        let ms = gesture[0] as! Int, index = gesture[1] as! Int
        let offset = gesture[2] as! Double, hold = gesture[3] as! Int
        let moves = gesture[4] as! [[Int]]
        advance(ms-85)
        let box = bounds(ids[index])
        func send(_ type:NSEvent.EventType, _ dy:Double = 0, outside:Bool = false) {
            let point = outside ? NSPoint(x:390,y:265) : NSPoint(x:box.midX,y:box.midY+offset+dy)
            let event = NSEvent.mouseEvent(with:type,location:view.convert(point,to:nil),modifierFlags:[],
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,
                context:nil,eventNumber:1,clickCount:1,pressure:1)!
            switch type {
            case .mouseMoved: view.mouseMoved(with:event)
            case .leftMouseDown: view.mouseDown(with:event)
            case .leftMouseDragged: view.mouseDragged(with:event)
            default: view.mouseUp(with:event)
            }
            if type != .mouseMoved {
                let times = view.runtime.value(of:"reelSamples")?.asList?.map {
                    (($0.asList?[0].asDouble ?? origin) - origin) * 1000
                } ?? []
                pointer.append([(event.timestamp - origin)*1000, index, dy, times,
                                view.runtime.value(of:"reelVelocities")!.asList!.map{$0.asDouble!},
                                view.runtime.value(of:"reelTargets")!.asList!.map{$0.asDouble!}])
            }
        }
        send(.mouseMoved)
        if delivered.isEmpty {
            advance(ms)
            send(.leftMouseDown)
            for move in moves {
                advance(ms+move[0])
                send(.leftMouseDragged, Double(move[1]))
            }
            advance(ms+hold)
            send(.leftMouseUp,Double(moves.last?.last ?? 0))
        } else {
            let events = delivered.filter { row in
                let t = (row[0] as! Double)+300
                return t >= Double(ms-40) && t < Double(ms+hold+85)
            }
            guard let first = events.first, first[1] as? String == "pointerdown",
                  events.last?[1] as? String == "pointerup" else { print("Incomplete gesture", ms); exit(5) }
            for row in events {
                let t = (row[0] as! Double)+300
                let kind = row[1] as! String
                let dy = (row[3] as! Double)-(first[3] as! Double)
                advance(Int(t.rounded()))
                send(kind == "pointerdown" ? .leftMouseDown : kind == "pointermove" ? .leftMouseDragged : .leftMouseUp,dy)
            }
        }
        advance(ms+hold+100)
        send(.mouseMoved,outside:true)
    }
    advance(15540)
    let log = try JSONSerialization.data(withJSONObject:trace)
    try log.write(to:target.deletingPathExtension().appendingPathExtension("trace.json"))
    try JSONSerialization.data(withJSONObject:pointer).write(to:target.deletingPathExtension().appendingPathExtension("pointer.json"))
    print(trace.last!)
    success = view.runtime.value(of:"reelModes")!.asList!.allSatisfy{$0.text == "rest"}
        && view.runtime.value(of:"reelSummary")!.text.contains("Monday")
} else if badge || card {
    var log = [[Double]]()
    let index = ["badge-colors":0,"badge-palette":3,"badge-product":9,"badge-dock":10,"badge-tint":11,"badge-inline":12][scene]
    func sample() {
        let time = ProcessInfo.processInfo.systemUptime-origin
        if let i = index {
            log.append([time,view.runtime.value(of:"badgeSamplePhase")!.asList![i].asDouble!,
                        view.runtime.value(of:"badgeSampleRate")!.asList![i].asDouble!])
        } else if badge {
            log.append([time,view.runtime.value(of:"badgePhase")!.asDouble!,view.runtime.value(of:"badgeRate")!.asDouble!])
        } else {
            log.append([time,view.runtime.value(of:"cardPhase")!.asDouble!])
        }
    }
    func hover(_ over: Bool) {
        let box = bounds(ids[0])
        let outside = scene == "card-widgets" ? bounds("side-button") : .zero
        let pt = over ? NSPoint(x:box.midX,y:box.midY) : scene == "card-widgets"
            ? NSPoint(x:outside.midX,y:outside.midY) : NSPoint(x:261,y:265)
        let move = NSEvent.mouseEvent(with:.mouseMoved,location:view.convert(pt,to:nil),
            modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,
            context:nil,eventNumber:1,clickCount:0,pressure:0)!
        sendPointerMove(move)
    }
    let moves = scene == "badge-basic" ? [850:true,2750:false,3870:true,4880:false] : [650:true,2140:false]
    if badge { hover(false) }
    for ms in stride(from:0,to:Int(Double(duration)! * 1000)-100,by:10) {
        until(ms)
        if badge, let over = moves[ms] { hover(over) }
        if scene == "card-widgets", [200, 900, 1600].contains(ms) {
            // This wallpaper is static. Move between the sidebar and the
            // widget to get new window samples even with an idle display link.
            hover(ms == 900)
            window.display()
        }
        if ms % 50 == 0 { sample() }
    }
    if badge {
        let peak = log.map { $0[2] }.max()!
        success = peak > 3 && log.last![2] < 1.5
    } else if scene == "card-basic" {
        success = log.last![1]-log.first![1] > 7
    }
    print(scene,success ? "PASS" : "FAIL", log.first!,log.last!)
    try JSONEncoder().encode(log).write(to:target.deletingPathExtension().appendingPathExtension("motion.json"))
} else if accordion {
    let data = try Data(contentsOf: URL(fileURLWithPath:"scripts/accordion-gestures.json"))
    let examples = try JSONSerialization.jsonObject(with: data) as! [String:[[Any]]]
    for example in examples[tiles ? "tiles" : "basic"]! {
        let ms = example[0] as! Int, key = example[1] as! String, expected = example[2] as! Int
        until(ms - 60)
        let b = bounds((tiles ? "stage-tile-" : "stage-acc-") + key)
        func send(_ type: NSEvent.EventType, outside: Bool = false) {
            let pt = outside ? NSPoint(x:406,y:320) : NSPoint(x:b.midX,y:b.midY)
            let event = NSEvent.mouseEvent(with:type, location:view.convert(pt,to:nil), modifierFlags:[],
                timestamp:ProcessInfo.processInfo.systemUptime, windowNumber:window.windowNumber,
                context:nil, eventNumber:1, clickCount:1, pressure:1)!
            if type == .mouseMoved { view.mouseMoved(with:event) }
            else if type == .leftMouseDown { view.mouseDown(with:event) }
            else { view.mouseUp(with:event) }
        }
        send(.mouseMoved)
        until(ms); send(.leftMouseDown)
        until(ms+100); send(.leftMouseUp)
        until(ms+165)
        let index = view.runtime.value(of:tiles ? "tileOpenIdx" : "accOpenIdx")?.asInt
        print(ms, key, b, index == expected ? "PASS" : "FAIL")
        if index != expected { success = false }
        send(.mouseMoved,outside:true)
    }
} else if actions || fields {
    func click(_ id: String, at ms: Int, action: Bool = false) {
        func send(_ type: NSEvent.EventType, _ outside: Bool = false) {
            let b = outside ? .zero : bounds(id)
            let pt = outside ? NSPoint(x:396,y:320) : NSPoint(x:b.midX,y:b.midY)
            let event = NSEvent.mouseEvent(with: type, location:view.convert(pt,to:nil), modifierFlags:[],
                timestamp:ProcessInfo.processInfo.systemUptime, windowNumber:window.windowNumber,
                context:nil, eventNumber:1, clickCount:1, pressure:1)!
            if action && id == ids[0] && type != .mouseMoved {
                let delivered = (event.timestamp-origin)*1000
                actionInput.append(["type":type == .leftMouseDown ? "pointerdown" : "pointerup",
                                    "ms":delivered,"eventMS":delivered])
            }
            if type == .mouseMoved { view.mouseMoved(with:event) }
            else if type == .leftMouseDown { view.mouseDown(with:event) }
            else {
                view.mouseUp(with:event)
                if action && id == ids[0] && actions && !retry && !options {
                    let model = view.runtime
                    let pending = payment ? model.value(of:"sweepBusy")?.isTruthy == true :
                        model.value(of:"actionPhase")?.asDouble == 1
                    actionInput.append(["type":pending ? "pending" : "released",
                                        "ms":(ProcessInfo.processInfo.systemUptime-origin)*1000])
                }
            }
        }
        until(ms - (action ? 165 : 150)); send(.mouseMoved)
        until(ms); send(.leftMouseDown)
        until(ms + (action ? 160 : 145)); send(.leftMouseUp)
        until(ms + (action ? 510 : 450)); send(.mouseMoved,true)
    }
    func fill(_ value: String) {
        precondition(view.focusField(id: ids[0]))
        guard let editor = window.firstResponder as? NSTextView else { fatalError("Expected field editor") }
        editor.selectAll(nil)
        editor.insertText(value, replacementRange: editor.selectedRange())
    }
    func key(_ code: UInt16, _ text: String) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
        window.sendEvent(event)
    }
    if options {
        let dark = name.hasSuffix("-dark")
        click(dark ? "sweep-direction-center" : "sweep-direction-left",at:720,action:true)
        click(dark ? "sweep-set-Candy" : "sweep-set-Sunset",at:1330,action:true)
        click("sweep-play",at:2070,action:true)
        until(4830)
        success = view.runtime.value(of:"sweepTurned")?.isTruthy == true &&
            view.runtime.value(of:"sweepChoice")?.asDouble == (dark ? 4 : 2) &&
            view.runtime.value(of:"wavePreset")?.asDouble == (dark ? 4 : 3)
        print("Sweep options",success)
        // Give ScreenCaptureKit a final changed frame even when the preview has settled.
        until(8340)
        let target = bounds("sweep-direction-top")
        view.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved,
            location: view.convert(NSPoint(x:target.midX,y:target.midY),to:nil), modifierFlags:[],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber:window.windowNumber,
            context:nil, eventNumber:1, clickCount:0, pressure:0)!)
    } else if actions && scene.hasSuffix("-pull") {
        let data = try Data(contentsOf: URL(fileURLWithPath: "scripts/action-pull.json"))
        let events = try JSONSerialization.jsonObject(with: data) as! [[Any]]
        let box = bounds(ids[0])
        var held = false
        var trace = [[Double]]()
        func sample() {
            let now = (ProcessInfo.processInfo.systemUptime - origin)*1000
            let state = view.runtime.value(of: payment ? "sweepBusy" : "actionPhase")?.isTruthy ?? false
            let paid = payment && view.runtime.value(of: "sweepPaid")?.isTruthy == true
            success = success && !state && !paid
            let b = bounds(ids[0])
            // view.rect already includes the uniform scale and both axes of the pull.
            trace.append([now,b.midX,b.midY,b.width,b.height])
        }
        for e in events {
            let time = e[0] as! Int
            while (ProcessInfo.processInfo.systemUptime-origin)*1000 < Double(time)-8 {
                sample()
                wait(1.0/120)
            }
            until(time)
            let kind = e[1] as! String
            let pt = NSPoint(x:box.midX+CGFloat(e[2] as! Int), y:box.midY+CGFloat(e[3] as! Int))
            let type: NSEvent.EventType = kind == "down" ? .leftMouseDown : kind == "up" ? .leftMouseUp :
                held ? .leftMouseDragged : .mouseMoved
            let event = NSEvent.mouseEvent(with: type, location:view.convert(pt,to:nil), modifierFlags:[],
                timestamp:ProcessInfo.processInfo.systemUptime, windowNumber:window.windowNumber,
                context:nil, eventNumber:1, clickCount:1, pressure:1)!
            switch type {
            case .leftMouseDown: held = true; view.mouseDown(with:event)
            case .leftMouseUp: held = false; view.mouseUp(with:event)
            case .leftMouseDragged: view.mouseDragged(with:event)
            default: view.mouseMoved(with:event)
            }
            sample()
        }
        try JSONEncoder().encode(trace).write(to:target.deletingPathExtension().appendingPathExtension("trace.json"))
        print("Cancelled drags",success)
    } else if actions {
        click(ids[0],at:720,action:true)
        if retry {
            click(ids[1],at:2480,action:true)
            until(3850)
            print("After failure",view.runtime.value(of:"examplePhase")!)
            success = view.runtime.value(of:"examplePhase")?.asList?.map(\.asDouble) == [2,3]
            click(ids[1],at:5400,action:true)
            until(7320)
            print("After retry",view.runtime.value(of:"examplePhase")!)
            success = success && view.runtime.value(of:"examplePhase")?.asList?.map(\.asDouble) == [0,3]
        } else {
            until(3230)
            print("After landing",view.runtime.value(of: payment ? "sweepPaid" : "actionPhase")!)
            success = payment ? view.runtime.value(of:"sweepPaid")?.isTruthy == true
                              : view.runtime.value(of:"actionPhase")?.asDouble == 2
            click(payment ? "stage-sweep-reset" : "stage-action-reset",at:7050,action:true)
            until(8000)
            print("After reset",view.runtime.value(of: payment ? "sweepPaid" : "actionPhase")!)
            success = success && (payment ? view.runtime.value(of:"sweepPaid")?.isTruthy == false
                                          : view.runtime.value(of:"actionPhase")?.asDouble == 0)
        }
    } else if input {
        click(ids[1],at:700)
        until(1420); fill("hollis")
        click(ids[1],at:2050)
        until(4840); fill("hollis@example.com")
        click(ids[1],at:5500)
        until(6900); fill("hollis@example.co")
    } else if name.hasPrefix("search-flow") {
        until(500); fill("nawawi")
        until(1300); key(36,"\r")
        var trace: [[String:Double]] = []
        for ms in stride(from: 3200, through: 7700, by: 10) {
            until(ms)
            if ms == 7300 { fill("xyz") }
            let age = view.runtime.value(of:"searchFlowAge")?.asDouble ?? 0
            trace.append(["ms":(ProcessInfo.processInfo.systemUptime-origin)*1000,
                          "width":bounds(ids[0]).width,"age":age])
        }
        let peak = trace.map { $0["age"]! }.max() ?? 0
        print("Opened",view.runtime.value(of:"searchOpened")!, "flow",peak,
              "room",trace.map { $0["width"]! }.min() ?? 0)
        try JSONEncoder().encode(trace).write(to: target.deletingPathExtension().appendingPathExtension("trace.json"))
        success = success && view.runtime.value(of:"searchOpened") == .string("Nawawi forty hadith.pdf")
            && peak > 3.5 && trace.last?["age"] == 0
            && trace.first?["width"] == 388 && trace.first(where: { $0["ms"]! >= 4150 })?["width"] == 170
        until(7930); key(53,"\u{1b}")
    } else {
        until(500); precondition(view.focusField(id:ids[0]))
        until(3400); fill("n")
        until(4810); key(48,"\t")
        until(5940); print("Completion",view.runtime.value(of:"searchQuery")!)
        key(36,"\r")
        until(7020); fill("xyz")
        until(7930); key(53,"\u{1b}")
        print("Search",view.runtime.value(of:"searchOpened")!,view.runtime.value(of:"searchQuery")!)
    }
} else if confirm {
    try confirmSlide()
} else if slider {
    try scrub()
} else if scene == "tabs-hold" {
    gesture(3, time:650, hold:460, expected:1, cancel:true)
    gesture(0, time:2200, hold:520, expected:0)
    gesture(3, time:4250, hold:960, expected:1, drag:true)
} else if tabs {
    let last = ids.count-1
    gesture(last, time:650, hold:75, expected:last)
    gesture(0, time:940, hold:75, expected:0)
    gesture(last, time:2150, hold:460, expected:0, cancel:true)
    gesture(last, time:3350, hold:420, expected:last)
    gesture(last, time:4670, hold:960, expected:1, drag:true)
} else if colors {
    for i in 0..<4 { press(i, at: 650 + 850*i, hold: 210, expect: false) }
} else if isSwitch {
    press(0, at: 650, hold: 210, offset: 11, expect: false)
    press(0, at: 1750, hold: 870, offset: -11, moves: (0..<22).map { (220 + $0*21, Double($0+1)) }, expect: true)
    press(0, at: 3350, hold: 215, offset: 11, moves: [(175,-2),(193,-6),(209,-9)], expect: false)
    press(0, at: 4500, hold: 80, label: true, expect: true)
} else {
    press(0, at: 650, hold: 210, expect: false)
    press(1, at: 1750, hold: 300, expect: true)
    press(0, at: 2970, hold: 80, label: true, expect: true)
}
while capture.isRunning {
    if ProcessInfo.processInfo.systemUptime - origin > Double(duration)! + 15 {
        capture.terminate()
        print("ScreenCaptureKit did not finish", name)
        exit(6)
    }
    wait(0.1)
}
if let timer = waveTimer {
    timer.invalidate()
    let stem = target.deletingPathExtension().lastPathComponent
    try JSONEncoder().encode(waveTrace).write(to: folder.appendingPathComponent(stem + "-wave.json"))
    try JSONSerialization.data(withJSONObject:actionInput).write(to:folder.appendingPathComponent(stem + "-input.json"))
    if success {
        let shown = waveTrace.filter { $0["visible"] == 1 }
        guard let first = shown.first?["ms"], let last = shown.last?["ms"] else { exit(7) }
        print("Wave canvas in ms", first, last)
    }
}
ProcessInfo.processInfo.endActivity(recordingActivity)
exit(success ? capture.terminationStatus : 5)

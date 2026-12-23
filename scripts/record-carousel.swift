// Run the native view and the React reference through the same gesture plan.
import AppKit
import LoomGlass
import LoomGlassGallery
@_spi(LoomTools) import LoomCore
@_spi(LoomTools) import LoomUI

let args = CommandLine.arguments
guard args.count >= 4, ["carousel-vertical","carousel-basic","carousel-vertical-dark","carousel-basic-dark"].contains(args[1]) else {
    print("Usage: record-carousel <demo> <directory> <prefix> [--measure]")
    exit(1)
}
let name = args[1]
let vertical = name.contains("vertical")
let measure = args.contains("--measure")
let prefix = vertical ? "stage-carousel" : "row-carousel"
let folder = URL(fileURLWithPath: args[2], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let base = folder.appendingPathComponent(args[3] + "-" + name)
let movie = base.appendingPathExtension("mp4")
let plan = try JSONDecoder().decode([String:Int].self, from: Data(contentsOf: URL(fileURLWithPath: "scripts/carousel-gestures.json")))
_ = NSApplication.shared
let app = try LiquidGlassRuntimeController(dark: name.hasSuffix("-dark"),initialSlug: measure ? "carousel" : "button",attachOffscreenWindow: true)
let view = app.view
let window = view.window!
func wait(_ seconds: Double) {
    if seconds > 0 { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
}
func bounds(_ suffix: String) -> NSRect {
    guard let item = view.element(id: prefix + suffix) else { print("Missing",prefix+suffix); exit(3) }
    return view.rect(of: item)
}
func centre(_ rect: NSRect, _ amount: CGFloat = 0) -> CGPoint {
    CGPoint(x:rect.midX + (vertical ? 0 : amount),y:rect.midY + (vertical ? amount : 0))
}
func align() {
    app.scrollMain(toOffset: max(0, bounds("").midY - 460))
}
func phase() -> LoomRecord {
    guard case .record(let state) = view.runtime.value(of: "carousels")?.asList?[vertical ? 0 : 1] else {
        return LoomRecord()
    }
    return state
}
if measure {
    align()
    app.stepFrames(112)
    for item in ["","-viewport","-face-1","-play","-dot-1","-bar-1","-bar-2"] {
        print(prefix+item, bounds(item))
    }
    print("frames",view.runtime.value(of:"carouselColumnFrame")?.text ?? "?", view.runtime.value(of:"carouselRowFrame")?.text ?? "?",
          "scroll",view.runtime.value(of:"mainScrollY")?.text ?? "?")
    print("arrival",phase()["arrived"]?.text ?? "?", "age",phase()["age"]?.text ?? "?")
    guard let png = app.snapshotPNG(scale: 1) else { exit(4) }
    try png.write(to: base.appendingPathExtension("png"))
    exit(0)
}

guard !FileManager.default.fileExists(atPath: movie.path) else { print("Recording exists"); exit(2) }
window.setFrameOrigin(.zero)
window.orderFrontRegardless()
window.makeFirstResponder(view)
wait(0.45)
let capture = Process(), pipe = Pipe()
capture.executableURL = URL(fileURLWithPath: ".build/record-window")
capture.arguments = [String(window.windowNumber), movie.path, String(Double(plan["end"]!)/1000+0.3)]
capture.standardOutput = pipe
try capture.run()
let signal = String(decoding: pipe.fileHandleForReading.availableData, as: UTF8.self)
guard signal.contains("READY") else { print(signal); exit(5) }
let origin = ProcessInfo.processInfo.systemUptime
func elapsed() -> Double { (ProcessInfo.processInfo.systemUptime-origin)*1000 }
func until(_ time: Int) { wait((Double(time)-elapsed())/1000) }
func mouse(_ type: NSEvent.EventType, _ point: CGPoint) {
    let event = NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
        eventNumber: 1, clickCount: 1, pressure: 1)!
    switch type {
    case .mouseMoved: view.mouseMoved(with: event)
    case .leftMouseDown: view.mouseDown(with: event)
    case .leftMouseDragged: view.mouseDragged(with: event)
    case .leftMouseUp: view.mouseUp(with: event)
    default: break
    }
}
func click(_ at: Int, _ suffix: String, offset: CGFloat = 0) {
    until(at-120)
    let point = centre(bounds(suffix), offset)
    mouse(.mouseMoved, point)
    until(at)
    mouse(.leftMouseDown, point)
    until(at+80)
    mouse(.leftMouseUp, point)
}
func step(_ at: Int, previous: Bool) {
    if vertical {
        click(at, previous ? "-previous" : "-next")
        return
    }
    until(at-100)
    let page = phase()["page"]?.asInt ?? 1
    view.focus(view.element(id: prefix+"-dot-"+String(page))!, showingRing:true, preventScroll:true)
    until(at)
    let key = previous ? "\u{f702}" : "\u{f703}"
    let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: previous ? 123 : 124)!
    window.sendEvent(event)
}

until(plan["reveal"]!)
app.openSlug("carousel")
align()
let area = bounds("-viewport")
var events: [[Any]] = [], rows: [[String:Any]] = []
let axis: (CGRect) -> CGFloat = { vertical ? $0.midY : $0.midX }
let length: (CGRect) -> CGFloat = { vertical ? $0.height : $0.width }
func state(_ label: String) {
    let s = phase()
    let playing = s["playing"]?.isTruthy == true
    let row: [Any] = [label,elapsed(),s["page"]?.asInt ?? -1,playing,playing && s["hovered"]?.isTruthy == true]
    print(row)
    events.append(row)
}
func sample() {
    let s = phase()
    let stamp = elapsed()
    let center = axis(area)
    var place: [Any] = [], widths: [Double] = []
    for i in 0..<7 {
        if let face = view.element(id: prefix+"-face-"+String(i)) {
            place.append(Double(axis(view.rect(of:face))-center))
        } else {
            place.append(NSNull())
        }
        widths.append(Double(length(bounds("-bar-"+String(i)))))
    }
    let rise = s["rise"]?.asDouble ?? 1
    let playing = s["playing"]?.isTruthy == true
    let active = s["page"]?.asInt ?? 1
    let row: [String:Any] = [
        "ms":stamp, "deadline":(s["glideTimestamp"]?.asDouble ?? 0) * 1000 - origin * 1000,
        "selected":active, "place":place, "widths":widths, "mode":s["mode"]?.text ?? "",
        "x":s["x"]?.asDouble ?? 1, "opacity":min(1,max(0,(1-rise)/0.6)), "rise":rise*40,
        "out":s["bud"]?.asDouble ?? 0, "playing":playing, "paused":playing && s["hovered"]?.isTruthy == true,
        "progress":s["progress"]?.asDouble ?? 1
    ]
    rows.append(row)
}
sample()
let observer = DispatchSource.makeTimerSource(queue: .main)
observer.schedule(deadline: .now() + 1.0/120, repeating: 1.0/120)
observer.setEventHandler { sample() }
observer.resume()
until(1970)
state("initial")
click(plan["neighbor"]!, "-viewport",offset: vertical ? 222 : 286)
until(plan["drag"]!-250)
state("neighbor")
let start: CGFloat = vertical ? -38 : -44
mouse(.mouseMoved, centre(area,start))
until(plan["drag"]!)
mouse(.leftMouseDown, centre(area,start))
for i in 1...18 {
    until(plan["drag"]! + i*plan["dragDuration"]!/18)
    mouse(.leftMouseDragged, centre(area,start+CGFloat(plan["dragBy"]!*i)/18))
}
until(plan["drag"]! + plan["dragDuration"]! + plan["dragHold"]!)
mouse(.leftMouseUp, centre(area,start+CGFloat(plan["dragBy"]!)))
until(plan["dot"]!-250)
state("drag")
click(plan["dot"]!, "-dot-"+String(plan["dotIndex"]!))
until(plan["previous"]!-300)
state("indicator")
step(plan["previous"]!,previous: true)
until(plan["next"]!-300)
state("previous")
step(plan["next"]!,previous: false)
until(plan["play"]!-300)
state("next")
click(plan["play"]!, "-play")
let outside = CGPoint(x:20,y:20)
until(plan["exit"]!)
mouse(.mouseMoved,outside)
until(plan["hover"]!-90)
state("running")
until(plan["hover"]!)
mouse(.mouseMoved,centre(area))
until(plan["leave"]!-90)
state("hover")
until(plan["leave"]!)
mouse(.mouseMoved,outside)
until(plan["pause"]!-400)
state("rotated")
click(plan["pause"]!, "-play")
until(plan["end"]!)
state("paused")
observer.cancel()
let result: [String:Any] = [
    "area":["x":area.minX,"y":area.minY,"width":area.width,"height":area.height],
    "events":events,"rows":rows
]
try JSONSerialization.data(withJSONObject:result).write(to:base.appendingPathExtension("trace.json"))
while capture.isRunning { wait(0.04) }
window.orderOut(nil)
guard capture.terminationStatus == 0,
      events.compactMap({ $0[2] as? Int }) == [1,2,1,4,3,4,4,4,5,5],
      events[6][3] as? Bool == true, events[7][4] as? Bool == true, events[9][3] as? Bool == false else {
    print("Unexpected carousel interaction",name)
    exit(6)
}

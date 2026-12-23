// Link with the app's Release objects and run once per demo from the repository root.
import AppKit
import LoomGlass
import LoomGlassGallery
@_spi(LoomTools) import LoomUI

let args = CommandLine.arguments
let name = args.count > 1 ? args[1] : ""
let dark = name.hasSuffix("-dark")
let mode = dark ? String(name.dropLast(5)) : name
guard args.count == 4, ["popover", "select", "popover-key", "select-key"].contains(mode) else {
    print("Usage: record-popup <demo> <output-folder> <prefix>")
    exit(1)
}
let pop = mode.hasPrefix("popover")
let key = mode.hasSuffix("-key")
let trigger = pop ? "stage-popover-trigger" : "stage-select-trigger"
let state = pop ? "popOpen" : "selectOpen"
let output = URL(fileURLWithPath: args[2], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
let target = output.appendingPathComponent(args[3] + "-" + name + ".mp4")
guard !FileManager.default.fileExists(atPath: target.path) else {
    print("Recording already exists", target.path)
    exit(1)
}

_ = NSApplication.shared
let controller = try LiquidGlassRuntimeController(
    dark: dark, initialSlug: pop ? "popover" : "select", attachOffscreenWindow: true
)
let view = controller.view
guard let window = view.window else { exit(2) }
window.setFrameOrigin(.zero)
window.orderFrontRegardless()

func wait(_ seconds: Double) {
    RunLoop.current.run(until: Date().addingTimeInterval(seconds))
}
func bounds(_ id: String) -> NSRect {
    guard let element = view.element(id: id) else {
        print("Missing element", id)
        exit(3)
    }
    return view.rect(of: element)
}
var epoch = 0.0
func elapsed() -> Double { CACurrentMediaTime() - epoch }
func until(_ time: Double) {
    if elapsed() < time { wait(max(0, time - elapsed())) }
}
var events = [[String: Any]]()
func mark(_ action: String) {
    events.append(["name": action, "ms": elapsed() * 1000])
}
func tap(_ id: String, at t: Double, release: Double) {
    let rect = bounds(id)
    let point = id.hasSuffix("-dismiss") ? NSPoint(x: 494, y: 415) : NSPoint(x: rect.midX, y: rect.midY)
    func event(_ type: NSEvent.EventType) -> NSEvent {
        NSEvent.mouseEvent(
            with: type, location: view.convert(point, to: nil), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 1, clickCount: 1, pressure: 1
        )!
    }
    until(t)
    view.mouseMoved(with: event(.mouseMoved))
    view.mouseDown(with: event(.leftMouseDown))
    mark("down")
    until(release)
    view.mouseUp(with: event(.leftMouseUp))
    mark("up")
}
controller.scrollMain(toOffset: max(0, bounds(trigger).midY - (pop ? 460 : 474)))
wait(0.6)
let capture = Process(), pipe = Pipe()
capture.executableURL = URL(fileURLWithPath: ".build/record-window")
capture.arguments = [String(window.windowNumber), target.path, key ? "3.5" : "5.6"]
capture.standardOutput = pipe
try capture.run()
let marker = String(decoding: pipe.fileHandleForReading.availableData, as: UTF8.self)
guard marker.contains("READY") else { print(marker); exit(4) }
func press(_ code: UInt16) {
    let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
    window.sendEvent(event)
}
func report(_ phase: String) {
    print(mode, phase, "open", view.runtime.value(of: state)?.isTruthy ?? false,
          "focus", view.focused?.style.id ?? "-", "trigger", bounds(trigger))
}
// Keep the model clock with the movie. A late presentation and a slow
// spring are different failures even if a still comparison looks similar.
var path = [[String: Any]]()
func sample() {
    let stamp = elapsed() * 1000
    func scalar(_ name: String) -> Double { view.runtime.value(of: name)?.asDouble ?? 0 }
    var row: [String: Any] = [
        "ms": stamp, "deadline": (scalar("popupTimestamp") - epoch) * 1000, "frameMS": scalar("frameMS"), "open": view.runtime.value(of: state)?.isTruthy == true,
        "progress": scalar(pop ? "popProg" : "selectProg"), "list": scalar(pop ? "popAlpha" : "selectReveal")
    ]
    if case .record(let lamp) = view.runtime.value(of: "popupLamp") {
        for name in ["glow", "spread", "shine", "x", "y"] { row[name] = lamp[name]?.asDouble ?? 0 }
    }
    if pop {
        row["widthSpring"] = view.runtime.value(of: "popMorph")?.asList?[2].asDouble ?? 0
    } else {
        row["clock"] = scalar("selectClock")
    }
    path.append(row)
}
epoch = CACurrentMediaTime()
let timer = DispatchSource.makeTimerSource(queue: .main)
timer.schedule(deadline: .now(), repeating: 1.0/120)
timer.setEventHandler { sample() }
timer.resume()
if key {
    until(0.65)
    view.focus(view.element(id: trigger)!)
    press(pop ? 36 : 125)
    mark("open")
} else {
    tap(trigger, at: 0.65, release: 0.735)
}
until(key ? 1.51 : 1.55)
report("opened")
guard view.runtime.value(of: state)?.isTruthy == true else { exit(5) }
if key {
    until(1.61)
    press(pop ? 48 : 125)
    mark("move")
    until(2.01)
    report("second")
    press(pop ? 53 : 36)
    mark("commit")
} else {
    let id = pop ? "stage-reminder-tomorrow" : "stage-sel-express"
    print("row", bounds(id))
    tap(id, at: 1.695, release: 1.77)
    until(2.70)
    report("selected")
    guard view.runtime.value(of: state)?.isTruthy == false else { exit(6) }
    tap(trigger, at: 2.87, release: 2.955)
    until(3.74)
    report("reopened")
    guard view.runtime.value(of: state)?.isTruthy == true else { exit(7) }
    tap(pop ? "reminder-dismiss" : "select-dismiss", at: 3.905, release: 3.915)
}
until(key ? 3.03 : 5.05)
report("closed")
let selection = view.runtime.value(of: pop ? "popPicked" : "selectValue")?.text
print("selection", selection ?? "-")
guard view.runtime.value(of: state)?.isTruthy == false,
      selection == (pop ? (key ? "" : "tomorrow") : "express") else { exit(8) }
timer.cancel()
let data: [String: Any] = ["log":events, "chosen":selection ?? "", "samples":path]
try JSONSerialization.data(withJSONObject: data).write(to: target.deletingPathExtension().appendingPathExtension("json"))
while capture.isRunning { wait(0.1) }
exit(capture.terminationStatus)

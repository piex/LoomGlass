// Link with the app's Release objects and run once per demo from the repository root.
import AppKit
import LoomGlass
import LoomGlassGallery
@_spi(LoomTools) import LoomUI

let triggers = [
    "menu-basic": "stage-menu-trigger", "menu-options": "menu-view-trigger",
    "menu-sides": "menu-side-right", "dropdown-menu-basic": "stage-dd-trigger",
    "dropdown-menu-group": "dd-group-trigger", "dropdown-menu-stretch": "dd-stretch-trigger"
]
let args = CommandLine.arguments
let name = args.count > 1 ? args[1] : ""
let dark = name.hasSuffix("-dark")
let mode = dark ? String(name.dropLast(5)) : name
guard (3...4).contains(args.count), let trigger = triggers[mode] else {
    print("Usage: record-menu <demo> <output-folder> [prefix]")
    exit(1)
}
let dropdown = mode.hasPrefix("dropdown")
let output = URL(fileURLWithPath: args[2], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
let prefix = args.count == 4 ? args[3] : "release"
let target = output.appendingPathComponent(prefix + "-" + name + ".mp4")
guard !FileManager.default.fileExists(atPath: target.path) else {
    print("Recording already exists", target.path)
    exit(1)
}

_ = NSApplication.shared
let controller = try LiquidGlassRuntimeController(
    dark: dark, initialSlug: dropdown ? "dropdown-menu" : "menu", attachOffscreenWindow: true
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
// Match the absolute event times in record-menu-reference.cjs. A layout during
// pointer down must not move the release, selection or Escape later in the film.
var epoch = 0.0
func elapsed() -> Double { CACurrentMediaTime() - epoch }
func until(_ time: Double) {
    if elapsed() < time { wait(max(0, time - elapsed())) }
}
var events = [[String: Any]]()
func mark(_ name: String) {
    events.append(["name": name, "t": elapsed()])
}
func tap(_ id: String, at time: Double, duration: Double) {
    let rect = bounds(id)
    let point = id.hasSuffix("-dismiss") ? NSPoint(x: 494, y: 415) : NSPoint(x: rect.midX, y: rect.midY)
    func event(_ type: NSEvent.EventType) -> NSEvent {
        NSEvent.mouseEvent(
            with: type, location: view.convert(point, to: nil), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 1, clickCount: 1, pressure: 1
        )!
    }
    until(time)
    view.mouseMoved(with: event(.mouseMoved))
    mark(id + "-down")
    view.mouseDown(with: event(.leftMouseDown))
    until(time + duration)
    mark(id + "-up")
    view.mouseUp(with: event(.leftMouseUp))
}
controller.scrollMain(toOffset: max(0, bounds(trigger).midY - 460))
wait(0.6)
let capture = Process(), pipe = Pipe()
capture.executableURL = URL(fileURLWithPath: ".build/record-window")
capture.arguments = [String(window.windowNumber), target.path, mode == "menu-options" ? "4.6" : "3.6"]
capture.standardOutput = pipe
try capture.run()
let marker = String(decoding: pipe.fileHandleForReading.availableData, as: UTF8.self)
guard marker.contains("READY") else { print(marker); exit(4) }
epoch = CACurrentMediaTime()
var samples = [[String: Double]]()
var lastMS = -1.0
let sampleKeys = dropdown ? ["frameMS","ddProg","ddReveal","ddAlpha","ddClock","ddFade"] :
    ["frameMS","menuProg","menuContentAlpha"]
let sampleTimer = Timer(timeInterval: 1.0 / 120, repeats: true) { _ in
    guard let ms = view.runtime.value(of: "frameMS")?.asDouble, ms != lastMS else { return }
    lastMS = ms
    var sample = ["t": elapsed()]
    for key in sampleKeys { sample[key] = view.runtime.value(of: key)?.asDouble }
    samples.append(sample)
}
RunLoop.main.add(sampleTimer, forMode: .common)
tap(trigger, at: 0.65, duration: 0.085)
until(1.56)
var closeTime = 1.665
let state = dropdown ? "ddOpen" : "menuOpen"
guard view.runtime.value(of: state)?.isTruthy == true else { exit(5) }
if mode == "menu-options" {
    for item in ["Preview", "Size"] {
        tap("stage-menu-" + item, at: closeTime, duration: 0.02)
        closeTime += 0.58
    }
    until(closeTime - 0.1)
    guard view.runtime.value(of: "viewChecks")?.asList?.last?.isTruthy == true,
          view.runtime.value(of: "viewSort")?.asInt == 4 else { exit(6) }
}
if mode == "menu-basic" || mode == "dropdown-menu-stretch" {
    tap(dropdown ? "dd-dismiss" : "menu-dismiss", at: closeTime, duration: 0.01)
} else {
    until(closeTime)
    mark("escape")
    view.handle("key", [.string("escape")])
}
wait(0.6)
guard view.runtime.value(of: state)?.isTruthy == false else { exit(7) }
while capture.isRunning { wait(0.1) }
sampleTimer.invalidate()
let data = try JSONSerialization.data(withJSONObject: ["events": events, "samples": samples], options: [.sortedKeys])
try data.write(to: target.deletingPathExtension().appendingPathExtension("json"))
exit(capture.terminationStatus)

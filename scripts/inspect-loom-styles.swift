// Run beside inspect-react-styles.cjs with the same window, pointer and timing.
import AppKit
import LoomGlass
import LoomGlassGallery
@_spi(LoomTools) import LoomUI

let targets = [
    ("Button","button","pull-ruler-1"), ("Action Button","action-button","stage-action-btn"),
    ("Tabs","tabs","stage-tab-week"), ("Badge","badge","stage-badge-new"),
    ("Slide to Confirm","slide-to-confirm","stage-slide-thumb"), ("Card","card","stage-card-weather"),
    ("Slider","slider","stage-slider"), ("Switch","switch","stage-switch"),
    ("Checkbox","checkbox","stage-checkbox-1"), ("Select","select","stage-select-trigger"),
    ("Button Group","button-group","split-body-0"), ("Dropdown Menu","dropdown-menu","stage-dd-trigger"),
    ("Popover","popover","stage-popover-trigger"), ("Menu","menu","stage-menu-trigger"),
    ("Search","search","stage-search-input"), ("Input","input","stage-input-field"),
    ("Dialog","dialog","stage-dialog-trigger"), ("Accordion","accordion","stage-acc-salah"),
    ("Toast","toast","stage-toast-notify"), ("Date Reel","date-reel","date-wheel-0"),
    ("Carousel","carousel","stage-carousel-play"),
    ("Sweep","sweep","stage-sweep-pay")
]
_ = NSApplication.shared
let destination = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("loom-styles.json")
let selected = Set(CommandLine.arguments.dropFirst(2))
var output: [String:[String:Any]] = [:]
if !selected.isEmpty {
    output = try JSONSerialization.jsonObject(with: Data(contentsOf:destination)) as! [String:[String:Any]]
}
func inspect(_ name: String, _ slug: String, _ id: String, _ dark: Bool,
             traceWidth: Bool = false) throws -> [String:[Double]] {
    let controller = try LiquidGlassRuntimeController(dark: dark, initialSlug: slug, attachOffscreenWindow: true)
    let view = controller.view
    guard let window = view.window else { throw CocoaError(.fileNoSuchFile) }
    func box() -> NSRect? { view.element(id:id).map { view.rect(of:$0) } }
    guard let first = box() else { print("Missing",slug,id); return [:] }
    controller.scrollMain(toOffset:max(0,first.midY-460))
    // An unordered window has no display link. Advance the actual Loom solver,
    // including the fractional tail of every interval, without a second clock.
    func wait(_ ms:Double) {
        let n = Int(ceil(ms*60/1000))
        controller.stepFrames(n,dt:ms/(1000*Double(n)))
    }
    wait(slug == "carousel" ? 1850 : 520)
    guard let start = box() else { return [:] }
    var frames = [String:[Double]]()
    func sample(_ state:String) {
        guard let r = box() else { return }
        frames[state]=[r.midX,r.midY,r.width,r.height].map { (Double($0)*1000).rounded()/1000 }
    }
    var p = NSPoint(x:start.midX,y:start.midY)
    func send(_ type:NSEvent.EventType) {
        let e = NSEvent.mouseEvent(with:type, location:view.convert(p,to:nil), modifierFlags:[],
            timestamp:ProcessInfo.processInfo.systemUptime, windowNumber:window.windowNumber,
            context:nil, eventNumber:1, clickCount:1, pressure:1)!
        switch type {
        case .mouseMoved: view.mouseMoved(with:e)
        case .leftMouseDown: view.mouseDown(with:e)
        case .leftMouseDragged: view.mouseDragged(with:e)
        default: view.mouseUp(with:e)
        }
    }
    sample("rest")
    send(.mouseMoved); wait(300); sample("hover")
    send(.leftMouseDown); wait(200); sample("press")
    switch slug {
    case "button": p.x += 143; p.y -= 35; send(.leftMouseDragged)
    case "slider","slide-to-confirm": p.x += 34; send(.leftMouseDragged)
    case "date-reel": p.y -= 44; send(.leftMouseDragged)
    default: break
    }
    wait(340); sample("hold")
    send(.leftMouseUp)
    if traceWidth {
        // Run a separate controller for the diagnostic so sampling each frame
        // cannot change the original five measurements. Report both the
        // transformed rectangle and the elapsed time since text measurement.
        wait(600)
        var samples = [String:[Double]]()
        for frame in 1...24 {
            controller.stepFrames(1)
            guard view.runtime.value(of: "sweepPaid")?.isTruthy == true,
                  let entries = view.runtime.value(of: "actionMeasurement")?.asList,
                  entries.indices.contains(3), case let .record(payment) = entries[3],
                  let start = payment["at"]?.asDouble, start >= 0,
                  let age = view.runtime.value(of: "sweepLabelAge")?.asDouble, age >= start,
                  let r = box() else { continue }
            samples[String(frame)] = [600 + Double(frame)*1000/60, (age-start)*1000, r.width, r.height]
        }
        guard !samples.isEmpty else { throw CocoaError(.coderInvalidValue) }
        return samples
    }
    wait(700); sample("release")
    if name == "Button", let held = frames["hold"], let rest = frames["rest"],
       held[2] <= rest[2]+5 { fatalError("Display clock failed to advance the button") }
    if name == "Slide to Confirm" {
        guard let held = frames["hold"], let rest = frames["rest"],
              abs(held[0]-rest[0]-34) < 1 else { fatalError("Confirmation thumb did not follow the drag") }
    }
    return frames
}
for (name,slug,id) in targets {
    if !selected.isEmpty && !selected.contains(slug) { continue }
    var record: [String:Any] = ["slug":slug,"id":id]
    for dark in [false,true] {
        let frames = try autoreleasepool { try inspect(name,slug,id,dark) }
        record[dark ? "dark" : "light"]=frames
        if name == "Sweep" {
            let trace = try autoreleasepool { try inspect(name,slug,id,dark,traceWidth:true) }
            record[dark ? "darkWidthFrames" : "lightWidthFrames"] = trace
        }
        print(name, dark, frames["rest"] ?? [],frames.count)
        fflush(stdout)
    }
    output[name]=record
    try JSONSerialization.data(withJSONObject:output,options:[.prettyPrinted,.sortedKeys]).write(to:destination,options:.atomic)
}

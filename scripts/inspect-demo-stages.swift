// Compare the frames of every actual stage in the macOS window to the
// desktop React measurements in react-previews.json, independently of the hosts.
import AppKit
import LoomGlass
import LoomGlassGallery
@_spi(LoomTools) import LoomUI

struct WebStage: Decodable {
    let width, height, paddingX, paddingY: Double
}

guard CommandLine.arguments.count == 2 else {
    print("Usage: inspect-demo-stages <directory with react-previews.json>")
    exit(1)
}
let dir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let reference = try JSONDecoder().decode([String: WebStage].self,
    from: Data(contentsOf: dir.appendingPathComponent("react-previews.json")))
// The optional React probe walks each breakpoint twice in opposite
// directions. Use the same window for all sizes so stale layout is visible.
struct ResizeCase: Decodable {
    struct Stage: Decodable { let x, width, height: CGFloat }
    let theme: String
    let width: Int
    let stages: [String:Stage]
}
let resizeSource = dir.appendingPathComponent("react-resize.json")
var sizes = [ResizeCase]()
if FileManager.default.fileExists(atPath: resizeSource.path) {
    sizes = try JSONDecoder().decode([ResizeCase].self, from: Data(contentsOf: resizeSource))
    let required = Set(["light","dark"].flatMap { theme in
        [1120,1279,1280,1320,1368,1440].map { theme + String($0) }
    })
    guard sizes.count == required.count, Set(sizes.map { $0.theme + String($0.width) }) == required,
          sizes.allSatisfy({ Set($0.stages.keys) == Set(reference.keys) }) else {
        print("Incomplete resize probe")
        exit(1)
    }
}

let slugs = LiquidGlassRuntimeController.allComponentSlugs.map(\.slug).sorted { $0.count > $1.count }
func slug(for demo: String) -> String {
    let raw = demo.replacingOccurrences(of: "glass-",with:"").replacingOccurrences(of: ".tsx",with:"")
    if raw.hasPrefix("range-slider") { return "slider" }
    return slugs.first { raw == $0 || raw.hasPrefix($0 + "-") } ?? ""
}

_ = NSApplication.shared
var rows = ["component,demo,react_width,react_height,loom_width,loom_height,delta_w,delta_h,react_padding_x,react_padding_y"]
var resizeRows = ["component,demo,theme,window_width,reference_x,reference_width,reference_height,app_x,app_width,app_height,delta_x,delta_width,delta_height"]
var mismatches = [String]()
for name in slugs {
    try autoreleasepool {
        let app = try LiquidGlassRuntimeController(initialSlug: name, attachOffscreenWindow: true)
        let view = app.view
        app.stepFrames(2)
        let demos = reference.keys.filter({ slug(for: $0) == name }).sorted()
        for demo in demos {
            let id = "preview-" + demo.replacingOccurrences(of: ".tsx",with: ".loom")
            guard let box = view.element(id: id), let target = reference[demo] else {
                mismatches.append("Missing " + demo)
                continue
            }
            let frame = view.rect(of:box)
            let dw = frame.width-target.width, dh = frame.height-target.height
            let values = [target.width,target.height,frame.width,frame.height,dw,dh,target.paddingX,target.paddingY]
            let line = ([name, demo] + values.map { String($0) }).joined(separator:",")
            rows.append(line)
            if max(abs(dw),abs(dh)) > 1 { mismatches.append(line) }
        }
        var theme = "light"
        for size in sizes {
            if theme != size.theme {
                app.setDarkTheme(size.theme == "dark")
                theme = size.theme
            }
            view.window?.setContentSize(NSSize(width: size.width, height: 920))
            app.stepFrames(2)
            for demo in demos {
                let id = "preview-" + demo.replacingOccurrences(of: ".tsx", with: ".loom")
                guard let box = view.element(id: id), let e = size.stages[demo] else {
                    mismatches.append("Missing " + demo)
                    continue
                }
                let frame = view.rect(of: box)
                let delta = [frame.minX-e.x, frame.width-e.width, frame.height-e.height]
                let values = [e.x,e.width,e.height,frame.minX,frame.width,frame.height] + delta
                let row = ([name,demo,size.theme,String(size.width)] + values.map {String(Double($0))}).joined(separator:",")
                resizeRows.append(row)
                if delta.contains(where: { abs($0)>1 }) { mismatches.append(row) }
            }
        }
    }
}
try (rows.joined(separator:"\n")+"\n").write(to:dir.appendingPathComponent("Preview Layout.csv"),atomically:true,encoding:.utf8)
if !sizes.isEmpty {
    try (resizeRows.joined(separator:"\n")+"\n").write(to:dir.appendingPathComponent("Preview Resize.csv"),atomically:true,encoding:.utf8)
    if resizeRows.count-1 != reference.count*sizes.count { mismatches.append("Incomplete resize results") }
    print("Measured \(resizeRows.count-1) previews across \(sizes.count) window sizes and themes")
}
for problem in mismatches { print(problem) }
print("Read \(rows.count-1)/\(reference.count) stages in \(slugs.count) components. \(mismatches.count) mismatches")
if rows.count-1 != reference.count || !mismatches.isEmpty { exit(1) }

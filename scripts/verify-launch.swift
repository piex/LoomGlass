// Run from the package root on macOS 15 or newer. See Demo/README.md.
import AppKit
import ApplicationServices
import AVFoundation
import CoreVideo
import Vision

struct LaunchError: Error, CustomStringConvertible {
    let description: String
    init(_ text: String) { description = text }
}

@main
struct CheckLaunch {
    static func windowNumber(for pid: pid_t, orders: Bool, onscreen: Bool = true) -> Int? {
        var options: CGWindowListOption = [.excludeDesktopElements]
        if onscreen { options.insert(.optionOnScreenOnly) }
        let info = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        for item in info where (item[kCGWindowOwnerPID as String] as? Int32) == pid {
            guard let box = item[kCGWindowBounds as String] as? [String: Any],
                  (box["Width"] as? Double ?? 0) > (orders ? 920 : 1000),
                  (box["Height"] as? Double ?? 0) > 650 else { continue }
            return item[kCGWindowNumber as String] as? Int
        }
        return nil
    }

    // Test the packaged, key AppKit window. A non-key test host accepts first
    // responders even at zero opacity and misses the failed initial selection.
    struct AppCheck {
        let root: AXUIElement
        let app: NSRunningApplication

        func get(_ item: AXUIElement, _ key: String) -> AnyObject? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(item, key as CFString, &value) == .success else { return nil }
            return value
        }

        func find(_ item: AXUIElement, _ title: String, level: Int = 0) -> AXUIElement? {
            if ["AXTitle", "AXIdentifier", "AXDescription"].contains(where: { get(item, $0) as? String == title }) {
                return item
            }
            guard level < 7, let children = get(item, "AXChildren") as? [AXUIElement] else { return nil }
            for child in children {
                if let match = find(child, title, level: level + 1) { return match }
            }
            return nil
        }

        func press(_ button: AXUIElement?, gallery: Bool = false) throws {
            // Menu items and the gallery's local AX actions can be addressed
            // by PID. Editing and key events still require a foreground window.
            guard !app.isTerminated, let button else { throw LaunchError("Missing control") }
            var pid: pid_t = 0
            guard AXUIElementGetPid(button, &pid) == .success, pid == app.processIdentifier,
                  app.isActive || gallery || get(button, "AXRole") as? String == "AXMenuItem" else {
                throw LaunchError("The control is outside the test instance or needs a foreground window")
            }
            let name = get(button, "AXTitle") as? String ?? get(button, "AXSubrole") as? String ?? "control"
            let result = AXUIElementPerformAction(button, "AXPress" as CFString)
            guard result == .success else {
                throw LaunchError("The test instance could not press \(name) (AX error \(result.rawValue))")
            }
        }

        func key(_ code: CGKeyCode, text: String? = nil) throws {
            for down in [true, false] {
                guard app.isActive, !app.isTerminated,
                      let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down) else {
                    throw LaunchError("Cannot type in the new app window")
                }
                event.flags = []
                if let text {
                    let units = Array(text.utf16)
                    event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                }
                event.postToPid(app.processIdentifier)
            }
        }

        @MainActor
        init(app: NSRunningApplication, dialog: Bool) async throws {
            self.app = app
            root = AXUIElementCreateApplication(app.processIdentifier)
            try await Task.sleep(for: .milliseconds(600))
            guard dialog else { return }
            guard app.isActive else { throw LaunchError("Rename needs the app to have keyboard focus") }
            guard let bar = get(root, "AXMenuBar"), let components = find(bar as! AXUIElement, "Components") else {
                throw LaunchError("Missing Components menu")
            }
            try press(find(components, "Dialog"))
            try await Task.sleep(for: .milliseconds(750))
        }

        // Use accessibility presses scoped to this new instance. No system-wide
        // mouse or keyboard input is required by the local order simulation.
        @MainActor
        func exerciseOrders() async throws {
            guard let window = (get(root, "AXWindows") as? [AXUIElement])?.first else {
                throw LaunchError("Missing Orders window")
            }
            func click(_ label: String) throws {
                guard let button = find(window, label) else { throw LaunchError("Missing Orders control \(label)") }
                try press(button, gallery: true)
            }
            try await Task.sleep(for: .milliseconds(640))
            try click("已核对商品和收货信息")
            try await Task.sleep(for: .milliseconds(510))
            try click("模拟下一次发货失败")
            try await Task.sleep(for: .milliseconds(640))
            try click("确认发货")
            try await Task.sleep(for: .milliseconds(2020))
            try click("重新发货")
            try await Task.sleep(for: .milliseconds(3960))
            try click("撤销")
            try await Task.sleep(for: .milliseconds(820))
            guard find(window, "确认发货") != nil, find(window, "撤销") == nil else {
                throw LaunchError("Undo did not restore the order")
            }
            print("Verified failed submission, retry and undo in the packaged Orders client.")
        }

        // The article and the gallery have different parent layouts. Exercise
        // the real packaged tile, including the offset above the preview.
        @MainActor
        func deploy() async throws {
            func children(_ item: AXUIElement) -> [AXUIElement] {
                get(item, "AXChildren") as? [AXUIElement] ?? []
            }
            func rect(_ item: AXUIElement) -> CGRect {
                var position = CGPoint.zero
                var size = CGSize.zero
                if let p = get(item, "AXPosition"), let s = get(item, "AXSize") {
                    AXValueGetValue(p as! AXValue, .cgPoint, &position)
                    AXValueGetValue(s as! AXValue, .cgSize, &size)
                }
                return CGRect(origin: position, size: size)
            }
            let windows = get(root, "AXWindows") as? [AXUIElement] ?? []
            guard let window = windows.first(where: { rect($0).width == 1440 }),
                  let column = children(window).first(where: {
                      get($0, "AXRole") as? String == "AXScrollArea" && rect($0).width > 600
                  }) else { throw LaunchError("Expected the default 1440 pt gallery window") }
            try await Task.sleep(for: .milliseconds(260))
            guard AXUIElementPerformAction(column, "AXScrollDownByPage" as CFString) == .success else {
                throw LaunchError("Could not reveal the Action Button tile")
            }
            try await Task.sleep(for: .milliseconds(760))
            guard let button = find(column, "Deploy to production") else { throw LaunchError("Missing deployment tile") }
            let frame = rect(button).offsetBy(dx: -rect(window).minX, dy: -rect(window).minY)
            guard abs(frame.midX - 547.5) < 1, abs(frame.midY - 431) < 1 else {
                throw LaunchError("Unexpected gallery position \(frame)")
            }
            try press(button, gallery: true)
            try await Task.sleep(for: .milliseconds(360))
            guard find(column, "Deploying") != nil else { throw LaunchError("Missing pending state") }
            try await Task.sleep(for: .milliseconds(1570))
            guard find(column, "Deployed") != nil else { throw LaunchError("Missing success state") }
            try await Task.sleep(for: .milliseconds(3970))
            try press(find(column, "Start over"), gallery: true)
            try await Task.sleep(for: .milliseconds(520))
            guard find(column, "Deploy to production") != nil else { throw LaunchError("Reset failed") }
            print("Verified deployment and reset in the gallery at", frame.midX, frame.midY)
        }

        func children(_ item: AXUIElement) -> [AXUIElement] {
            get(item, "AXChildren") as? [AXUIElement] ?? []
        }

        func items(in menu: AXUIElement) throws -> [(String, AXUIElement)] {
            let entries = children(menu).flatMap(children).compactMap { item -> (String, AXUIElement)? in
                guard get(item, "AXRole") as? String == "AXMenuItem",
                      let title = get(item, "AXTitle") as? String, !title.isEmpty,
                      !title.hasPrefix("Introduction") else { return nil }
                return (title, item)
            }
            guard entries.count == 22, Set(entries.map(\.0)).count == 22 else {
                throw LaunchError("Expected 22 unique components")
            }
            return entries
        }

        // Launch the library samples through the actual packaged menu. Check
        // window lifetime and close each sample without touching other apps.
        @MainActor
        func exerciseExamples() async throws {
            guard app.localizedName == "LoomGlass",
                  let windows = get(root, "AXWindows") as? [AXUIElement],
                  windows.contains(where: { get($0, "AXTitle") as? String == "LoomGlass" }) else {
                throw LaunchError("Expected LoomGlass as the app name and main window title")
            }
            guard let bar = get(root, "AXMenuBar"),
                  let gallery = find(bar as! AXUIElement, "Components"),
                  let menu = find(bar as! AXUIElement, "LoomGlass Examples") else {
                throw LaunchError("Missing LoomGlass Examples menu")
            }
            guard find(bar as! AXUIElement, "Quit LoomGlass") != nil else {
                throw LaunchError("Missing Quit LoomGlass menu item")
            }
            let examples = try items(in: menu)
            guard try items(in: gallery).map(\.0) == examples.map(\.0) else {
                throw LaunchError("Gallery and library menus differ")
            }
            for (title, item) in examples {
                func sample() -> AXUIElement? {
                    let windows = get(root, "AXWindows") as? [AXUIElement] ?? []
                    return windows.first { get($0, "AXTitle") as? String == "LoomGlass · " + title }
                }
                try press(item)
                for _ in 0..<60 {
                    if sample() != nil { break }
                    try await Task.sleep(for: .milliseconds(50))
                }
                guard let window = sample(), let close = get(window, "AXCloseButton") else {
                    throw LaunchError("Could not open the \(title) example")
                }
                // Wait through at least one display frame after the action.
                try await Task.sleep(for: .milliseconds(120))
                guard sample() != nil, !children(window).isEmpty else {
                    throw LaunchError("Lost the \(title) window")
                }
                try press((close as! AXUIElement), gallery: true)
                for _ in 0..<20 {
                    if sample() == nil { break }
                    try await Task.sleep(for: .milliseconds(50))
                }
                guard sample() == nil, !app.isTerminated else { throw LaunchError("Failed to close \(title)") }
            }
            print("Opened and closed \(examples.count) standalone LoomGlass windows through the demo menu.")
        }

        // The desktop Components menu and the article heading are independent
        // of sidebar text. Check both themes in the same app instance.
        @MainActor
        func tour() async throws -> [String] {
            guard let bar = get(root, "AXMenuBar"),
                  let menu = find(bar as! AXUIElement, "Components"),
                  let toggle = find(bar as! AXUIElement, "Toggle Light / Dark Theme"),
                  let intro = find(menu, "Introduction (22-Tile Grid)") else {
                throw LaunchError("Missing main window or application menus")
            }
            let entries = try items(in: menu)
            let clock = ContinuousClock()
            let start = clock.now
            for (theme, offset) in [("light", 600), ("dark", 20500)] {
                for (i, entry) in entries.enumerated() {
                    let (title, item) = entry
                    let at = start.advanced(by: .milliseconds(offset + i * 800))
                    try await clock.sleep(until: at)
                    try press(item)
                    try await clock.sleep(until: at.advanced(by: .milliseconds(440)))
                    guard clock.now < at.advanced(by: .milliseconds(800)) else {
                        throw LaunchError("Menu action took too long at \(title) in \(theme)")
                    }
                    // In the foreground, check the AX heading too. In a
                    // background instance the window list may only contain a
                    // status item. Every frame check below uses the real video.
                    if app.isActive {
                        let windows = get(root, "AXWindows") as? [AXUIElement] ?? []
                        let areas = windows.flatMap(children).filter { get($0, "AXRole") as? String == "AXScrollArea" }
                        let headings = areas.compactMap { area -> String? in
                            let text = children(area).prefix(6).compactMap { part -> String? in
                                guard get(part, "AXRole") as? String == "AXStaticText" else { return nil }
                                return get(part, "AXValue") as? String
                            }
                            return text.first == "Components" ? text.dropFirst().first : nil
                        }
                        guard headings.contains(title) else {
                            throw LaunchError("Expected \(title) in \(theme), found \(headings)")
                        }
                    }
                    print(theme, i + 1, title)
                }
                try await clock.sleep(until: start.advanced(by: .milliseconds(offset + 22 * 800)))
                try press(toggle)
            }
            try await clock.sleep(until: start.advanced(by: .seconds(40.4)))
            try press(intro)
            return entries.map(\.0)
        }

        @MainActor
        func checkRename() async throws {
            guard let window = (get(root, "AXWindows") as? [AXUIElement])?.first else {
                throw LaunchError("Missing window")
            }
            let saved = "Summer launch"
            for (name, replacement, code) in [("Spring launch", saved, CGKeyCode(36)), (saved, "Draft", 53)] {
                try await Task.sleep(for: .milliseconds(500))
                try press(find(window, name))
                try await Task.sleep(for: .milliseconds(920))
                guard let focused = get(root, "AXFocusedUIElement"),
                      get(focused as! AXUIElement, "AXSelectedText") as? String == name else {
                    throw LaunchError("Opening the dialog did not select \(name)")
                }
                for letter in replacement {
                    try key(0, text: String(letter))
                    try await Task.sleep(for: .milliseconds(58))
                }
                try await Task.sleep(for: .milliseconds(450))
                guard get(focused as! AXUIElement, "AXValue") as? String == replacement else {
                    throw LaunchError("Typing without refocusing did not replace the selection")
                }
                try key(code)
                try await Task.sleep(for: .milliseconds(500))
                guard find(window, "Rename Board") == nil, find(window, saved) != nil else {
                    throw LaunchError("The dialog did not close with the expected value after key \(code)")
                }
                print("Verified selection, replacement and \(code == 36 ? "Return" : "Escape") for \(name)")
            }
        }
    }

    @MainActor
    static func withNewApp<T>(bundle: URL, orders: Bool,
                              run: (NSRunningApplication, Int) async throws -> T) async throws -> T {
        let workspace = NSWorkspace.shared
        let previous = workspace.frontmostApplication
        let existing = Set(workspace.runningApplications.map(\.processIdentifier))
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.createsNewApplicationInstance = true
        config.addsToRecentItems = false
        config.allowsRunningApplicationSubstitution = false
        let app = try await workspace.openApplication(at: bundle, configuration: config)
        guard !existing.contains(app.processIdentifier) else {
            throw LaunchError("Launch Services reused an existing application")
        }
        defer {
            if workspace.frontmostApplication?.processIdentifier == app.processIdentifier {
                previous?.activate(options: [])
            }
            if !app.isTerminated { app.terminate() }
        }
        guard app.bundleURL?.resolvingSymlinksInPath().path == bundle.resolvingSymlinksInPath().path else {
            throw LaunchError("Launch Services started a different build")
        }
        var requestedActivation = false
        for attempt in 0..<240 {
            guard !app.isTerminated else { throw LaunchError("App exited before showing a window") }
            if let id = windowNumber(for: app.processIdentifier, orders: orders) {
                return try await run(app, id)
            }
            // A background launcher can receive a fully constructed but
            // inactive window. Request normal activation once, and only if
            // foreground ownership has not changed since this launch. Never
            // count an offscreen window as a successful visual check.
            if attempt >= 30, !requestedActivation, app.isFinishedLaunching,
               !app.isActive, !app.isHidden, let previous,
               workspace.frontmostApplication?.processIdentifier == previous.processIdentifier,
               windowNumber(for: app.processIdentifier, orders: orders, onscreen: false) != nil {
                requestedActivation = true
                let accepted = app.activate(options: [])
                print("Window created but offscreen. Requested activation of the test instance, accepted", accepted)
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        if windowNumber(for: app.processIdentifier, orders: orders, onscreen: false) != nil {
            throw LaunchError("The app created its window, but it did not become visible on this desktop")
        }
        throw LaunchError("No app window appeared within 12 seconds")
    }

    @MainActor
    static func capture(bundle: URL, movie: URL, dialog: Bool, tour: Bool, deploy: Bool, orders: Bool) async throws -> [String] {
        var titles = [String]()
        return try await withNewApp(bundle: bundle, orders: orders) { app, id in
            let check = dialog || tour || deploy || orders ? try await AppCheck(app: app, dialog: dialog) : nil
            let record = Process()
            record.executableURL = URL(fileURLWithPath: ".build/record-window").standardizedFileURL
            record.arguments = [String(id), movie.path, tour ? "41.8" : dialog ? "7.2" : (deploy || orders) ? "10.0" : "3.2"]
            let ready = Pipe()
            if check != nil { record.standardOutput = ready }
            try record.run()
            defer { if record.isRunning { record.terminate() } }
            if let check {
                let data = ready.fileHandleForReading.availableData
                guard String(decoding: data, as: UTF8.self).hasPrefix("READY") else {
                    throw LaunchError("The recorder did not start")
                }
                if tour { titles = try await check.tour() }
                else if deploy { try await check.deploy() }
                else if orders { try await check.exerciseOrders() }
                else { try await check.checkRename() }
                guard record.isRunning else { throw LaunchError("Recording ended before interaction finished") }
            }
            record.waitUntilExit()
            guard record.terminationStatus == 0, !app.isTerminated else {
                throw LaunchError("Recording failed or the app exited during capture")
            }
            print("Launched \(bundle.lastPathComponent), pid \(app.processIdentifier), window \(id)")
            return titles
        }
    }

    // Count dark text and light background samples away from the title bar.
    // All three regions have to be populated, starting at the first captured frame.
    static func inspect(_ frame: CVPixelBuffer, index: Int) throws -> [Int] {
        guard CVPixelBufferLockBaseAddress(frame, .readOnly) == kCVReturnSuccess else {
            throw LaunchError("Could not lock frame \(index)")
        }
        defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
        guard let ptr = CVPixelBufferGetBaseAddress(frame) else {
            throw LaunchError("Frame \(index) has no pixels")
        }
        let pixels = ptr.assumingMemoryBound(to: UInt8.self)
        let w = CVPixelBufferGetWidth(frame), h = CVPixelBufferGetHeight(frame)
        let row = CVPixelBufferGetBytesPerRow(frame)
        var counts: [Int] = []
        for (label, left, top, right, bottom) in [
            ("navigation", 4, 14, 21, 88), ("article", 25, 14, 75, 42), ("preview", 31, 47, 71, 94)
        ] {
            var ink = 0, light = 0
            for y in stride(from: top*h/100, to: bottom*h/100, by: 2) {
                for x in stride(from: left*w/100, to: right*w/100, by: 2) {
                    let green = pixels[y*row + x*4 + 1]
                    if green < 170 { ink += 1 }
                    if green > 210 { light += 1 }
                }
            }
            guard ink >= 16, light >= 500 else {
                throw LaunchError("Blank \(label) at frame \(index) (ink \(ink), light \(light))")
            }
            counts.append(ink)
        }
        return counts
    }

    // Inspect a settled frame of each article. Count text and background pixels
    // separately so that a blank window cannot pass by matching only the theme.
    static func inspectPage(_ frame: CVPixelBuffer, dark: Bool, index: Int) throws {
        guard CVPixelBufferLockBaseAddress(frame, .readOnly) == kCVReturnSuccess else {
            throw LaunchError("Cannot lock tour frame")
        }
        defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
        guard let data = CVPixelBufferGetBaseAddress(frame) else { throw LaunchError("No pixels") }
        let p = data.assumingMemoryBound(to: UInt8.self)
        let w = CVPixelBufferGetWidth(frame), h = CVPixelBufferGetHeight(frame)
        let row = CVPixelBufferGetBytesPerRow(frame)
        for (left, right) in [(4, 21), (25, 75)] {
            var paper = 0, ink = 0
            for y in stride(from: 13*h/100, to: 41*h/100, by: 2) {
                for x in stride(from: left*w/100, to: right*w/100, by: 2) {
                    let value = p[y*row + x*4 + 1]
                    if dark ? value < 60 : value > 210 { paper += 1 }
                    // Muted navigation is #8e8f98 on #08090a. At small sizes
                    // antialiased glyphs seldom reach the solid ink color.
                    if dark ? value > 90 : value < 160 { ink += 1 }
                }
            }
            guard paper > 3000, ink > 24 else {
                throw LaunchError("Invalid tour page \(index+1), paper \(paper), ink \(ink)")
            }
        }
    }

    // The second page is Action Button. Play (the preceding demo) has no
    // white lettering in this region. A label on an empty light stage is
    // brighter than #ececee, while lettering on the blue fill is > 165.
    struct ActionMount {
        var before = 0
        var paired = 0
        var misses: [Double] = []
        var first: Double?

        mutating func inspect(_ frame: CVPixelBuffer, time: Double, dark: Bool) throws {
            guard CVPixelBufferLockBaseAddress(frame, .readOnly) == kCVReturnSuccess else {
                throw LaunchError("Cannot lock Action Button frame")
            }
            defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
            guard let data = CVPixelBufferGetBaseAddress(frame),
                  CVPixelBufferGetWidth(frame) == 1440, CVPixelBufferGetHeight(frame) >= 920 else {
                throw LaunchError("Expected a full 1440-point window for Action Button")
            }
            let p = data.assumingMemoryBound(to: UInt8.self)
            let row = CVPixelBufferGetBytesPerRow(frame)
            // Use a fixed inset of the central text slot, excluding the rim,
            // the leading symbol and the separate round reset control.
            let y0 = CVPixelBufferGetHeight(frame) - 332
            var blue = 0, white = 0, bright = 0
            for y in y0..<(y0 + 34) {
                for x in 636..<791 {
                    let i = y * row + x * 4
                    let r = Int(p[i+2]), g = Int(p[i+1]), b = Int(p[i])
                    if b > 182, b-r > 55, b-g > 25 { blue += 1 }
                    let ink = min(r,g,b)
                    if ink > 165 { white += 1 }
                    if ink > 244 { bright += 1 }
                }
            }
            let hasFill = blue > 2500
            let hasText = (dark || hasFill ? white : bright) > 120
            if hasFill && hasText {
                if first == nil { first = time }
                paired += 1
            } else if hasFill || hasText || first != nil {
                misses.append(time)
            } else {
                before += 1
            }
        }
    }

    // A queued menu action can reach a background app later than the
    // requested time. Find the visible title change on the video clock and
    // require a sustained heading before reading it. Never seek backward.
    struct ArticleTransition {
        private var previous = [UInt8]()
        private var pending: Double?

        mutating func observe(_ frame: CVPixelBuffer, at time: Double) throws -> Double? {
            guard CVPixelBufferGetWidth(frame) == 1440, CVPixelBufferGetHeight(frame) >= 920,
                  CVPixelBufferLockBaseAddress(frame, .readOnly) == kCVReturnSuccess else {
                throw LaunchError("Expected a full 1440-point component window")
            }
            defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
            guard let data = CVPixelBufferGetBaseAddress(frame) else { throw LaunchError("No article pixels") }
            let p = data.assumingMemoryBound(to: UInt8.self)
            let row = CVPixelBufferGetBytesPerRow(frame)
            let top = CVPixelBufferGetHeight(frame) - 772
            var band = [UInt8]()
            band.reserveCapacity(325 * 32)
            for y in stride(from: top, to: top+64, by: 2) {
                for x in stride(from: 342, to: 992, by: 2) {
                    band.append(p[y*row + x*4 + 1])
                }
            }
            defer { previous = band }
            guard previous.count == band.count else { return nil }
            var delta = 0
            for i in band.indices { delta += abs(Int(band[i]) - Int(previous[i])) }
            if delta > 2 * band.count { pending = time }
            guard let first = pending, time-first >= 0.15 else { return nil }
            pending = nil
            return first
        }
    }

    // Read the heading from the actual video, independently of the menu
    // and accessibility tree. The region excludes the sidebar and body copy.
    static func readHeading(_ frame: CVPixelBuffer) throws -> String {
        let w = Double(CVPixelBufferGetWidth(frame)), h = Double(CVPixelBufferGetHeight(frame))
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US"]
        request.usesLanguageCorrection = false
        request.regionOfInterest = CGRect(x: 342 / w, y: 708 / h, width: 651 / w, height: 65 / h)
        try VNImageRequestHandler(cvPixelBuffer: frame).perform([request])
        let words = (request.results ?? []).filter { $0.boundingBox.height * h > 17 }
            .sorted { $0.boundingBox.minX < $1.boundingBox.minX }
            .compactMap { $0.topCandidates(1).first?.string }
        // A smaller status badge sometimes joins the heading in OCR.
        let parts = words.joined(separator: " ").split(separator: " ")
        return parts.prefix { word in
            let label = word.trimmingCharacters(in: .punctuationCharacters).lowercased()
            return label != "new" && !label.hasPrefix("updat")
        }.joined(separator: " ")
    }

    static func validate(_ url: URL, tour: Bool, menu: [String], index: URL?) async throws {
        var transitions = [ArticleTransition(), ArticleTransition()]
        var report = ["page,theme,component,first_frame_s,verified_frame_s"]
        var lightHeadings = [String]()
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        guard duration >= 3, let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw LaunchError("Expected at least 3 seconds of app video")
        }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { throw LaunchError("Cannot start reading \(url.path)") }
        var article = 0
        var mounts = [ActionMount(), ActionMount()]
        var frames = 0, minima = [Int.max, Int.max, Int.max]
        while let sample = output.copyNextSampleBuffer() {
            guard let frame = CMSampleBufferGetImageBuffer(sample) else {
                throw LaunchError("Missing video frame \(frames)")
            }
            if tour {
                let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                for (i, start) in [1.4, 21.3].enumerated() where (start-0.15 ... start+0.6).contains(time) {
                    try mounts[i].inspect(frame, time: time, dark: i == 1)
                }
                let side = article < 22 ? 0 : 1
                let interval = side == 0 ? 0.12...18.20 : 19.9...38.25
                if article < 44, interval.contains(time),
                   let first = try transitions[side].observe(frame, at: time) {
                    let open = (side == 0 ? 0.6 : 20.5) + 0.8 * Double(article % 22)
                    guard first >= open-0.10, first < open+1.20 else {
                        throw LaunchError("Out-of-order article \(article+1) at \(first)s")
                    }
                    try inspectPage(frame, dark: article >= 22, index: article)
                    let heading = try readHeading(frame)
                    if !menu.isEmpty, heading != menu[article % 22] {
                        throw LaunchError("Expected \(menu[article % 22]) in video, saw \(heading) at \(time)s")
                    }
                    if article < 22 {
                        guard !heading.isEmpty, !lightHeadings.contains(heading) else {
                            throw LaunchError("Missing or duplicate heading at page \(article+1)")
                        }
                        lightHeadings.append(heading)
                    } else if heading != lightHeadings[article % 22] {
                        throw LaunchError("Light and dark headings differ at page \(article+1), saw \(heading)")
                    }
                    let theme = side == 0 ? "light" : "dark"
                    let title = heading.replacingOccurrences(of: "\"", with: "\"\"")
                    report.append("\(article%22+1),\(theme),\"\(title)\",\(first),\(time)")
                    article += 1
                }
            } else {
                let counts = try inspect(frame, index: frames)
                for i in minima.indices { minima[i] = min(minima[i], counts[i]) }
            }
            frames += 1
        }
        guard reader.status == .completed, frames > 1 else { throw LaunchError("Incomplete recording") }
        if tour {
            guard article == 44 else { throw LaunchError("Incomplete component tour") }
            for (theme, mount) in zip(["light", "dark"], mounts) {
                guard let first = mount.first, mount.before > 0, mount.paired > 0 else {
                    throw LaunchError("Missing Action Button transition in \(theme)")
                }
                print("Action Button", theme, "first paired frame", first, "paired", mount.paired,
                      "incomplete frames", mount.misses)
            }
            guard mounts.allSatisfy({ $0.misses.isEmpty }) else {
                throw LaunchError("Action Button text and glass appeared in different frames")
            }
            if let index {
                let data = Data((report.joined(separator: "\n") + "\n").utf8)
                try data.write(to: index, options: .withoutOverwriting)
            }
            print("Verified 22 articles in both appearances, \(frames) decoded frames")
            return
        }
        print("Verified \(frames) decoded frames over \(duration)s. Minimum ink counts \(minima).")
    }

    @MainActor
    static func main() async {
        do {
            var args = Array(CommandLine.arguments.dropFirst())
            if args.first == "--examples" {
                guard args.count == 2 else { throw LaunchError("Usage: verify-launch --examples path.app") }
                guard AXIsProcessTrusted() else { throw LaunchError("The samples check requires Accessibility access") }
                let bundle = URL(fileURLWithPath: args[1]).standardizedFileURL
                try await withNewApp(bundle: bundle, orders: false) { app, _ in
                    let check = try await AppCheck(app: app, dialog: false)
                    try await check.exerciseExamples()
                }
                return
            }
            let dialog = args.first == "--dialog"
            let tour = args.first == "--tour"
            let deploy = args.first == "--deploy"
            let orders = args.first == "--orders"
            if dialog || tour || deploy || orders { args.removeFirst() }
            var index: URL?
            if tour, args.first == "--index", args.count >= 3 {
                args.removeFirst()
                let destination = URL(fileURLWithPath: args.removeFirst()).standardizedFileURL
                if FileManager.default.fileExists(atPath: destination.path) {
                    throw LaunchError("Refusing to replace \(destination.path)")
                }
                index = destination
            }
            guard args.count == 2 || (!dialog && !deploy && !orders && args.count == 1), let path = args.last else {
                throw LaunchError("Usage: verify-launch [--dialog | --deploy | --orders | --tour [--index report.csv]] [path.app] movie.mp4")
            }
            if args.count == 2 && ((dialog || tour || deploy || orders) && !AXIsProcessTrusted() || dialog && !CGPreflightPostEventAccess()) {
                throw LaunchError("Interaction checks require Accessibility access")
            }
            let movie = URL(fileURLWithPath: path).standardizedFileURL
            guard movie != index else { throw LaunchError("Choose different movie and index paths") }
            var menu = [String]()
            if args.count == 2 {
                guard !FileManager.default.fileExists(atPath: movie.path) else {
                    throw LaunchError("Refusing to replace \(movie.path)")
                }
                menu = try await capture(bundle: URL(fileURLWithPath: args[0]).standardizedFileURL, movie: movie, dialog: dialog, tour: tour, deploy: deploy, orders: orders)
            }
            if !dialog && !deploy && !orders { try await validate(movie, tour: tour, menu: menu, index: index) }
        } catch {
            fputs("Startup check failed: \(error)\n", stderr)
            exit(1)
        }
    }
}

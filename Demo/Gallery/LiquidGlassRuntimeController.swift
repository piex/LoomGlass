import LoomGlass
import AppKit
import Foundation
import LoomCompiler
@_spi(LoomTools) import LoomCore
import LoomTools
@_spi(LoomTools) import LoomUI

public final class LiquidGlassWindow: NSWindow {
    fileprivate private(set) var keyboardNavigation = false
    private var pressedDialogBackdrop = false
    private var lastFocusedField: String?
    private var litControl: (id: String, key: UInt16)?
    private static let glassControls: [String: (kind: String, index: Int)] = {
        var result: [String: (kind: String, index: Int)] = [:]
        for prefix in ["stage", "grid"] {
            result["\(prefix)-switch"] = ("switch", 0)
            for i in 1...2 { result["\(prefix)-checkbox-\(i)"] = ("checkbox", i - 1) }
        }
        for (i, color) in ["Blue", "Green", "Orange", "Pink"].enumerated() {
            result["color-switch-\(color)"] = ("switch", i + 1)
            result["color-checkbox-\(color)"] = ("checkbox", i + 2)
        }
        result["stage-alert-checkbox"] = ("checkbox", 6)
        return result
    }()
    private static let sliders = [
        "stage-slider": 0, "grid-slider": 0, "color-slider-Blue": 1, "color-slider-Green": 2,
        "color-slider-Orange": 3, "color-slider-Pink": 4
    ]
    private static let slideKeys: [UInt16: String] = [
        123: "left", 124: "right", 125: "down", 126: "up",
        115: "home", 119: "end", 116: "pageup", 121: "pagedown",
        36: "hold", 49: "hold", 76: "hold",
    ]

    private static let menuKeys: [UInt16: String] = [
        123: "left", 124: "right", 125: "down", 126: "up", 115: "home", 119: "end",
        36: "return", 76: "return", 49: "space", 53: "escape"
    ]
    private static let menuTriggers: Set<String> = [
        "grid-menu-trigger", "stage-menu-trigger", "menu-view-trigger",
        "menu-side-top", "menu-side-left", "menu-side-right", "menu-side-bottom",
        "grid-bg-more", "stage-bg-more", "grid-dd-trigger", "stage-dd-trigger",
        "dd-stretch-trigger", "dd-group-trigger", "stage-select-trigger", "grid-select-trigger",
        "stage-popover-trigger", "grid-popover-trigger"
    ]

    private struct TabTrack {
        let prefix: String
        let options: [String]
        let selection: String
    }

    private static let tabTracks = [
        TabTrack(prefix: "sweep-direction-", options: ["top","bottom","left","right","center"], selection: "sweepChoice"),
        TabTrack(prefix: "stage-tab-", options: ["day", "week", "month", "year"], selection: "tabIndex"),
        TabTrack(prefix: "grid-tab-", options: ["day", "week", "month", "year"], selection: "tabIndex"),
        TabTrack(prefix: "layout-tab-", options: ["list", "grid", "rows"], selection: "layoutTabIndex"),
        TabTrack(prefix: "vertical-tab-", options: ["select", "crop", "type", "layers"], selection: "vTabIndex")
    ]

    // The studio rim blends toward the cursor separately from the press glow.
    // Resolve centers in view coordinates so scrolling and compact tiles agree.
    fileprivate static func aimControls(_ view: LoomView, at point: CGPoint) {
        guard let slug = view.runtime.value(of: "activeSlug")?.text,
              ["slider", "switch", "checkbox", "badge", "introduction", "dialog"].contains(slug) else { return }
        var samples: [Value] = []
        for (id, control) in Self.glassControls {
            if slug == "introduction" && !id.hasPrefix("grid-") { continue }
            if slug != "introduction" && control.kind != slug && id != "stage-alert-checkbox" { continue }
            guard let element = view.element(id: id) else { continue }
            let rect = view.rect(of: element)
            guard rect.intersects(view.bounds) else { continue }
            let i = control.index + (control.kind == "switch" ? 0 : 5)
            samples.append(.list([.int(i), .double(point.x - rect.midX), .double(point.y - rect.midY)]))
        }
        if slug == "slider" || slug == "introduction" {
            for (id, index) in Self.sliders where id.hasPrefix("grid-") == (slug == "introduction") {
                guard let element = view.element(id: id) else { continue }
                let rect = view.rect(of: element)
                guard rect.intersects(view.bounds) else { continue }
                samples.append(.list([.int(12 + index), .double(point.x - rect.midX), .double(point.y - rect.midY)]))
            }
        }
        if slug == "badge" || slug == "introduction" {
            let count = slug == "badge" ? 14 : 1
            for index in 0..<count {
                guard let lens = view.element(id: "badge-lens-\(index)") else { continue }
                let rect = view.rect(of: lens)
                guard rect.intersects(view.bounds) else { continue }
                samples.append(.list([.int(17 + index), .double(point.x - rect.midX), .double(point.y - rect.midY)]))
            }
        }
        if !samples.isEmpty { view.handle("aimControls", [.list(samples)]) }
    }

    // The native editor gets first refusal during composition and for modified shortcuts.
    private func handleSearchKey(_ event: NSEvent, in view: LoomView) -> Bool {
        guard let id = view.focusedFieldId, ["stage-search-input", "grid-search-input"].contains(id),
              event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
              let editor = firstResponder as? NSTextView, !editor.hasMarkedText() else { return false }
        let query = editor.string
        let scoped = view.runtime.value(of: "searchLayer")?.text != "all"
        let opened = (view.runtime.value(of: "searchResTarget")?.asDouble ?? 0) > 0
        switch event.keyCode {
        case 48, 124:
            let end = NSRange(location: editor.string.utf16.count, length: 0)
            guard event.keyCode == 48 || editor.selectedRange() == end,
                  opened, let completion = view.runtime.value(of: "searchCompletion")?.text,
                  !completion.isEmpty else { return false }
            editor.insertText(completion, replacementRange: NSRange(location: 0, length: end.location))
        case 51 where query.isEmpty && scoped:
            view.handle("searchCommand", [.string("unpick")])
        case 53 where !query.isEmpty || scoped:
            if query.isEmpty { view.handle("searchCommand", [.string("unpick")]) }
            else { editor.insertText("", replacementRange: NSRange(location: 0, length: query.utf16.count)) }
        case 125, 126, 36, 76:
            guard opened else { return false }
            let command = event.keyCode == 125 ? "down" : event.keyCode == 126 ? "up" : "open"
            view.handle("searchCommand", [.string(command)])
        default: return false
        }
        return true
    }

    private static let toolbars: [[String]] = {
        let row = ["back", "archive", "report", "snooze", "more"]
        var bars = ["stage-bg-", "grid-bg-"].map { prefix in row.map { prefix + $0 } }
        bars.append(["map-zoom-in", "map-zoom-out", "map-location"])
        for (i, items) in [[0,1], [1], [0,1,2], [0,1,2], [0,1,2]].enumerated() {
            bars.append(items.map { "split-item-\(i)-\($0)" })
        }
        return bars
    }()
    private var toolbarStops: [String:String] = [:]

    private func toolbarFocus(_ id: String, in view: LoomView) {
        let item: Int
        if let bar = Self.toolbars.first(where: { $0.contains(id) }), let index = bar.firstIndex(of: id) {
            toolbarStops[bar[0]] = id
            item = bar.count == 5 ? [1,4,5,3,2][index] : 0
        } else {
            item = 0
        }
        if view.runtime.value(of: "groupKeyItem")?.asInt != item {
            view.handle("focusGroupItem", [.int(item)])
        }
    }

    // Like the web toolbar, each glass group contributes one stop to the tab order.
    private func moveToolbar(_ event: NSEvent, from id: String, in view: LoomView) -> Bool {
        guard let bar = Self.toolbars.first(where: { $0.contains(id) }),
              let index = bar.firstIndex(of: id) else { return false }
        let vertical = bar[0] == "map-zoom-in"
        let enabled = bar.indices.filter { view.element(id: bar[$0])?.style.disabled == false }
        guard let first = enabled.first, let last = enabled.last else { return false }
        let target: Int
        switch event.keyCode {
        case 48:
            if enabled.contains(index) { toolbarStops[bar[0]] = id }
            let forward = !event.modifierFlags.contains(.shift)
            if let edge = view.element(id: bar[forward ? last : first]) { view.focus(edge) }
            return false
        case 115: target = first
        case 119: target = last
        case (vertical ? 125 : 124): target = enabled.first(where: { $0 > index }) ?? first
        case (vertical ? 126 : 123): target = enabled.last(where: { $0 < index }) ?? last
        default: return false
        }
        if let next = view.element(id: bar[target]) {
            view.focus(next)
            toolbarFocus(bar[target], in: view)
        }
        return true
    }

    private var reelDigits = ""
    private var reelColumn = -1

    // The Date Reel segments take up to two digits (four for a year).
    // Advance as soon as another digit would exceed the segment's range.
    private func typeReel(_ event: NSEvent, column: Int, in view: LoomView) -> Bool {
        guard let text = event.charactersIgnoringModifiers?.lowercased(), text.count == 1 else { return false }
        if column == 5 {
            guard text == "a" || text == "p" else { return false }
            view.handle("reelEntry", [.int(column), .int(text == "a" ? 0 : 1)])
            return true
        }
        guard let digit = Int(text), (0...9).contains(digit) else { return false }
        if reelColumn != column { reelDigits = "" }
        reelColumn = column
        reelDigits += text
        let days = view.runtime.value(of: "reelDays")?.asInt ?? 31
        let maxValue = [12, days, 9999, 12, 59][column]
        var value = Int(reelDigits) ?? 0
        if value > maxValue { reelDigits = text; value = digit }
        if reelDigits.count < (column == 2 ? 4 : 2), value * 10 <= maxValue { return true }
        reelDigits = ""
        guard column == 4 || value > 0 else { return true }
        view.handle("reelEntry", [.int(column), .int(value)])
        if let next = view.element(id: "date-wheel-\(column + 1)") { view.focus(next) }
        return true
    }

    private struct CarouselTrack {
        let prefix: String
        let index: Int
        var vertical: Bool { index == 0 }
        func read(_ view: LoomView) -> GlassCarousel {
            guard let state = view.runtime.value(of: "carousels")?.asList?[index], !state.isNull else {
                return GlassCarousel(count: 7, page: 1, interval: 3)
            }
            return GlassCarousel(state)
        }
        func send(_ command: String, _ value: Double, in view: LoomView) {
            view.handle("carouselCommand", [.int(index), .string(command), .double(value)])
        }
        func focus(_ page: Int, in view: LoomView) {
            if let dot = view.element(id: prefix + "-dot-" + String(page)) {
                view.focus(dot, showingRing: true, preventScroll: true)
            }
        }
    }

    private static let carouselTracks = [
        CarouselTrack(prefix: "stage-carousel", index: 0),
        CarouselTrack(prefix: "grid-carousel", index: 0),
        CarouselTrack(prefix: "row-carousel", index: 1)
    ]

    private func carouselKey(_ event: NSEvent, id: String, in view: LoomView) -> Bool {
        guard event.modifierFlags.intersection([.command,.option,.control]).isEmpty,
              let track = Self.carouselTracks.first(where: { id.hasPrefix($0.prefix + "-") }) else { return false }
        let indicator = id.hasPrefix(track.prefix + "-dot-")
        let state = track.read(view)
        if indicator, event.keyCode == 48 {
            track.focus(event.modifierFlags.contains(.shift) ? 0 : state.count - 1, in: view)
            return false
        }
        guard indicator || id == track.prefix + "-viewport", !event.modifierFlags.contains(.shift) else { return false }
        let next: Int
        switch event.keyCode {
        case 115: next = 0
        case 119: next = state.count - 1
        case 123...126:
            guard indicator || (track.vertical == (event.keyCode >= 125)) else { return false }
            let change = [123,126].contains(event.keyCode) ? -1 : 1
            let target = state.page + change
            next = indicator ? (target + state.count) % state.count : min(state.count - 1, max(0,target))
        default: return false
        }
        track.send("page", Double(next), in: view)
        if indicator { track.focus(next, in: view) }
        return true
    }

    private func carouselScroll(_ event: NSEvent, in view: LoomView) -> Bool {
        guard let slug = view.runtime.value(of: "activeSlug")?.text, ["introduction","carousel"].contains(slug),
              view.runtime.value(of: "dialogOpen")?.isTruthy != true else { return false }
        let point = view.convert(event.locationInWindow, from: nil)
        guard point.y >= 64 else { return false }
        for track in Self.carouselTracks {
            guard let item = view.element(id: track.prefix + "-viewport"), view.rect(of: item).contains(point) else { continue }
            let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
            guard track.vertical == (abs(dy) >= abs(dx)) else { return false }
            let distance = -(track.vertical ? dy : dx) * (event.hasPreciseScrollingDeltas ? 1 : 32)
            let state = track.read(view)
            // Hand an outward scroll at either limit back to the document.
            guard distance != 0, (distance > 0 ? state.position < Double(state.count - 1) : state.position > 0) else { return false }
            track.send("scroll", distance, in: view)
            return true
        }
        return false
    }

    public override func sendEvent(_ event: NSEvent) {
        // Match React's window pointermove listener, including over text
        // editors and in windows where AppKit skips tracking-area delivery.
        if event.type == .mouseMoved {
            (contentView as? LoomView)?.observePointerMove(event)
        }
        if event.type == .scrollWheel, let view = contentView as? LoomView, carouselScroll(event, in: view) { return }
        if let view = contentView as? LoomView,
           (event.type == .leftMouseDown || event.type == .keyDown),
           view.runtime.value(of: "typeFocused")?.isTruthy == true {
            // Retry transfers focus into the region. The UI SDK pauses all
            // timeouts until a click outside or keyboard navigation leaves it.
            let point = view.convert(event.locationInWindow, from: nil)
            let inside = (0..<3).contains { index in
                guard let item = view.element(id: "type-card-\(index)") else { return false }
                return view.rect(of: item).contains(point)
            }
            if (event.type == .leftMouseDown && !inside) ||
               (event.type == .keyDown && [48, 53].contains(event.keyCode)) {
                view.handle("releaseTypeFocus", [])
            }
        }
        if event.type == .leftMouseDown {
            keyboardNavigation = false
            reelDigits = ""
            if let view = contentView as? LoomView { toolbarFocus("", in: view) }
        }
        if event.type == .keyDown {
            keyboardNavigation = true
            if let view = contentView as? LoomView, handleSearchKey(event, in: view) { return }
        }
        if [.leftMouseDown, .leftMouseDragged, .leftMouseUp].contains(event.type),
           let view = contentView as? LoomView {
            if event.type == .leftMouseDown { pressedDialogBackdrop = false }
            if view.runtime.value(of: "dialogOpen")?.isTruthy == true, let pane = view.element(id: "dialog-pane") {
                let point = view.convert(event.locationInWindow, from: nil)
                let trigger = view.runtime.value(of: "dialogTriggerID")?.text
                let scope = trigger == "album-trigger" ? view.element(id: "album-frame").map { view.rect(of: $0) } ?? .zero : view.bounds
                let outside = scope.contains(point) && !view.rect(of: pane).contains(point)
                if event.type == .leftMouseDown { pressedDialogBackdrop = outside }
                if pressedDialogBackdrop {
                    if event.type == .leftMouseUp {
                        pressedDialogBackdrop = false
                        if outside, trigger != "stage-alert-trigger", trigger != "draft-trigger" {
                            view.handle("key", [.string("escape")])
                        }
                    }
                    return
                }
            }
        }
        // Let AppKit keep the traffic lights and Loom keep interactive controls.
        if event.type == .leftMouseDown, styleMask.contains(.fullSizeContentView),
           let view = contentView as? LoomView, let frameView = view.superview,
           let header = view.element(id: "gallery-header") {
            let point = view.convert(event.locationInWindow, from: nil)
            if view.rect(of: header).contains(point), !view.hasControl(at: point),
               frameView.hitTest(event.locationInWindow) === view {
                performDrag(with: event)
                return
            }
        }
        if event.type == .keyDown, let view = contentView as? LoomView,
           view.runtime.value(of: "dialogOpen")?.isTruthy == true {
            if event.keyCode == 53 || (event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers == ".") {
                clearControlLight(in: view)
                view.handle("key", [.string("escape")])
                return
            }
            if event.keyCode == 48, event.modifierFlags.intersection([.command, .option, .control]).isEmpty {
                clearControlLight(in: view)
                moveDialogFocus(in: view, back: event.modifierFlags.contains(.shift))
                return
            }
        }
        if let view = contentView as? LoomView,
           event.type == .keyDown || event.type == .keyUp {
            let focusID = view.focused?.style.id ?? ""
            if event.type == .keyDown, firstResponder === view, carouselKey(event,id: focusID,in: view) { return }
            if event.type == .keyDown, firstResponder === view,
               let index = Self.sliders[focusID], let key = Self.slideKeys[event.keyCode], key != "hold",
               event.modifierFlags.intersection([.command, .option, .control]).isEmpty {
                view.handle("sliderKey", [.int(index), .string(key)])
                return
            }
            let selecting = view.runtime.value(of: "selectOpen")?.isTruthy == true
            let reminding = view.runtime.value(of: "popOpen")?.isTruthy == true
            if event.type == .keyDown, selecting || focusID == "stage-select-trigger" || focusID == "grid-select-trigger",
               event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
               let letter = event.charactersIgnoringModifiers?.lowercased(), letter.count == 1,
               letter.first?.isLetter == true {
                view.handle("deliveryType", [.string(letter), .double(event.timestamp)])
                return
            }
            if event.type == .keyDown, selecting || reminding,
               event.modifierFlags.intersection([.command, .option, .control]).isEmpty {
                if event.keyCode == 48 {
                    view.handle("key", [.string(event.modifierFlags.contains(.shift) ? "backtab" : "tab")])
                    if reminding { return }
                } else if let key = Self.menuKeys[event.keyCode] {
                    view.handle("key", [.string(key)])
                    return
                }
            }
            if event.type == .keyDown, Self.menuTriggers.contains(focusID),
               !selecting, !reminding,
               view.runtime.value(of: "menuOpen")?.isTruthy != true,
               view.runtime.value(of: "ddOpen")?.isTruthy != true,
               event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
               let key = Self.menuKeys[event.keyCode], ["return", "space", "down", "up"].contains(key),
               !focusID.hasSuffix("-popover-trigger") || key == "return" || key == "space",
               let trigger = view.focused {
                view.tap(trigger)
                view.handle("menuKeyboardOpen", [.bool(key == "up")])
                return
            }
            if event.type == .keyDown,
               view.runtime.value(of: "menuOpen")?.isTruthy == true || view.runtime.value(of: "ddOpen")?.isTruthy == true {
                let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
                if modifiers == .command, event.charactersIgnoringModifiers == "r",
                   view.runtime.value(of: "menuOpen")?.isTruthy == true, view.runtime.value(of: "menuVariant")?.text == "view" {
                    view.handle("key", [.string("refresh")])
                    return
                }
                if modifiers.isEmpty, let key = Self.menuKeys[event.keyCode] {
                    view.handle("key", [.string(key)])
                    return
                }
            }
            if event.type == .keyDown, firstResponder === view,
               event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
               let track = Self.tabTracks.first(where: { focusID.hasPrefix($0.prefix) }),
               let index = track.options.firstIndex(of: String(focusID.dropFirst(track.prefix.count))) {
                if (123...126).contains(event.keyCode) {
                    let step = [123, 126].contains(event.keyCode) ? -1 : 1
                    let next = (index + step + track.options.count) % track.options.count
                    view.handle("selectTabFromKeyboard", [.string(track.selection), .int(next)])
                    if let tab = view.element(id: track.prefix + track.options[next]) { view.focus(tab) }
                    return
                }
                if event.keyCode == 48 {
                    // Start traversal at the edge so the radio group occupies one tab stop.
                    let edge = event.modifierFlags.contains(.shift) ? 0 : track.options.count - 1
                    if let tab = view.element(id: track.prefix + track.options[edge]) { view.focus(tab) }
                }
            }
            if event.type == .keyDown, firstResponder === view,
               event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
               view.runtime.value(of: "menuOpen")?.isTruthy != true,
               view.runtime.value(of: "ddOpen")?.isTruthy != true,
               moveToolbar(event, from: focusID, in: view) { return }
            if let litControl, event.type == .keyUp, event.keyCode == litControl.key {
                clearControlLight(in: view)
                if event.keyCode == 49, focusID == litControl.id, let control = Self.glassControls[focusID] {
                    view.handle("activateGlassControl", [.string(control.kind), .int(control.index)])
                }
                return
            }
            if let litControl, focusID != litControl.id || [48, 53].contains(event.keyCode) { clearControlLight(in: view) }
            if event.type == .keyDown, [36, 49, 76].contains(event.keyCode),
               event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
               let control = Self.glassControls[focusID] {
                if !event.isARepeat, litControl == nil {
                    litControl = (focusID, event.keyCode)
                    view.handle("glassKeyLight", [.string(control.kind), .int(control.index)])
                    if event.keyCode != 49 { view.handle("activateGlassControl", [.string(control.kind), .int(control.index)]) }
                }
                return
            }
            if event.type == .keyDown, event.keyCode == 53,
               ["stage-acc-", "grid-acc-", "stage-tile-"].contains(where: focusID.hasPrefix),
               !["dialogOpen", "selectOpen", "ddOpen", "popOpen", "menuOpen", "bgMenuOpen"].contains(where: { view.runtime.value(of: $0)?.isTruthy == true }) {
                if !focusID.hasPrefix("stage-tile-"), (view.runtime.value(of: "accOpenIdx")?.asInt ?? -1) >= 0 {
                    view.handle("closePillar", [.bool(focusID.hasPrefix("grid-acc-"))])
                }
                return
            }
            if event.type == .keyDown, focusID.hasPrefix("date-wheel-"),
               let index = Int(focusID.dropFirst("date-wheel-".count)), (0..<6).contains(index),
               event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
                if typeReel(event, column: index, in: view) { return }
                reelDigits = ""
                let key = Self.slideKeys[event.keyCode] ?? "hold"
                if key == "left" || key == "right" {
                    let next = index + (key == "right" ? 1 : -1)
                    if let column = view.element(id: "date-wheel-\(next)") { view.focus(column) }
                    return
                }
                if key != "hold" { view.handle("reelKey", [.int(index), .string(key)]); return }
            }
            let send = focusID == "send-slide-track"
            let focusingSlide = send || ["stage-slide-track", "grid-slide-track"].contains(focusID)
            if event.type == .keyUp && [36, 49, 76].contains(event.keyCode),
               view.runtime.value(of: "slideKeyHolding")?.isTruthy == true || view.runtime.value(of: "sendKeyHolding")?.isTruthy == true {
                releaseSlideKeys(in: view)
                return
            }
            if focusingSlide && event.type == .keyDown &&
                event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
                if let key = Self.slideKeys[event.keyCode] {
                    if key != "hold" || !event.isARepeat { view.handle(send ? "sendKey" : "slideKey", [.string(key)]) }
                    return
                }
            }
            if !focusingSlide || event.keyCode == 48 { releaseSlideKeys(in: view) }
        }
        if event.type == .leftMouseDown, let view = contentView as? LoomView { clearControlLight(in: view); releaseSlideKeys(in: view) }
        super.sendEvent(event)
        if event.type == .keyDown, event.keyCode == 48, let view = contentView as? LoomView {
            let id = view.focused?.style.id ?? ""
            if let track = Self.carouselTracks.first(where: { id.hasPrefix($0.prefix + "-") }) {
                track.send("focus", 0, in: view)
                if id.hasPrefix(track.prefix + "-dot-") { track.focus(track.read(view).page, in: view) }
            }
            if let bar = Self.toolbars.first(where: { $0.contains(id) }),
               let stop = toolbarStops[bar[0]], let next = view.element(id: stop), !next.style.disabled {
                view.focus(next)
            }
            toolbarFocus(view.focused?.style.id ?? "", in: view)
        }
        if event.type == .keyDown, event.keyCode == 48, let view = contentView as? LoomView,
           firstResponder === view, let id = view.focused?.style.id,
           let track = Self.tabTracks.first(where: { id.hasPrefix($0.prefix) }),
           let selected = view.runtime.value(of: track.selection)?.asInt, track.options.indices.contains(selected),
           let tab = view.element(id: track.prefix + track.options[selected]), tab !== view.focused {
            view.focus(tab)
        }
    }

    private func moveDialogFocus(in view: LoomView, back: Bool) {
        let order: [String]
        switch view.runtime.value(of: "dialogTriggerID")?.text {
        case "stage-alert-trigger": order = ["stage-alert-checkbox", "stage-alert-cancel", "stage-alert-confirm"]
        case "draft-trigger": order = ["draft-cancel", "draft-discard", "draft-save"]
        case "album-trigger": order = ["album-cancel", "album-copy"]
        default: order = ["stage-dialog-name", "stage-dialog-cancel", "stage-dialog-save"]
        }
        let current = view.focusedFieldId ?? view.focused?.style.id
        let index = order.firstIndex { $0 == current } ?? (back ? 0 : -1)
        let next = order[(index + (back ? -1 : 1) + order.count) % order.count]
        if let control = view.element(id: next) { view.focus(control) }
    }

    private func releaseSlideKeys(in view: LoomView) {
        if view.runtime.value(of: "slideKeyActive")?.isTruthy == true { view.handle("releaseSlideKey", []) }
        if view.runtime.value(of: "sendKeyActive")?.isTruthy == true { view.handle("releaseSendKey", []) }
    }

    private func clearControlLight(in view: LoomView) {
        guard litControl != nil else { return }
        litControl = nil
        view.handle("glassKeyLight", [.string(""), .int(-1)])
    }

    public override func resignKey() {
        if let view = contentView as? LoomView {
            clearControlLight(in: view)
            releaseSlideKeys(in: view)
            // Roll back draft values before onPress(false) clears the active control.
            view.handle("cancelGlassInteraction", [])
            view.cancelPointerPress()
        }
        super.resignKey()
    }

    public override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        let changed = super.makeFirstResponder(responder)
        if changed, let view = contentView as? LoomView {
            let field = view.focusedFieldId
            if field != lastFocusedField {
                lastFocusedField = field
                view.handle("fieldFocus", [.string(field ?? "")])
            }
        }
        return changed
    }
}

public final class LiquidGlassRuntimeController {
    public static let allComponentSlugs: [(slug: String, title: String)] = [
        ("button", "Button"),
        ("action-button", "Action Button"),
        ("tabs", "Tabs"),
        ("badge", "Badge"),
        ("slide-to-confirm", "Slide to Confirm"),
        ("card", "Card"),
        ("slider", "Slider"),
        ("switch", "Switch"),
        ("checkbox", "Checkbox"),
        ("select", "Select"),
        ("button-group", "Button Group"),
        ("dropdown-menu", "Dropdown Menu"),
        ("popover", "Popover"),
        ("menu", "Menu"),
        ("search", "Search"),
        ("input", "Input"),
        ("dialog", "Dialog"),
        ("accordion", "Accordion"),
        ("toast", "Toast"),
        ("date-reel", "Date Reel"),
        ("carousel", "Carousel"),
        ("sweep", "Sweep"),
    ]

    public let document: Document
    public let compileWarnings: [CompileError]
    public let view: LoomView
    public private(set) var isDark: Bool
    private var backingWindow: NSWindow?
    private var glassPointer: CGPoint?

    // engine.aimOf uses the lens centre in the window. Convert the most
    // recent point to the backdrop here, after scrolling and layout, so
    // adjacent buttons and moving lenses can each choose their own angle.
    private func glassLayerInput(_ element: Element) -> SIMD4<Float> {
        guard let p = glassPointer,
              let mix = view.runtime.value(of: "controlLightMix")?.asDouble, mix > 0 else { return .zero }
        let frame = view.rect(of: element)
        guard frame.width > 0, frame.height > 0, frame.intersects(view.bounds) else { return .zero }
        let localX = (p.x - frame.minX) * element.frame.width / frame.width
        let localY = (p.y - frame.minY) * element.frame.height / frame.height
        return SIMD4(Float(localX), Float(localY), Float(mix), 1)
    }

    private func moveGlassPointer(_ point: CGPoint?) {
        if let point {
            glassPointer = point
            LiquidGlassWindow.aimControls(view, at: point)
        }
        if (view.runtime.value(of: "controlLightActive")?.isTruthy == true) != (point != nil) {
            view.handle("glassPointerActive", [.bool(point != nil)])
        }
        view.refreshLayerInputs()
    }

    public init(
        frame: NSRect = NSRect(x: 0, y: 0, width: 1440, height: 920),
        dark: Bool = false,
        initialSlug: String = "introduction",
        attachOffscreenWindow: Bool = false,
        calendarDate: Date? = nil
    ) throws {
        var warnings: [CompileError] = []
        let compiled = try LiquidGlassHostProfile.loadDocsDocument { warnings.append($0) }
        self.document = compiled
        self.compileWarnings = warnings
        self.isDark = dark

        let context = LiquidGlassHostProfile.makeContext(dark: dark)
        // Recordings can pin the local calendar without changing frame deadlines,
        // timers or the monotonic clock used to estimate gesture velocity.
        if let calendarDate {
            context.libraries.implementSource("time.now") { _, _, emit in
                emit(.double(calendarDate.timeIntervalSince1970))
                return {}
            }
        }
        let initialState: [String: Value] = [
            "isDarkTheme": .bool(dark),
            "activeSlug": .string(initialSlug),
        ]
        let loomView = LoomView(
            document: compiled,
            context: context,
            initialState: initialState,
            frame: frame,
            trust: .app
        )
        // The field editor inherits its active and inactive selection colors
        // from AppKit, independently of the ink supplied by the Loom theme.
        loomView.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        loomView.routesKeys = true
        loomView.focusRingAppearance = (color: LoomTheme.rgb(0x3291ff), gap: 2)
        loomView.nativesFollowAncestorScale = true
        // GlassField lays out the text box, including its full scrolling width.
        // A borderless NSTextField adds two more points on each side internally.
        let fields: Set<String> = ["stage-input-field", "grid-input-field", "stage-search-input", "grid-search-input"]
        loomView.singleLineFieldInset = { fields.contains($0) ? -2 : 8 }
        // Preserve the fractional right edge left by a proportional button.
        // AppKit aligns glyphs to the backing scale when painting the editor.
        // A 400 ms indicator morph and a 307.1875 pt vertical slide pitch
        // both require subpixel placement at every refresh.
        var fractional = fields
        for prefix in ["stage-carousel","grid-carousel","row-carousel"] {
            fractional.insert(prefix + "-viewport")
            for i in 0..<7 {
                for role in ["face","bar","dot"] { fractional.insert("\(prefix)-\(role)-\(i)") }
            }
        }
        loomView.fractionalLayerFrameIDs = fractional
        self.view = loomView
        loomView.onPointerMotion = { [weak self] in self?.moveGlassPointer($0) }
        loomView.layerInput = { [weak self] _, element in self?.glassLayerInput(element) ?? .zero }

        let dragThreshold = loomView.dragThreshold
        loomView.onEmit = { [weak self] event, args in
            guard let self else { return }
            if event == "switchTracking" || event == "sliderTracking" || event == "confirmTracking" {
                self.view.dragThreshold = args.first?.isTruthy == true ? 0 : dragThreshold
            }
            if event == "popupFocus" || event == "restoreTriggerFocus", let id = args.first?.text, let slug = args.last?.text {
                DispatchQueue.main.async { [weak self] in
                    guard let view = self?.view, view.runtime.value(of: "activeSlug")?.text == slug,
                          let control = view.element(id: id) else { return }
                    let restoring = event == "restoreTriggerFocus"
                    // Ignore a deferred close if another overlay has already taken focus.
                    if restoring && ["dialogOpen", "selectOpen", "popOpen"].contains(where: {
                        view.runtime.value(of: $0)?.isTruthy == true
                    }) { return }
                    view.focus(control, showingRing: (view.window as? LiquidGlassWindow)?.keyboardNavigation == true,
                               preventScroll: restoring)
                }
            }
            if event == "focusDialogAction", let id = args.first?.text {
                DispatchQueue.main.async { [weak self] in
                    guard let view = self?.view, view.runtime.value(of: "dialogOpen")?.isTruthy == true,
                          let cancel = view.element(id: id) else { return }
                    view.focus(cancel, showingRing: (view.window as? LiquidGlassWindow)?.keyboardNavigation == true)
                }
            }
            if event == "clearSearchEditor", let id = self.view.focusedFieldId,
               ["stage-search-input", "grid-search-input"].contains(id),
               let editor = self.view.window?.firstResponder as? NSTextView, !editor.hasMarkedText() {
                // Loom leaves the active NSTextField editor alone when changing a binding.
                editor.string = ""
            }
            if event == "focusGlassField", let id = args.first?.text {
                DispatchQueue.main.async { [weak self] in
                    guard let view = self?.view, view.element(id: id) != nil, view.focusedFieldId != id else { return }
                    if view.focusField(id: id), let editor = view.window?.firstResponder as? NSTextView {
                        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
                    }
                }
            }
            if event == "focusUploadToast" {
                DispatchQueue.main.async { [weak self] in
                    guard let view = self?.view, view.runtime.value(of: "typeFocused")?.isTruthy == true,
                          let card = view.element(id: "type-card-0") else { return }
                    view.focus(card, showingRing: false, preventScroll: true)
                }
            }
            if event == "focusBoardName" {
                DispatchQueue.main.async { [weak self] in
                    guard let view = self?.view, view.runtime.value(of: "dialogOpen")?.isTruthy == true,
                          view.focusField(id: "stage-dialog-name") else { return }
                    // The field editor now owns focus, including a repeated keyboard opening.
                    view.focus(nil)
                    (view.window?.firstResponder as? NSTextView)?.selectAll(nil)
                }
            }
            if event == "restorePillarFocus", let id = args.first?.text,
               let trigger = self.view.element(id: id) {
                // The element still has its old bounds until the morph ends.
                self.view.focus(trigger, showingRing: false)
            }
            if event == "pillarSized", let key = args.first?.text,
               let id = self.view.focused?.style.id,
               id == "stage-acc-" + key || id == "grid-acc-" + key {
                DispatchQueue.main.async { [weak self] in
                    guard let view = self?.view, view.focused?.style.id == id,
                          (view.window as? LiquidGlassWindow)?.keyboardNavigation == true,
                          let trigger = view.element(id: id) else { return }
                    view.focus(trigger, showingRing: true)
                }
            }
            if event == "themeChanged", let darkFlag = args.first?.isTruthy {
                self.applyTheme(darkFlag)
            }
        }

        if attachOffscreenWindow {
            let win = LiquidGlassWindow(
                contentRect: frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            win.isReleasedWhenClosed = false
            win.contentView = loomView
            self.backingWindow = win
        }

        loomView.updateNow()
    }

    deinit {
        if let backingWindow {
            backingWindow.contentView = nil
            backingWindow.close()
        }
    }

    public func openSlug(_ slug: String) {
        view.handle("openSlug", [.string(slug)])
        settle()
    }

    private func applyTheme(_ dark: Bool) {
        guard isDark != dark else { return }
        isDark = dark
        view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        view.replaceTheme(dark ? LiquidGlassHostProfile.darkTheme : LiquidGlassHostProfile.lightTheme)
    }

    public func setDarkTheme(_ dark: Bool) {
        applyTheme(dark)
        view.handle("setThemeDirect", [.bool(dark)])
        settle()
    }

    public func setStageState(_ kind: String, value: Double) {
        view.handle("setStageState", [.string(kind), .double(value)])
        settle()
    }

    public func step(dt: Double = 1.0 / 60.0) {
        view.handle("stepFrame", [.double(dt)])
    }

    public func stepFrames(_ count: Int, dt: Double = 1.0 / 60.0) {
        for _ in 0..<max(0, count) {
            view.handle("stepFrame", [.double(dt)])
        }
        settle()
    }

    public func scrollMain(toOffset y: CGFloat) {
        if let scrollElement = view.element(id: "main-scroll") {
            view.scroll(scrollElement, toOffset: y, animated: false)
        }
        settle()
    }

    public func settle() {
        RunLoop.current.run(mode: .default, before: Date.distantPast)
        view.updateNow()
        CATransaction.flush()
    }

    public func snapshotPNG(scale: CGFloat = 2.0) -> Data? {
        settle()
        return view.snapshotPNG(scale: scale, drawsNativeControls: true)
    }

    @discardableResult
    public func exportShowcaseScreenshots(to directory: URL, scale: CGFloat = 2.0) throws -> [URL] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var written: [URL] = []

        func save(_ name: String) throws {
            guard let png = snapshotPNG(scale: scale) else {
                throw NSError(domain: "LiquidGlassRuntimeController", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "Failed to render Metal PNG snapshot for \(name)"
                ])
            }
            let fileURL = directory.appendingPathComponent("\(name).png")
            try png.write(to: fileURL, options: .atomic)
            written.append(fileURL)
        }

        // 1. /docs Introduction + Full 22-Tile ComponentGrid (Light & Dark across scroll offsets)
        for dark in [false, true] {
            let modeTag = dark ? "dark" : "light"
            setDarkTheme(dark)
            openSlug("introduction")
            scrollMain(toOffset: 0)
            try save("00-docs-intro-top-\(modeTag)")

            // Each row has a different height. Anchor to its card instead of fixed offsets.
            let narrow = Self.allComponentSlugs.filter { !["button","carousel"].contains($0.slug) }
            let rowSlugs = ["button"] + stride(from: 0, to: narrow.count, by: 2).map { narrow[$0].slug } + ["carousel"]
            for (row, slug) in rowSlugs.enumerated() {
                scrollMain(toOffset: 0)
                guard let tile = view.element(id: "tile-card-" + slug) else { continue }
                scrollMain(toOffset: max(0, view.rect(of: tile).minY - 76))
                if slug == "carousel" { stepFrames(100) }
                try save(String(format: "00-docs-grid-row%02d-%@", row + 1, modeTag))
            }
        }

        // 2. All 22 Individual Component Pages (Light & Dark)
        for (idx, item) in Self.allComponentSlugs.enumerated() {
            let num = String(format: "%02d", idx + 1)
            setDarkTheme(false)
            openSlug(item.slug)
            scrollMain(toOffset: 0)
            if item.slug == "carousel" { stepFrames(100) }
            try save("\(num)-\(item.slug)-light")

            setDarkTheme(true)
            openSlug(item.slug)
            scrollMain(toOffset: 0)
            if item.slug == "carousel" { stepFrames(100) }
            try save("\(num)-\(item.slug)-dark")
        }

        // 3. Key Active Optical Physics States (Gooey Neck, Traveling Lens, Held Mirror, Sweep Crest, Toast Ripple, Frosted Dialog)
        setDarkTheme(false)
        openSlug("select")
        setStageState("selectStretch", value: 0.42)
        try save("active-10-select-gooey-neck-light")
        setStageState("selectStretch", value: 1.0)
        try save("active-10-select-open-light")

        openSlug("tabs")
        setStageState("tabsTravel", value: 1.5)
        try save("active-03-tabs-traveling-lens-light")

        openSlug("slide-to-confirm")
        setStageState("slideHold", value: 0.35)
        try save("active-05-slide-mirror-snooze-light")

        openSlug("slider")
        setStageState("sliderHold", value: 1.0)
        try save("active-07-slider-wide-lens-light")

        openSlug("popover")
        setStageState("popoverOpen", value: 1.0)
        try save("active-13-popover-unfolded-light")

        openSlug("menu")
        setStageState("menuOpen", value: 1.0)
        try save("active-14-menu-poured-light")

        openSlug("dialog")
        setStageState("dialogOpen", value: 1.0)
        try save("active-17-dialog-frosted-sheet-light")

        openSlug("toast")
        setStageState("toastRipple", value: 110.0)
        try save("active-19-toast-gather-ripple-light")

        openSlug("sweep")
        setStageState("sweepFreeze", value: 0.46)
        try save("active-22-sweep-distortion-wave-light")

        return written
    }

    public static func presentEditorBrowser() -> NSWindow {
        try? LiquidGlassHostProfile.install()
        let screenURL = LiquidGlassHostProfile.docsScreenURL()
        let source = (try? String(contentsOf: screenURL, encoding: .utf8)) ?? ""
        let prelude = LiquidGlassHostProfile.loadPreludeSource()
        let screenDir = screenURL.deletingLastPathComponent()
        let resolver = LoomModules.fileResolver(root: screenDir)
        let themes: [(name: String, theme: LoomTheme)] = [
            ("Light", LiquidGlassHostProfile.lightTheme),
            ("Dark", LiquidGlassHostProfile.darkTheme),
        ]

        var browserItems: [LoomEditorBrowserItem] = []

        func makeItem(title: String, subtitle: String, section: String, slug: String) -> LoomEditorBrowserItem {
            LoomEditorBrowserItem(title: title, subtitle: subtitle, section: section) {
                var config = LoomEditorConfiguration(
                    title: title,
                    source: source,
                    context: LiquidGlassHostProfile.makeContext(dark: false),
                    prelude: prelude,
                    initialState: ["activeSlug": .string(slug)],
                    themes: themes,
                    widths: [1340, 1440]
                )
                config.trust = .app
                config.moduleResolver = resolver
                config.sourceID = screenURL.path
                return config
            }
        }

        browserItems.append(makeItem(title: "Introduction (/docs)", subtitle: "22-Tile ComponentGrid", section: "Get started", slug: "introduction"))
        browserItems.append(makeItem(title: "Installation", subtitle: "Loom + Metal setup", section: "Get started", slug: "installation"))
        browserItems.append(makeItem(title: "Building a screen", subtitle: "Layout rules", section: "Get started", slug: "layout"))

        for comp in allComponentSlugs {
            browserItems.append(makeItem(title: comp.title, subtitle: "/docs/\(comp.slug)", section: "22 LoomGlass Components", slug: comp.slug))
        }

        return LoomEditorBrowserWindow.present(
            title: "\(LiquidGlassHostProfile.profile.name) — 22 Components",
            items: browserItems,
            selected: 0,
            autosaveName: "LiquidGlassLoomEditor"
        )
    }
}

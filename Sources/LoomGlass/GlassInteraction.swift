import AppKit
@_spi(LoomTools) import LoomCore
@_spi(LoomTools) import LoomUI

/// Installed only on screens compiled with GlassDocument. Commands use the
/// originating LoomView, so even two windows with the same ids stay isolated.
final class GlassInteraction: LoomAccessibilityAdjusting, GlassPopupHost {
    private(set) var controls: [String: GlassControl] = [:]
    private(set) var invalidID: String?
    private var mounts = LoomRecord()
    private(set) var nativeSamples = 0
    private var stop: (() -> Void)?
    private var reduced = false
    private var dark = false
    private var presenting = false
    private var active: [String: GlassControl] = [:]
    private var frameControls: [GlassControl] = []
    private var mountedSet: Set<String> = []
    private var changedSet: Set<String> = []
    private var validatedControls: [(GlassControl, LoomRecord)] = []
    private var point = CGPoint.zero
    private var lighting = false
    private var hadWave = false
    private var sweeps: [GlassControl] = []
    private var waveEditors: [GlassControl] = []
    private var previousEditor: String?

    func layerInput(_ view: LoomView, _ element: Element) -> SIMD4<Float> {
        guard lighting else { return .zero }
        let frame = view.rect(of: element)
        guard frame.width > 0, frame.height > 0, frame.intersects(view.bounds) else { return .zero }
        return SIMD4(Float((point.x - frame.minX) * element.frame.width / frame.width),
                     Float((point.y - frame.minY) * element.frame.height / frame.height), 1, 1)
    }
    private var dismissals: [String: DispatchWorkItem] = [:]
    private var popup: String?
    private var modal: String?
    private weak var returnFocus: Element?
    var blocksScrollFastPath: Bool { hadWave }

    private static let commandSpecs: [(String, [String])] = [
        ("press", ["id", "pressed", "x", "y"]), ("hover", ["id", "hovered"]),
        ("drag", ["id", "x", "y", "dx", "dy", "ended"]),
        ("change", ["id", "value"]), ("edit", ["id", "text"]), ("clear", ["id"]),
        ("popup", ["id", "open"]), ("highlight", ["id", "index"]),
        ("wheel", ["id", "distance"]), ("submit", ["id", "x", "y"]), ("page", ["id", "x", "y"])
    ]
    private static let library = LoomLibrary(
        name: "glassUI",
        summary: "Glass component interaction",
        functions: commandSpecs.map {
            LoomFunction($0.0, $0.1, kind: .action, access: .app, summary: "Route \($0.0) to the mounted control.")
        }
    )

    static func install(in libraries: LoomLibraries) {
        libraries.declare(library)
        for (command, _) in commandSpecs {
            libraries.implementAction("glassUI." + command) { args, call in
                guard let view = call.origin as? LoomView,
                      let plugin = view.plugin(GlassInteraction.self),
                      let id = args.first?.asString, let c = plugin.controls[id], c.enabled else { return }
                plugin.route(command, args, to: c, in: view)
            }
        }
    }

    func didRender(_ view: LoomView) {
        guard !presenting else { return }
        let oldMode = reduced
        let wasDark = dark
        dark = view.runtime.value(of: "__glassDark")?.isTruthy == true
        reduced = view.runtime.value(of: "__glassReduced")?.isTruthy == true
        let changes = view.runtime.takeHostDataChanges()
        if let changes, changes.isEmpty, oldMode == reduced, wasDark == dark, invalidID == nil,
           !hadWave, sweeps.isEmpty, popup == nil {
            return
        }
        changedSet.removeAll(keepingCapacity: true)
        func retire(_ id: String) {
            active.removeValue(forKey: id)
            controls.removeValue(forKey: id)?.parts.removeAll()
            dismissals.removeValue(forKey: id)?.cancel()
            if popup == id { popup = nil }
            if modal == id {
                modal = nil
                if let target = returnFocus { focus(target.style.id, in: view) }
                returnFocus = nil
            }
        }
        func applyUpdate(_ c: GlassControl, _ data: LoomRecord, replaced: Bool) {
            c.paintedSelection = nil
            c.paintedReelBase = nil
            guard replaced || c.data != data || oldMode != reduced || wasDark != dark else { return }
            let wasPresented = c.presented
            let durationChanged = c.kind == .toast && c.data["duration"] != data["duration"]
            c.update(data, reduced: reduced)
            if wasPresented != c.presented || (c.kind == .toast && c.presented && durationChanged) {
                visibilityChanged(c, in: view)
            }
            changedSet.insert(c.id)
        }
        func visit(_ element: Element) {
            guard case let .record(data) = element.style.hostData,
                  let kind = GlassControl.Kind(rawValue: data.string("glass")) else { return }
            let id = data.string("id")
            guard !id.isEmpty, mountedSet.insert(id).inserted else { invalidID = id; return }
            if let c = controls[id], c.kind == kind {
                // A conditional or a recycled row can replace the entire host
                // while preserving id and value. Seed the new layers from the
                // current pose. Never transfer an in-flight pointer capture.
                let replaced = c.element !== element
                if replaced {
                    c.mounted = nil
                    if c.held || c.dragging || c.hovered {
                        if c.kind == .carousel { c.slide("cancel", 0, reduced: reduced) }
                        c.release()
                        c.hovered = false
                        c.needsFrame = true
                    }
                }
                c.element = element
                c.parts.removeAll(keepingCapacity: true)
                applyUpdate(c, data, replaced: replaced)
            } else {
                if controls[id] != nil { retire(id) }
                let c = GlassControl(id: id, kind: kind, data: data, element: element)
                controls[id] = c
                if c.presented { visibilityChanged(c, in: view) }
                changedSet.insert(id)
            }
        }
        func bind(_ element: Element, _ owner: GlassControl?) {
            var current = owner
            switch element.style.hostData {
            case let .record(data) where data["glass"] != nil:
                visit(element)
                current = controls[data.string("id")]
            case let .record(data):
                let part = data.string("part")
                if part.hasPrefix("lg.") {
                    current?.parts[String(part.dropFirst(3)), default: []].append(element)
                }
            case let .string(role) where role.hasPrefix("lg."):
                current?.parts[String(role.dropFirst(3)), default: []].append(element)
            default: break
            }
            for child in element.children { bind(child, current) }
        }
        // Most writes affect a single control, or just business content. Keep
        // every existing part unless the hierarchy, role, id or kind changed.
        // Validate the entire delta before mutating any of the controls.
        var removed = false
        var incremental = false
        if let changes, oldMode == reduced, wasDark == dark, invalidID == nil {
            validatedControls.removeAll(keepingCapacity: true)
            incremental = true
            for element in changes {
                guard case let .record(data) = element.style.hostData,
                      let c = controls[data.string("id")],
                      c.element === element, c.kind.rawValue == data.string("glass") else {
                    incremental = false
                    break
                }
                validatedControls.append((c, data))
            }
            if incremental {
                for (c, data) in validatedControls {
                    applyUpdate(c, data, replaced: false)
                }
                validatedControls.removeAll(keepingCapacity: true)
                if let popup { controls[popup]?.paintedSelection = nil }
            } else {
                validatedControls.removeAll(keepingCapacity: true)
            }
        }
        if !incremental {
            mountedSet.removeAll(keepingCapacity: true)
            invalidID = nil
            bind(view.runtime.root, nil)
            for id in controls.keys where !mountedSet.contains(id) {
                retire(id)
                removed = true
            }
            sweeps = controls.values.filter { $0.kind == .sweep }
            if removed || mounts.count != controls.count {
                // Intern one record shape for the final set of ids. Adding
                // them individually builds all prefixes of a large grid.
                let shape = LoomShape.of(Array(controls.keys))
                mounts = LoomRecord(shape: shape, values: shape.keys.map { mounts[$0] ?? .null })
            }
        }
        GlassKeyboard.clearSlide(in: view) { self.controls[$0]?.enabled == true }
        if !sweeps.isEmpty {
            var repositioned = LoomPresentation(view)
            for c in sweeps where c.needsFrame || changedSet.contains(c.id) {
                let first = !c.hasSource
                let hadAnchor = c.hasAnchor
                let old = c.anchor
                trackWave(c, in: view)
                if first || !hadAnchor || old.width != c.anchor.width || old.height != c.anchor.height {
                    changedSet.insert(c.id)
                } else if !reduced, c.needsFrame, !changedSet.contains(c.id), old != c.anchor {
                    // A state write, layout or scroll can move the live lens in
                    // between display callbacks. Update the mask and its particles
                    // before that scene is captured. Keep time and origin fixed.
                    c.sweep(&repositioned, dark: dark)
                }
            }
            repositioned.commit()
        }
        // A native field normally draws its own text above the Metal pass.
        // Temporarily draw unedited glyphs inside just the affected wave.
        let hasActiveWave = !reduced && sweeps.contains { $0.needsFrame }
        if hadWave || hasActiveWave {
            let waves = hasActiveWave ? sweeps.filter { $0.needsFrame } : []
            let focused = view.focusedFieldId
            previousEditor = focused
            waveEditors.removeAll(keepingCapacity: true)
            for field in controls.values where field.kind == .input || field.kind == .search {
                var ancestor = field.element?.parent
                var inside = false
                while let node = ancestor, !waves.isEmpty {
                    if waves.contains(where: { $0.element === node }) { inside = true; break }
                    ancestor = node.parent
                }
                if inside { waveEditors.append(field) }
                let refract = inside && focused != field.fieldID
                if field.inWave != refract { field.inWave = refract; changedSet.insert(field.id) }
            }
        }
        hadWave = hasActiveWave
        if let popup, let panel = controls[popup], position(panel, in: view) { changedSet.insert(popup) }
        guard !changedSet.isEmpty || removed else { return }
        // Loom stops its frame clock while a window is covered or playback
        // is suspended. A service result or an AX action can still arrive.
        // Commit the new label and overlay without waiting for a display tick.
        // Unattached views may have their own manual clock (e.g. offscreen).
        let suspended = !view.playbackActive || (view.window.map {
            ($0.isVisible || $0.isMiniaturized) && !view.loomIsVisible
        } ?? false)
        var publish = removed
        for id in changedSet {
            guard let c = controls[id] else { continue }
            if suspended && (c.kind == .action || c.kind == .toast || c.kind == .dialog) {
                c.tick(0, reduced: true)
                // Resume the spinner when the host starts drawing again.
                if c.kind == .action && c.target == 1 && !reduced { c.needsFrame = true }
            } else if reduced || oldMode != reduced {
                c.tick(0, reduced: reduced)
            }
            // Slider values are genuine application writes, often at pointer
            // frequency. Its track is retained even at zero and never remounts.
            if c.kind != .slider || oldMode != reduced || wasDark != dark || c.mounted == nil {
                snapshot(c)
                publish = true
            }
            track(c)
        }
        if publish { view.runtime.set("__glassMounts", .record(mounts)) }
        schedule(view)
    }

    /// Measure both hosts after layout and scrolling. The launch point is
    /// fixed, while the protected pill follows the actual current rectangle.
    private func trackWave(_ c: GlassControl, in view: LoomView) {
        guard let canvas = c.element else { return }
        let area = view.rect(of: canvas)
        let button = controls[c.anchorID]
        let lens = button?.opticalBounds(in: view)
        let point = lens.map { CGPoint(x: $0.midX - area.minX, y: $0.midY - area.minY) }
            ?? CGPoint(x: area.width / 2, y: area.height / 2)
        let host = WaveAnchor(x: point.x, y: point.y, halfW: (lens?.width ?? 0) / 2,
                              halfH: (lens?.height ?? 0) / 2, press: button?.press.x ?? 0,
                              width: area.width, height: area.height)
        c.anchor = host
        c.hasAnchor = true
        if !c.hasSource { c.source = host; c.hasSource = true }
    }

    private func visibilityChanged(_ c: GlassControl, in view: LoomView) {
        let id = c.id
        if c.kind.isPopup {
            if c.open {
                if let other = popup.flatMap({ controls[$0] }), other !== c {
                    show(other, false, in: view, restoreFocus: false)
                }
                popup = id
            } else if popup == id {
                popup = nil
                if c.kind == .popover, let trigger = c.element {
                    GlassKeyboard.restorePopoverFocus(in: view, trigger: trigger)
                }
            }
        } else if c.kind == .toast {
            dismissals.removeValue(forKey: id)?.cancel()
            let duration = c.duration
            guard c.presented, duration > 0 else { return }
            let job = DispatchWorkItem { [weak self, weak view, weak c] in
                guard let self, let view, let c, self.controls[id] === c, c.presented else { return }
                self.change(c, false, in: view)
                view.updateNow()
            }
            dismissals[id] = job
            DispatchQueue.main.asyncAfter(deadline: .now() + min(duration, 86400), execute: job)
        } else if c.kind == .dialog {
            if c.presented {
                if let other = popup.flatMap({ controls[$0] }) { show(other, false, in: view) }
                returnFocus = view.focused
                modal = id
                focus(id + ".cancel", in: view)
            } else if modal == id {
                modal = nil
                if let target = returnFocus { focus(target.style.id, in: view) }
                returnFocus = nil
            }
        }
    }

    private func focus(_ id: String, in view: LoomView) {
        DispatchQueue.main.async { [weak view] in
            guard let view, let target = view.element(id: id) else { return }
            view.focus(target, showingRing: true, preventScroll: true)
        }
    }

    private func snapshot(_ c: GlassControl) {
        mounts[c.id] = c.frame(reduced: reduced)
        c.mounted = c.mount
    }

    private func track(_ c: GlassControl) {
        if c.needsFrame { active[c.id] = c }
        else { active.removeValue(forKey: c.id) }
    }

    private func schedule(_ view: LoomView) {
        if active.isEmpty { stop?(); stop = nil; return }
        guard stop == nil else { return }
        stop = view.loomFrames(maxFps: 0) { [weak view, weak self] dt in
            guard let view, let self else { return }
            self.advance(view, dt: dt)
        }
    }

    func advance(_ view: LoomView, dt: Double) {
        // Integrate against the last presented target. Input committed on
        // release becomes the next target at this frame's render boundary.
        if active.isEmpty && view.hasPendingUpdate { view.updateNow() }
        if active.isEmpty { stop?(); stop = nil; return }
        let interval = min(1.0 / 30, max(0.001, dt))
        var pages: [(GlassControl, Int)] = []
        var publish = false
        // An NSTextView can become first responder without a Loom mutation.
        // Transfer the glyphs at that boundary only. Do not recreate the
        // field or disturb its marked text, selection or editing delegate.
        if !waveEditors.isEmpty {
            let focused = view.focusedFieldId
            if focused != previousEditor {
                previousEditor = focused
                for field in waveEditors {
                    let refract = focused != field.fieldID
                    if field.inWave != refract {
                        field.inWave = refract
                        snapshot(field)
                        publish = true
                    }
                }
            }
        }
        frameControls.removeAll(keepingCapacity: true)
        frameControls.append(contentsOf: active.values)
        defer { frameControls.removeAll(keepingCapacity: true) }
        for c in frameControls {
            let previous = c.carousel?.page
            c.tick(interval, reduced: reduced)
            if let index = c.carousel?.page, previous != index { pages.append((c, index)) }
            if c.mount != c.mounted {
                snapshot(c)
                publish = true
            }
            if !c.needsFrame { active.removeValue(forKey: c.id) }
        }
        if publish { view.runtime.set("__glassMounts", .record(mounts)) }
        for (control, page) in pages { change(control, .int(page), in: view) }
        if view.hasPendingUpdate { view.updateNow() }
        var batch = LoomPresentation(view)
        for c in frameControls where c.kind != .sweep && controls[c.id] === c {
            c.present(&batch, reduced: reduced, dark: dark)
        }
        // Layout of the button may change the protected rectangle. Measure
        // after applying it, but before Core Animation presents either pass.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        presenting = !view.hasPendingUpdate
        batch.commit()
        if hadWave {
            var waves = LoomPresentation(view)
            for c in frameControls where c.kind == .sweep && c.needsFrame && controls[c.id] === c {
                trackWave(c, in: view)
                c.present(&waves, reduced: reduced, dark: dark)
            }
            waves.commit()
        }
        presenting = false
        CATransaction.commit()
        if active.isEmpty { stop?(); stop = nil }
    }

    private func refresh(_ c: GlassControl, in view: LoomView, pointer: Bool = false) {
        c.needsFrame = true
        if reduced { c.tick(0, reduced: true) }
        if c.mount != c.mounted || (reduced && !pointer) {
            snapshot(c)
            view.runtime.set("__glassMounts", .record(mounts))
        } else if reduced {
            // Direct manipulation still follows the finger in reduced motion.
            // No display clock runs in this mode. Submit the pose immediately.
            var batch = LoomPresentation(view)
            c.present(&batch, reduced: true, dark: dark)
            presenting = !view.hasPendingUpdate
            batch.commit()
            presenting = false
        }
        track(c)
        schedule(view)
    }

    /// Dispatch through Loom's regular binding and action path. The supplied
    /// .onChange runs with the row scope and the already committed value.
    func change(_ c: GlassControl, _ value: Value, in view: LoomView) {
        guard let element = c.element, c.enabled else { return }
        if element.style.binding != nil {
            view.runtime.writeBinding(element, value)
        } else if let action = element.style.onChange {
            view.runtime.perform(action: action, on: element, arguments: [value])
        }
    }

    @discardableResult
    private func position(_ c: GlassControl, in view: LoomView) -> Bool {
        guard let e = c.element else { return false }
        let rect = view.rect(of: e)
        let place = c.placement
        let width = c.panelWidth, height = c.panelHeight
        let below = view.bounds.maxY - rect.maxY
        let above = place == "top" || (place == "auto" && below < height + 16 &&
            below < rect.minY - view.bounds.minY)
        let low = view.bounds.minX + 8 - rect.minX
        let high = view.bounds.maxX - 8 - rect.minX - width
        let centered = c.kind.morphs && place == "auto"
        let shift = max(low, min(centered ? (rect.width - width) / 2 : 0, high))
        let y = centered ? (rect.height - height) / 2 : (above ? -height - 8 : rect.height + 8)
        let shiftY = max(view.bounds.minY + 8 - rect.minY, min(y, view.bounds.maxY - 8 - rect.minY - height))
        let changed = c.placeAbove != above || c.shift != shift || c.shiftY != shiftY
        c.placeAbove = above
        c.shift = shift
        c.shiftY = shiftY
        return changed
    }

    private func show(_ c: GlassControl, _ open: Bool, in view: LoomView, restoreFocus: Bool = true) {
        guard c.open != open else { return }
        if open, let other = popup.flatMap({ controls[$0] }), other !== c {
            show(other, false, in: view, restoreFocus: false)
        }
        c.setOpen(open)
        popup = open ? c.id : nil
        if open { position(c, in: view) }
        if c.tracksVisibility { change(c, .bool(open), in: view) }
        refresh(c, in: view)
        if !open && restoreFocus { focus(c.id, in: view) }
    }
}

extension GlassInteraction {
    /// Only consume single built-in Glass handlers. Multi-statement actions
    /// and caller overrides retain the normal Loom scope and event ordering.
    func gesture(_ sample: LoomNativeGesture, on element: Element, action: Int32, in view: LoomView) -> Bool {
        let doc = view.runtime.document
        guard doc.actions.indices.contains(Int(action)) else { return false }
        let ops = doc.actions[Int(action)].ops
        guard ops.count == 1, case let .host(index, _) = ops[0],
              doc.functions.indices.contains(Int(index)) else { return false }
        let command = doc.functions[Int(index)]
        var node: Element? = element
        while let e = node {
            defer { node = e.parent }
            guard case let .record(data) = e.style.hostData, data["glass"] != nil,
                  let c = controls[data.string("id")], c.element === e else { continue }
            guard c.enabled else { return false }
            func local(_ p: CGPoint) -> CGPoint {
                guard (c.kind == .tabs || c.kind == .group), c.count > 0,
                      let suffix = element.style.id.split(separator: ".").last, let i = Double(suffix) else { return p }
                if c.kind == .tabs {
                    return CGPoint(x: p.x + 4 + i * ((c.width - 8) / Double(c.count)), y: p.y + 4)
                }
                return CGPoint(x: p.x + i * ((c.width + 8) / Double(c.count)), y: p.y)
            }
            switch (command, sample) {
            case ("glassUI.press", .press(let down, let p)):
                press(c, down: down, at: local(p), in: view)
            case ("glassUI.drag", .drag(let origin, let delta, let ended)):
                let p = local(origin)
                drag(c, x: p.x, y: p.y, dx: delta.x, dy: delta.y, end: ended, in: view)
                if ended { c.release() }
            case ("glassUI.hover", .hover(let over)):
                c.hovered = over
            case ("glassUI.highlight", .hover(let over)) where c.kind == .group || c.kind.isPopup:
                guard let suffix = element.style.id.split(separator: ".").last, let i = Int(suffix) else { return false }
                if c.kind.isPopup && !over { return true }
                if c.kind == .group { c.hovered = over }
                c.selection = over ? i : -1
            case ("glassUI.wheel", .scroll(let delta, let precise)):
                let vertical = c.kind == .reel || c.data.flag("vertical") || abs(delta.y) > abs(delta.x)
                let step: Double = precise ? 1 : (c.kind == .reel ? 60 : 16)
                wheel(c, distance: -(vertical ? delta.y : delta.x) * step, in: view)
            default: return false
            }
            nativeSamples &+= 1
            refresh(c, in: view, pointer: true)
            return true
        }
        return false
    }

    private func press(_ c: GlassControl, down: Bool, at point: CGPoint, in view: LoomView) {
        if down {
            if c.kind == .slide && point.x > 64 { return }
            c.release()
            c.held = true
            c.start = c.target
            c.touch = CGPoint(x: point.x - c.width / 2, y: point.y - c.height / 2)
            c.hold = 0.2
            c.trail = [(CACurrentMediaTime(), 0)]
            if c.kind == .carousel { c.slide("down", 0, reduced: reduced) }
            if c.kind == .group { c.selection = c.bounded(Int(point.x * Double(c.count) / c.width)) }
            if c.kind == .slider && abs(point.x - c.target * c.width) > 27.75 {
                c.start = LiquidGlassPhysics.clamp(point.x / c.width)
                slider(c, fraction: c.start, in: view)
            }
        } else if c.dragging {
            // AppKit delivers pressEnd before gestureMouseUp in LoomView.
            // Leave the samples available until the final drag callback.
            // A cancelled gesture has no such callback.
            c.held = false
            DispatchQueue.main.async { [weak self, weak c, weak view] in
                guard let self, let c, let view, !c.held, c.dragging, self.controls[c.id] === c else { return }
                if c.kind == .carousel { c.slide("cancel", 0, reduced: self.reduced) }
                c.release()
                self.refresh(c, in: view)
            }
        } else {
            if c.kind == .carousel { c.slide("up", 0, reduced: reduced) }
            c.release()
        }
    }

    private func wheel(_ c: GlassControl, distance: Double, in view: LoomView) {
        guard distance != 0 else { return }
        if c.kind == .carousel {
            let before = c.carousel?.page
            c.slide("scroll", distance, reduced: reduced)
            if let page = c.carousel?.page, page != before { change(c, .int(page), in: view) }
        } else if c.kind == .reel {
            let now = CACurrentMediaTime()
            if now - c.lastScroll > 0.18 { c.wheelRemainder = 0 }
            c.lastScroll = now
            c.wheelRemainder += min(20, max(-20, distance / 60))
            let steps = Int(c.wheelRemainder.rounded())
            c.wheelRemainder -= Double(steps)
            if steps != 0 { step(c, by: steps, in: view) }
        }
    }

    private func route(_ command: String, _ args: [Value], to c: GlassControl, in view: LoomView) {
        func n(_ i: Int) -> Double { args[i].asFiniteDouble ?? 0 }
        switch command {
        case "hover":
            c.hovered = args[1].isTruthy
        case "press":
            press(c, down: args[1].isTruthy, at: CGPoint(x: n(2), y: n(3)), in: view)
        case "drag":
            let ended = args[5].isTruthy
            drag(c, x: n(1), y: n(2), dx: n(3), dy: n(4), end: ended, in: view)
            if ended { c.release() }
        case "change":
            if c.kind.isPopup { show(c, false, in: view) }
            change(c, args[1], in: view)
        case "edit":
            // NSTextField has already committed its own binding.
            if let element = c.element, let action = element.style.onChange {
                view.runtime.perform(action: action, on: element, arguments: [args[1]])
            }
        case "clear":
            if view.focusedFieldId == c.fieldID, let editor = view.window?.firstResponder as? NSTextView {
                guard !editor.hasMarkedText() else { return }
                editor.string = ""
            }
            change(c, "", in: view)
            _ = view.focusField(id: c.fieldID)
        case "page":
            // Use the currently visible slide even if a glide is interrupted.
            guard let carousel = c.carousel else { return }
            let location = c.vertical ? n(2) : n(1)
            let next = carousel.position + (location - c.length / 2) / max(1, c.pitch)
            let i = c.bounded(Int(next.rounded()))
            if i != c.carouselPage { change(c, .int(i), in: view) }
        case "submit":
            activate(c, at: CGPoint(x: n(1), y: n(2)), in: view)
        case "popup": show(c, args[1].isTruthy, in: view)
        case "highlight":
            if c.kind.isPopup && (args[1].asInt ?? -1) < 0 { return }
            c.selection = args[1].asInt ?? -1
            if c.kind == .group { c.hovered = c.selection >= 0 }
        case "wheel":
            wheel(c, distance: n(1), in: view)
        default: return
        }
        refresh(c, in: view)
    }

    // A card's optional hit surface sits above slotted content, but the caller
    // attaches its action to the component root. Preserve that scope on release.
    private func activate(_ c: GlassControl, at point: CGPoint, in view: LoomView) {
        guard let root = c.element else { return }
        if let action = root.style.onTap {
            view.runtime.perform(action: action, on: root, arguments: [.double(point.x), .double(point.y)])
        } else if c.kind == .card {
            let args = [Value.string(c.id)]
            if !view.runtime.handle("glassPressed", args) { view.onEmit?("glassPressed", args) }
        }
    }

    private func slider(_ c: GlassControl, fraction: Double, in view: LoomView) {
        let lo = c.sliderMin, hi = c.sliderMax
        let raw = fraction >= 1 ? hi : lo + (hi - lo) * LiquidGlassPhysics.clamp(fraction)
        let result = GlassControl.sliderResult(raw, minimum: lo, maximum: hi, step: c.sliderStep)
        if c.sliderValue != result { change(c, .double(result), in: view) }
    }

    private func drag(_ c: GlassControl, x: Double, y: Double, dx: Double, dy: Double,
                      end: Bool, in view: LoomView) {
        guard c.held || (end && c.dragging) else { return }
        let clock = CACurrentMediaTime()
        let distance = c.kind == .reel ? -dy : dx
        c.trail.removeAll { clock - $0.time > 0.08 }
        let velocity = c.trail.first.map { clock - $0.time > 0.004 ? (distance - $0.position) / (clock - $0.time) : 0 } ?? 0
        c.trail.append((clock, distance))
        c.dragging = !end
        let last = Double(max(0, c.count - 1))
        switch c.kind {
        case .slider:
            slider(c, fraction: c.start + dx / c.width, in: view)
        case .toggle:
            c.drag.x = LiquidGlassPhysics.clamp(c.start + dx / (47 * 28 / 60.0))
            if end { change(c, .bool(abs(velocity) >= 110 ? velocity > 0 : c.drag.x >= 0.5), in: view) }
        case .slide:
            c.drag.x = LiquidGlassPhysics.clamp(dx / max(1, c.width - 64))
            if end && c.target == 0 && c.drag.x >= 0.9 { change(c, true, in: view) }
        case .tabs, .group:
            guard c.count > 0 else { break }
            c.drag.x = min(last, max(0, (x + dx) * Double(c.count) / c.width - 0.5))
            if end && abs(dy) < 2 * c.height { change(c, .int(Int(c.drag.x.rounded())), in: view) }
        case .carousel:
            let delta = c.vertical ? dy : dx
            c.slide("drag", delta, reduced: reduced)
            if end {
                c.slide("release", delta, reduced: reduced)
                if let page = c.carousel?.page, Double(page) != c.target { change(c, .int(page), in: view) }
            }
        case .reel:
            c.drag.x = c.wraps ? c.start - dy / 42 : min(last, max(0, c.start - dy / 42))
            if end {
                let predicted = c.drag.x + (abs(velocity) > 21 ? velocity / 126 : 0)
                change(c, .int(c.bounded(Int(min(1e8, max(-1e8, predicted.rounded()))))), in: view)
            }
        case .toast:
            c.drag = CGPoint(x: dx, y: dy)
            if end && (abs(dx) >= c.width * 0.32 || abs(dy) >= 36) { change(c, false, in: view) }
        default:
            c.drag = CGPoint(x: dx, y: dy)
            if end, (0...c.width).contains(x + dx), (0...c.height).contains(y + dy) {
                activate(c, at: CGPoint(x: x + dx, y: y + dy), in: view)
            }
        }
    }

    private func step(_ c: GlassControl, by delta: Int, in view: LoomView) {
        if c.kind == .slider {
            let range = c.sliderMax - c.sliderMin
            guard range > 0 else { return }
            let inc = c.sliderStep > 0 ? c.sliderStep / range : 0.01
            slider(c, fraction: c.target + Double(delta) * inc, in: view)
        } else if c.count > 0 {
            let i = c.bounded(c.targetInt + delta)
            if Double(i) != c.target { change(c, .int(i), in: view) }
        }
    }

    var popupTrigger: Element? { popup.flatMap { controls[$0]?.element } }

    func dismissPopup(in view: LoomView) {
        if let c = popup.flatMap({ controls[$0] }) { show(c, false, in: view, restoreFocus: false) }
    }

    func accessibilityAdjustment(for element: Element, in view: LoomView) -> ((Bool) -> Void)? {
        guard let c = controls[element.style.id], c.element === element, c.enabled,
              !c.held, !c.dragging else { return nil }
        switch c.kind {
        case .slide:
            return { GlassKeyboard.adjustSlide(element, by: $0 ? 10 : -10, in: view) }
        case .slider, .reel:
            return { self.step(c, by: $0 ? 1 : -1, in: view) }
        default: return nil
        }
    }

    func keyDown(_ view: LoomView, event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        let key = LoomPlugins.keyName(event)
        if key == "tab" { GlassKeyboard.clearSlide(in: view) }
        defer { if !active.isEmpty { schedule(view) } }
        if let c = popup.flatMap({ controls[$0] }) {
            if key == "escape" || key == "tab" {
                return navigatePopup(view, tab: key == "tab", forward: !event.modifierFlags.contains(.shift))
            }
            if c.count > 0 {
                if key == "down" || key == "up" {
                    c.selection = (max(0,c.selection) + (key == "down" ? 1 : c.count - 1)) % c.count
                    refresh(c, in: view)
                    view.updateNow()
                    if c.count > 6 { _ = view.reveal(id: c.id + ".item." + String(c.selection), animated: false, flash: false) }
                    return true
                }
                if key == "return" || key == "space" {
                    show(c, false, in: view)
                    change(c, .int(max(0,c.selection)), in: view)
                    view.updateNow()
                    return true
                }
            }
        }
        if let id = modal {
            if key == "escape", let cancel = view.element(id: id + ".cancel"), let action = cancel.style.onTap {
                view.runtime.perform(action: action, on: cancel)
                view.updateNow()
                return true
            }
            if key == "tab", let target = view.element(id: id + (view.focused?.style.id == id + ".cancel" ? ".confirm" : ".cancel")) {
                view.focus(target, showingRing: true)
                return true
            }
        }
        var element = view.focused
        while let e = element {
            defer { element = e.parent }
            guard case let .record(metadata) = e.style.hostData,
                  let c = controls[metadata.string("id")], c.enabled else { continue }
            if c.kind == .slide {
                guard !c.held, !c.dragging else { return true }
                if key == "space" || key == "return" {
                    change(c, true, in: view)
                } else if let delta = GlassKeyboard.slideDelta(event) {
                    GlassKeyboard.adjustSlide(e, by: delta, in: view)
                } else { return false }
                view.updateNow()
                return true
            }
            if c.kind.isPopup && key == "down" { show(c, true, in: view); return true }
            if key == "left" || key == "right" || key == "up" || key == "down" {
                guard [.reel, .group, .tabs, .slider, .carousel].contains(c.kind) else { return false }
                let direction = key == "left" || key == (c.kind == .slider ? "down" : "up") ? -1 : 1
                step(c, by: direction, in: view)
                view.updateNow()
                return true
            }
        }
        return false
    }

    func mouseDown(_ view: LoomView, at point: CGPoint, event: NSEvent) -> Bool {
        GlassKeyboard.clearSlide(in: view)
        if let c = popup.flatMap({ controls[$0] }), let e = c.element {
            let inside = view.rect(of: e).contains(point) ||
                view.element(id: c.id + ".panel").map { view.rect(of: $0).contains(point) } == true
            if !inside { show(c, false, in: view, restoreFocus: false) }
        }
        return false
    }

    func mouseMoved(_ view: LoomView, at point: CGPoint?) {
        if let point { self.point = point }
        lighting = point != nil
        view.refreshLayerInputs()
    }
    func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool { false }
    func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool { false }
    func transform(for element: Element) -> CATransform3D? { nil }
    func detach(_ view: LoomView) {
        stop?()
        stop = nil
        dismissals.values.forEach { $0.cancel() }
        dismissals.removeAll()
        sweeps.removeAll()
        waveEditors.removeAll()
        frameControls.removeAll()
        validatedControls.removeAll()
        active.removeAll()
        controls.removeAll()
    }
}

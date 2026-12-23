import AppKit
@_spi(LoomTools) import LoomCore
@_spi(LoomTools) import LoomUI

/// Restricted controls draw and handle gestures in Loom. A component's
/// caller can supply a binding, an onChange action, or both. Only the mounted
/// root knows which, and which row's locals belong to the action.
final class GlassBindings: LoomAccessibilityAdjusting, GlassPopupHost {
    private(set) var invalidID: String?
    private var roots: [String: Element] = [:]
    private var dispatching = false
    private var popup: String?
    private var selection = 0
    private var publishedPopup: (id: String, x: Double, y: Double, selection: Int)?
    private var dialog: String?
    private var returnFocus: String?
    private var dismissals: [String: (duration: Double, timer: Value)] = [:]

    private static let popupShape = LoomShape.builder(["id", "selection", "x", "y"])

    private static let commands = [
        LoomFunction("change", ["id", "value"], kind: .action, access: .public, summary: "Change a control in this view."),
        LoomFunction("popup", ["id", "open"], kind: .action, access: .public, summary: "Set a popup in this view."),
        LoomFunction("activateCard", ["id", "x", "y"], kind: .action, access: .public, summary: "Tap this view's interactive card.")
    ]
    static let library = LoomLibrary(name: "glassBinding", summary: "Local control bindings", functions: commands)

    static func install(in libraries: LoomLibraries) {
        libraries.declare(library)
        for function in commands {
            libraries.implementAction(library.name + "." + function.name) { args, call in
                guard call.trust < .app, let view = call.origin as? LoomView,
                      view.trust == call.trust, args.count == function.parameters.count else { return }
                view.plugin(GlassBindings.self)?.route(function.name, args, in: view)
            }
        }
    }

    private func route(_ command: String, _ args: [Value], in view: LoomView) {
        guard !dispatching, let id = args[0].asString, let element = roots[id], !element.style.disabled,
              case let .record(data) = element.style.hostData else { return }
        switch command {
        case "popup":
            guard GlassControl.Kind(rawValue: data.string("glass"))?.isPopup == true else { return }
            show(id, open: args[1].isTruthy, in: view)
        case "activateCard":
            guard data.string("glass") == "card", data.flag("interactive") else { return }
            dispatching = true
            defer { dispatching = false }
            if let tap = element.style.onTap {
                view.runtime.perform(action: tap, on: element, arguments: [args[1], args[2]])
            } else if !view.runtime.handle("glassPressed", [args[0]]) {
                view.onEmit?("glassPressed", [args[0]])
            }
        case "change":
            guard element.style.binding != nil || element.style.onChange != nil else { return }
            if data.string("glass") == "slider" {
                guard let raw = args[1].asFiniteDouble else { return }
                let next = GlassControl.sliderResult(raw, minimum: data.number("min"),
                    maximum: data.number("max"), step: data.number("step"))
                if next != element.style.value { change(element, to: .double(next), in: view) }
                return
            }
            // While focused, AppKit owns the displayed string. Clear
            // only this control's editor and leave composition alone.
            if args[1] == "", ["input", "search"].contains(data.string("glass")),
               view.focusedFieldId == id + ".glassField",
               let editor = view.window?.firstResponder as? NSTextView {
                guard !editor.hasMarkedText() else { return }
                if !editor.string.isEmpty { editor.string = "" }
            }
            if popup == id { show(id, open: false, in: view) }
            change(element, to: args[1], in: view)
        default: break
        }
    }

    private func change(_ element: Element, to value: Value, in view: LoomView) {
        // A document may call the library directly, including from onChange.
        guard !dispatching, !element.style.disabled else { return }
        dispatching = true
        defer { dispatching = false }
        if element.style.binding != nil {
            view.runtime.writeBinding(element, value)
        } else if let action = element.style.onChange {
            view.runtime.perform(action: action, on: element, arguments: [value])
        }
    }

    func didRender(_ view: LoomView) {
        if view.runtime.takeHostDataChanges()?.isEmpty != true {
            invalidID = nil
            roots.removeAll(keepingCapacity: true)
            let previousDialog = dialog
            dialog = nil
            var presented: String?
            var toasts: [String: Double] = [:]
            func visit(_ element: Element) {
                guard case let .record(data) = element.style.hostData,
                      let kind = GlassControl.Kind(rawValue: data.string("glass")) else { return }
                let id = data.string("id")
                guard !id.isEmpty, roots[id] == nil else { invalidID = id; return }
                roots[id] = element
                guard data.flag("presented"), !element.style.disabled else { return }
                switch kind {
                case .dialog: dialog = id
                case .popover: presented = id
                case .toast:
                    let duration = data.number("duration")
                    if duration > 0 { toasts[id] = duration }
                default: break
                }
            }
            visit(view.runtime.root)
            view.runtime.root.forEachDescendant(visit)
            updateDismissals(toasts, in: view)
            if let id = popup, !isOpen(id) {
                if let trigger = roots[id], case let .record(data) = trigger.style.hostData,
                   data.string("glass") == "popover" {
                    GlassKeyboard.restorePopoverFocus(in: view, trigger: trigger)
                }
                popup = nil
            }
            if dialog != previousDialog { updateDialogFocus(in: view) }
            if dialog == nil, let presented, presented != popup { show(presented, open: true, in: view) }
        }
        GlassKeyboard.clearSlide(in: view) { self.roots[$0]?.style.disabled == false }
        positionPopup(in: view)
    }

    private func updateDialogFocus(in view: LoomView) {
        if dialog != nil, let popup { show(popup, open: false, in: view) }
        // A nested page may be updated while another screen has the keyboard.
        // Only move focus if this view owns it, or is being mounted offscreen.
        let ownsFocus = view.window == nil || view.window?.firstResponder === view || view.focusedFieldId != nil
        if let id = dialog, let root = roots[id] {
            guard ownsFocus, let cancel = view.element(id: id + ".cancel", within: root) else { return }
            if returnFocus == nil { returnFocus = view.focusedFieldId ?? view.focused?.style.id }
            view.focus(cancel, showingRing: true, preventScroll: true)
        } else {
            defer { returnFocus = nil }
            guard ownsFocus else { return }
            view.focus(returnFocus.flatMap { view.element(id: $0) }, showingRing: true, preventScroll: true)
        }
    }

    // Schedule in the document so Loom enforces the same clock, quotas and
    // teardown as for any other action. A re-render must not restart a toast.
    private func updateDismissals(_ toasts: [String: Double], in view: LoomView) {
        for (id, job) in dismissals where toasts[id] != job.duration {
            view.runtime.handle("__glassDismiss", [.string(id), 0, job.timer])
            dismissals.removeValue(forKey: id)
        }
        for (id, duration) in toasts where dismissals[id] == nil {
            view.runtime.handle("__glassDismiss", [.string(id), .double(duration), .null])
            dismissals[id] = (duration, view.runtime.value(of: "__glassTimer") ?? .null)
        }
    }

    private func isOpen(_ id: String) -> Bool {
        guard let element = roots[id], !element.style.disabled,
              case let .record(data) = element.style.hostData,
              GlassControl.Kind(rawValue: data.string("glass"))?.isPopup == true else { return false }
        // Menus without a binding keep their local open state.
        let presented = data["presented"] ?? .null
        return presented.isNull || presented.isTruthy
    }

    private func show(_ id: String, open: Bool, in view: LoomView) {
        guard !open || dialog == nil else { return }
        if open, let other = popup, other != id { show(other, open: false, in: view) }
        guard (popup == id) != open, let element = roots[id],
              case let .record(data) = element.style.hostData else { return }
        popup = open ? id : nil
        selection = max(0, data["target"]?.asInt ?? 0)
        if let presented = data["presented"], !presented.isNull, presented.isTruthy != open {
            change(element, to: .bool(open), in: view)
        }
        positionPopup(in: view)
    }

    private func positionPopup(in view: LoomView) {
        guard let id = popup, let element = roots[id], case let .record(data) = element.style.hostData else {
            if publishedPopup != nil || view.runtime.value(of: "__glassPopup")?.isNull == false {
                view.runtime.set("__glassPopup", .null)
                if view.runtime.value(of: "__glassPopup")?.isNull != false {
                    publishedPopup = nil
                }
            }
            return
        }
        let rect = view.rect(of: element)
        let width = data.number("panelWidth"), height = data.number("panelHeight")
        let placement = data.string("placement")
        let below = view.bounds.maxY - rect.maxY
        let above = placement == "top" || (placement == "auto" && below < height + 16 && below < rect.minY - view.bounds.minY)
        let x = max(view.bounds.minX + 8, min(rect.minX, view.bounds.maxX - width - 8))
        let y = max(view.bounds.minY + 8, min(above ? rect.minY - height - 8 : rect.maxY + 8, view.bounds.maxY - height - 8))
        let count = min(100, max(0, data["count"]?.asInt ?? 0))
        selection = max(0, min(count - 1, selection))
        let dx = x - rect.minX
        let dy = y - rect.minY
        if let published = publishedPopup,
           published.id == id, published.x == dx, published.y == dy, published.selection == selection,
           view.runtime.value(of: "__glassPopup")?.isNull == false {
            return
        }
        let payload = Self.popupShape.make([
            .string(id), .int(selection), .double(dx), .double(dy)
        ])
        view.runtime.set("__glassPopup", payload)
        if view.runtime.value(of: "__glassPopup") == payload {
            publishedPopup = (id, dx, dy, selection)
        } else {
            publishedPopup = nil
        }
    }

    func mouseDown(_ view: LoomView, at point: CGPoint, event: NSEvent) -> Bool {
        GlassKeyboard.clearSlide(in: view)
        if let id = popup, let trigger = roots[id], !view.rect(of: trigger).contains(point),
           view.element(id: id + ".panel", within: trigger).map({ view.rect(of: $0).contains(point) }) != true {
            show(id, open: false, in: view)
        }
        return false
    }

    var popupTrigger: Element? { popup.flatMap { roots[$0] } }

    func dismissPopup(in view: LoomView) {
        if let id = popup { show(id, open: false, in: view) }
    }

    func accessibilityAdjustment(for element: Element, in view: LoomView) -> ((Bool) -> Void)? {
        guard roots[element.style.id] === element, !view.pointerGestureActive,
              case let .record(data) = element.style.hostData else { return nil }
        if data.string("glass") == "slide" {
            return { GlassKeyboard.adjustSlide(element, by: $0 ? 10 : -10, in: view) }
        }
        if data.string("glass") == "reel", let action = element.style.onAccessibilityAction {
            return { view.runtime.perform(action: action, on: element, arguments: [.int($0 ? 1 : 0)]) }
        }
        return nil
    }

    func keyDown(_ view: LoomView, event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        let key = LoomPlugins.keyName(event)
        if key == "tab" { GlassKeyboard.clearSlide(in: view) }
        if let id = popup, let root = roots[id], case let .record(data) = root.style.hostData {
            let count = min(100, max(0, data["count"]?.asInt ?? 0))
            if key == "escape" || key == "tab" {
                return navigatePopup(view, tab: key == "tab", forward: !event.modifierFlags.contains(.shift))
            }
            if count > 0, key == "up" || key == "down" {
                selection = (selection + (key == "up" ? count - 1 : 1)) % count
                positionPopup(in: view)
                view.updateNow()
                _ = view.reveal(id: id + ".item." + String(selection), animated: false, flash: false)
                return true
            }
            if count > 0, key == "return" || key == "space" {
                let value = selection
                show(id, open: false, in: view)
                change(root, to: .int(value), in: view)
                view.updateNow()
                return true
            }
        }
        if let id = dialog, let root = roots[id] {
            if key == "escape", let cancel = view.element(id: id + ".cancel", within: root),
               let tap = cancel.style.onTap {
                view.runtime.perform(action: tap, on: cancel)
                view.updateNow()
                return true
            }
            if key == "tab" {
                let next = view.focused?.style.id == id + ".cancel" ? ".confirm" : ".cancel"
                if let button = view.element(id: id + next, within: root) {
                    view.focus(button, showingRing: true, preventScroll: true)
                    return true
                }
            }
            return false
        }
        // Share the control's declared accessibility actions with the keyboard.
        // Loom keeps the row scope and handles the actual value calculation.
        var target = view.focused
        while let element = target {
            defer { target = element.parent }
            guard case let .record(data) = element.style.hostData, roots[data.string("id")] === element,
                  let kind = GlassControl.Kind(rawValue: data.string("glass")) else { continue }
            guard !element.style.disabled else { return false }
            if kind == .slide, let delta = GlassKeyboard.slideDelta(event) {
                guard !view.pointerGestureActive else { return true }
                GlassKeyboard.adjustSlide(element, by: delta, in: view)
            } else if kind.isPopup && key == "down" {
                show(data.string("id"), open: true, in: view)
            } else if let action = element.style.onAccessibilityAction {
                let index: Int
                if kind == .slide && (key == "space" || key == "return") {
                    guard !view.pointerGestureActive else { return true }
                    index = 0
                } else if [.slider, .tabs, .group, .reel, .carousel].contains(kind),
                          ["up","down","left","right"].contains(key) {
                    index = key == "left" || key == (kind == .slider ? "down" : "up") ? 0 : 1
                } else { return false }
                view.runtime.perform(action: action, on: element, arguments: [.int(index)])
            } else { return false }
            view.updateNow()
            return true
        }
        return false
    }

    func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool { false }
    func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool { false }
    func transform(for element: Element) -> CATransform3D? { nil }
    var blocksScrollFastPath: Bool { false }
    func detach(_ view: LoomView) {
        publishedPopup = nil
        dismissals.removeAll()
        roots.removeAll()
    }
}

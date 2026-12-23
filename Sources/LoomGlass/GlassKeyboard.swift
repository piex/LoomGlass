import AppKit
@_spi(LoomTools) import LoomCore
@_spi(LoomTools) import LoomUI

enum GlassKeyboard {
    private static let slideShape = LoomShape.builder(["id", "progress"])

    /// The adjustable value is a preview. Even the End key requires a
    /// separate activation before the caller's confirmation binding changes.
    static func slideDelta(_ event: NSEvent) -> Int? {
        switch LoomView.keyName(event) {
        case "right", "up": return 10
        case "left", "down": return -10
        case "pageUp": return 25
        case "pageDown": return -25
        case "home", "escape": return -100
        case "end": return 100
        default: return nil
        }
    }

    static func adjustSlide(_ element: Element, by delta: Int, in view: LoomView) {
        var current = 0
        if case let .record(data) = view.runtime.value(of: "__glassSlide"), data.string("id") == element.style.id {
            current = Int((100 * LiquidGlassPhysics.clamp(data.number("progress"))).rounded())
        }
        let next = min(100, max(0, current + delta))
        let value = slideShape.make([.string(element.style.id), .double(Double(next) / 100)])
        view.runtime.set("__glassSlide", next == 0 ? .null : value)
    }

    static func clearSlide(in view: LoomView, unlessEnabled enabled: (String) -> Bool = { _ in false }) {
        if case let .record(data) = view.runtime.value(of: "__glassSlide"), !enabled(data.string("id")) {
            view.runtime.set("__glassSlide", .null)
        }
    }

    static func restorePopoverFocus(in view: LoomView, trigger: Element) {
        // A button in the slot can close a bound popover on its own. Leave
        // focus alone if the client has already moved it to another control.
        guard !trigger.style.disabled, let focused = view.focused, focused !== trigger,
              view.window == nil || view.window?.firstResponder === view || view.focusedFieldId != nil else { return }
        var node: Element? = focused
        while let current = node, current !== trigger {
            if current === view.runtime.root { return }
            node = current.parent
        }
        view.focus(trigger, showingRing: true, preventScroll: true)
    }
}

protocol GlassPopupHost: LoomFieldNavigating {
    var popupTrigger: Element? { get }
    func dismissPopup(in view: LoomView)
}

extension GlassPopupHost {
    func fieldNavigation(_ view: LoomView, from field: Element, command: Selector) -> Bool {
        navigatePopup(view, from: field, tab: command != #selector(NSResponder.cancelOperation(_:)),
                      forward: command != #selector(NSResponder.insertBacktab(_:)))
    }

    /// Popovers are non-modal. On either edge resume the document's Tab
    /// order at the trigger. Escape leaves focus on the trigger itself.
    func navigatePopup(_ view: LoomView, from field: Element? = nil, tab: Bool, forward: Bool) -> Bool {
        guard let trigger = popupTrigger, case let .record(data) = trigger.style.hostData else { return false }
        if let field {
            var ancestor = field.parent
            while let node = ancestor, node !== trigger { ancestor = node.parent }
            guard ancestor === trigger else { return false }
        }
        if tab, data.string("glass") == "popover",
           let panel = view.element(id: trigger.style.id + ".panel", within: trigger),
           view.moveFocus(within: panel, from: field, forward: forward) { return true }
        dismissPopup(in: view)
        view.updateNow()
        view.focus(trigger, showingRing: true, preventScroll: true)
        if tab { view.moveFocus(forward: forward) }
        return true
    }
}

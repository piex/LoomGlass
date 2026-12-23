import AppKit
import LoomCore

/// AppKit sends Tab and Escape to the field editor instead of LoomView.
/// A plugin managing a focus scope can handle those commands in that scope.
@_spi(LoomTools) public protocol LoomFieldNavigating: LoomViewPlugin {
    func fieldNavigation(_ view: LoomView, from field: Element, command: Selector) -> Bool
}

extension LoomView {
    func focusables(within container: Element? = nil) -> [Element] {
        var out: [Element] = []
        func visit(_ e: Element) {
            if e.style.hidden { return }
            if container != nil && (e.style.disabled || e.style.hitThrough || e.style.opacity <= 0) { return }
            if isInteractive(e) || e.kind == .textField || e.kind.isFieldInput {
                out.append(e)
                if e.kind == .button || e.style.onTap != nil { return }
            }
            if e.kind == .fits {
                if let chosen = e.chosenAlternative { visit(chosen) }
            } else {
                e.children.forEach(visit)
            }
        }
        if let container { container.children.forEach(visit) }
        else { visit(runtime.root) }
        return out
    }

    /// A keyboard-opened panel may sit below a tappable ancestor. Walk its
    /// content in the usual Tab order and let the caller handle either edge.
    @_spi(LoomTools) public func moveFocus(within container: Element, from field: Element? = nil,
                                           forward: Bool) -> Bool {
        let items = focusables(within: container)
        let current = items.firstIndex { $0 === (field ?? focused) } ?? (forward ? -1 : items.count)
        let next = current + (forward ? 1 : -1)
        guard items.indices.contains(next) else { return false }
        focus(items[next])
        return true
    }

    public func absoluteFrame(_ e: Element) -> CGRect {
        var r = e.frame
        var p = e.layoutParent
        while let x = p {
            r = r.offsetBy(dx: x.frame.minX, dy: x.frame.minY)
            if x.kind.isScroll { r = r.offsetBy(dx: -x.scrollOffset.x, dy: -x.scrollOffset.y) }
            p = x.layoutParent
        }
        return r
    }

    public func moveFocus(forward: Bool) {
        let items = focusables()
        guard !items.isEmpty else { return }
        var index = items.firstIndex { $0 === focused } ?? (forward ? -1 : items.count)
        index = (index + (forward ? 1 : -1) + items.count) % items.count
        focus(items[index])
    }

    public func focus(_ e: Element?) {
        focus(e, showingRing: true)
    }

    /// A pointer-driven dialog may restore keyboard focus without painting
    /// a keyboard navigation ring over the control that opened it.
    /// Restoring a trigger can run after a subsequent scroll. Return keyboard
    /// focus without revealing the old position when preventScroll is set.
    public func focus(_ e: Element?, showingRing: Bool, preventScroll: Bool = false) {
        focused = e
        wantsFocusRing = false
        guard let e = e else {
            focusRing.isHidden = true
            return
        }
        if e.kind == .textField || e.kind.isFieldInput, let input = materializedInput(e), let responder = input.responder {
            window?.makeFirstResponder(responder)
            focusRing.isHidden = true
            return
        } else if e.kind == .textField, let field = textField(for: e) {
            window?.makeFirstResponder(field)
        } else {
            window?.makeFirstResponder(self)
        }
        if !preventScroll { revealControl(e) }
        wantsFocusRing = showingRing
        updateFocusRing(e, showingRing: showingRing)
    }

    private func revealControl(_ e: Element) {
        var p = e.layoutParent
        while let x = p, x.kind != .scroll {
            if x.kind == .hscroll {
                let f = absoluteFrame(e)
                let s = absoluteFrame(x)
                if f.minX < s.minX { self.scroll(x, byX: f.minX - s.minX - 8) } else if f.maxX > s.maxX { self.scroll(x, byX: f.maxX - s.maxX + 8) }
            }
            p = x.layoutParent
        }
        if let scroll = p {
            let f = absoluteFrame(e)
            let s = absoluteFrame(scroll)
            if f.minY < s.minY { self.scroll(scroll, by: f.minY - s.minY - 8) } else if f.maxY > s.maxY { self.scroll(scroll, by: f.maxY - s.maxY + 8) }
        }
    }

    // The ring is a sibling of the scrolling content. Keep its geometry and
    // visibility in sync without moving the first responder or revealing a row.
    func refreshFocusRing() {
        guard wantsFocusRing, focusRingAppearance != nil, let item = focused else { return }
        updateFocusRing(item, showingRing: true)
    }

    private func ringVisible(_ item: Element, frame: CGRect) -> Bool {
        var ancestor: Element? = item
        var visible = frame.intersection(bounds)
        while let node = ancestor {
            if node.style.hidden || node.style.opacity <= 0 || visible.isEmpty { return false }
            if node === runtime.root { return true }
            if node.kind.isScroll || node.style.clip { visible = visible.intersection(rect(of: node)) }
            ancestor = node.parent
        }
        return false
    }

    private func updateFocusRing(_ e: Element, showingRing: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // A popup row can be offset from its layout frame. Place the ring
        // on its rendered bounds and commit pointer focus without a flash.
        let control = rect(of: e)
        let outset = (focusRingAppearance?.gap ?? 1) + focusRing.borderWidth
        let f = control.insetBy(dx: -outset, dy: -outset)
        focusRing.frame = f
        focusRing.cornerRadius = min(max(4, e.style.cornerRadius + outset), min(f.width, f.height) / 2)
        focusRing.borderColor = focusRingAppearance?.color ?? theme.color(nil, default: "accent").copy(alpha: 0.6)
        focusRing.isHidden = !showingRing || (focusRingAppearance != nil && !ringVisible(e, frame: control))
        if focusRing.superlayer == nil { content.addSublayer(focusRing) }
        focusRing.zPosition = 1000
        CATransaction.commit()
    }

    public func routeGameKey(_ event: NSEvent, down: Bool) {
        if down, event.keyCode == 53 { releasePointerLock() }
        if plugins.contains(where: { down ? $0.keyDown(self, event: event) : $0.keyUp(self, event: event) }) { return }
        let name = LoomPlugins.keyName(event)
        if down {
            if focusTakesKey(name) { keyDown(with: event) }
            else { _ = handle("key", [.string(name), LoomView.keyModifiers(event.modifierFlags)]) }
        } else {
            _ = handle("keyUp", [.string(name)])
        }
    }

    public override func keyUp(with event: NSEvent) {
        if !plugins.isEmpty, plugins.contains(where: { $0.keyUp(self, event: event) }) { return }
        super.keyUp(with: event)
    }

    public override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { releasePointerLock() }
        if !plugins.isEmpty, plugins.contains(where: { $0.keyDown(self, event: event) }) { return }
        if routesKeys, let name = LoomView.keyName(event) ?? (routesShortcutKeys ? LoomView.shortcutKeyName(event) : nil), !focusTakesKey(name),
           handleTaking("key", [.string(name), LoomView.keyModifiers(event.modifierFlags)], directInput: routesShortcutKeys && !event.isARepeat) { return }
        if focused == nil, layerScrollMotion.keyDown(event) { return }
        switch event.keyCode {
        case 48:
            moveFocus(forward: !event.modifierFlags.contains(.shift))
        case 49, 36, 76:
            if let e = focused { activate(e, directInput: !event.isARepeat) } else { super.keyDown(with: event) }
        case 123, 124:
            if let e = focused, e.kind == .slider {
                let step = sliderStep(e)
                setSlider(e, max(e.style.minValue, min(e.style.maxValue, e.style.value + (event.keyCode == 124 ? step : -step))))
            } else { super.keyDown(with: event) }
        case 53:
            focus(nil)
        default:
            super.keyDown(with: event)
        }
    }
}

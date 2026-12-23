import AppKit
import LoomCore
import LoomUI

/// AppKit paints marked text before NSTextField publishes a value. Report only
/// the composing field's ID, leaving the binding and its callbacks untouched.
final class GlassFieldEditing: NSObject {
    private weak var view: LoomView?
    private let emit: (Value) -> Void
    private weak var field: NSTextField?
    private var fieldID = ""
    private var composingID: String?

    init(in view: LoomView, emit: @escaping (Value) -> Void) {
        self.view = view
        self.emit = emit
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(begin),
            name: NSControl.textDidBeginEditingNotification, object: nil)
        // A source can resume while the window's shared editor is still active.
        let editor = view.window?.firstResponder as? NSTextView
        observe(editor?.delegate as? NSTextField)
    }

    func cancel() { NotificationCenter.default.removeObserver(self) }

    @objc private func begin(_ note: Notification) {
        guard let view, let field = note.object as? NSTextField, field.delegate === view else { return }
        observe(field)
    }

    @objc private func end(_ note: Notification) { observe(nil) }

    private func observe(_ next: NSTextField?) {
        let center = NotificationCenter.default
        if !fieldID.isEmpty {
            center.removeObserver(self, name: NSTextStorage.didProcessEditingNotification, object: nil)
            center.removeObserver(self, name: NSControl.textDidEndEditingNotification, object: nil)
        }
        guard let view, let next, next.delegate === view, let id = view.focusedFieldId,
              let editor = next.currentEditor() as? NSTextView, let storage = editor.textStorage else {
            field = nil
            fieldID = ""
            setComposing(false)
            return
        }
        field = next
        fieldID = id
        center.addObserver(self, selector: #selector(edited), name: NSTextStorage.didProcessEditingNotification, object: storage)
        center.addObserver(self, selector: #selector(end), name: NSControl.textDidEndEditingNotification, object: next)
        setComposing(editor.hasMarkedText() && editor.markedRange().length > 0)
    }

    @objc private func edited(_ note: Notification) {
        guard let storage = note.object as? NSTextStorage, storage.editedMask.contains(.editedCharacters),
              let editor = field?.currentEditor() as? NSTextView, editor.textStorage === storage else { return }
        // On the first key the marked range still has zero length. On cancel
        // hasMarkedText() is still true, but both ranges are empty even when
        // a committed search prefix remains.
        setComposing(editor.hasMarkedText() && storage.length > 0 &&
                     (storage.editedRange.length > 0 || editor.markedRange().length > 0))
    }

    private func setComposing(_ active: Bool) {
        let id = active ? fieldID : ""
        guard id != composingID else { return }
        composingID = id
        emit(.string(id))
    }
}

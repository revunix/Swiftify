//
//  ToolbarSearchField.swift
//  Swiftify
//
//  The window's one search field: an NSSearchField in a toolbar item, beside the arrows
//

import AppKit
import SwiftUI

/// The window's search field, in the toolbar next to the history buttons.
///
/// **A field of the app's own, not `.searchable`.** SwiftUI puts that field where the system
/// decides: the toolbar's principal position, centred in the whole toolbar — which spans the Now
/// Playing drawer as well, so the field sat over it — and it keeps the arrow keys for itself, which
/// the panel under it needs. This one stands in the leading cluster, left of the split view's
/// separator and so never over the drawer, and its delegate answers Up, Down and Return before the
/// field editor does.
///
/// The field is registered in `toolbarSearchField` so the rest of the app — ⌘F, a click elsewhere,
/// the panel's placement — finds the one being edited without walking the window's views.
struct ToolbarSearchField: NSViewRepresentable {
    @Binding var text: String
    let prompt: String
    /// Whether the field is being typed into, which is what shows the panel and ends it again.
    let isEditing: (Bool) -> Void
    /// Return with nothing marked: search for what the field holds.
    let onSubmit: (String) -> Void
    /// An arrow key: +1 down the panel's rows, -1 up. Returned to say whether it was taken.
    let onMove: (Int) -> Bool

    /// What one keystroke must not widen: the item's own width.
    private static let width: CGFloat = 260

    func makeNSView(context: Context) -> NSSearchField {
        let field = OmniSearchField()
        context.coordinator.field = field
        field.delegate = context.coordinator
        field.onFocus = { editing in
            context.coordinator.parent.isEditing(editing)
        }
        field.placeholderString = prompt
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: Self.width).isActive = true
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.maximumNumberOfLines = 1
        toolbarSearchField = field
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.parent = self
        toolbarSearchField = field
        if field.placeholderString != prompt {
            field.placeholderString = prompt
        }
        if field.stringValue != text {
            (field as? OmniSearchField)?.setTextWithoutEndingEdit(text)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: ToolbarSearchField
        /// The field this delegate answers for, which a notification's object would have to name.
        weak var field: NSSearchField?

        init(_ parent: ToolbarSearchField) {
            self.parent = parent
        }

        func controlTextDidBeginEditing(_: Notification) {
            parent.isEditing(true)
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            // Replacing the words on focus must not resign the field: that hid the history
            // the click had just asked for.
            if (notification.object as? OmniSearchField)?.replacingText == true { return }
            parent.isEditing(false)
        }

        func controlTextDidChange(_: Notification) {
            guard let field else { return }
            parent.text = field.stringValue
        }

        /// The keys the panel answers, taken before the field editor walks its own text: its
        /// delegate is this, so `doCommandBy` is the first place they arrive.
        func control(_ field: NSSearchField, textView _: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.moveUp(_:)):
                return parent.onMove(-1)
            case #selector(NSResponder.moveDown(_:)):
                parent.onMove(1)
                return true
            case #selector(NSResponder.insertNewline(_:)):
                parent.onSubmit(field.stringValue)
                return true
            default:
                return false
            }
        }
    }
}

/// The search field the window last built. One window, one field: the app shows one main window,
/// and the panel and ⌘F have to reach that one.
@MainActor
private(set) weak var toolbarSearchField: NSSearchField?

@MainActor
func setToolbarSearchField(_ field: NSSearchField?) {
    toolbarSearchField = field
}

/// The toolbar field. A click focuses it, which is what shows the history under an empty
/// field — `controlTextDidBeginEditing` waits for a keystroke, so a click showed nothing.
final class OmniSearchField: NSSearchField {
    var onFocus: ((Bool) -> Void)?
    var replacingText = false

    override func becomeFirstResponder() -> Bool {
        let focused = super.becomeFirstResponder()
        if focused { onFocus?(true) }
        return focused
    }

    /// A click in the field shows the history. The toolbar often keeps the first click, so this
    /// also runs when the field was not editing yet — a single click, not only a double-click.
    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        onFocus?(true)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    func setTextWithoutEndingEdit(_ text: String) {
        replacingText = true
        stringValue = text
        (currentEditor() as? NSText)?.string = text
        replacingText = false
    }
}

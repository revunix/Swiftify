//
//  LoggedInSearchToolbarItem.swift
//  Swiftify
//
//  The window's search field as a toolbar item, beside the history buttons
//

import SwiftUI

/// The toolbar item that holds `ToolbarSearchField`.
///
/// **In the leading cluster, right of the arrows.** `.navigation` is the group the back and
/// forward buttons are in, and an item placed there follows them; `.cancellationAction` sits at
/// the leading edge of the item group, `.confirmationAction` at the trailing one. Nothing here is
/// centred in the toolbar, so nothing here lands over the Now Playing drawer on its own.
struct LoggedInSearchToolbarItem: ToolbarContent {
    @Binding var text: String
    let prompt: String
    let isEditing: (Bool) -> Void
    let onSubmit: (String) -> Void
    let onMove: (Int) -> Bool

    var body: some ToolbarContent {
        ToolbarItem(id: "search.field", placement: .navigation) {
            ToolbarSearchField(
                text: $text,
                prompt: prompt,
                isEditing: isEditing,
                onSubmit: onSubmit,
                onMove: onMove,
            )
        }
    }
}

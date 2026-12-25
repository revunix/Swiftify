//
//  GlobalHotkeys.swift
//  Swiftify
//
//  Shortcuts that work while another app is in front, registered with Carbon's
//  `RegisterEventHotKey`.
//

import Carbon
import Foundation
import SwiftUI

/// The modifiers a global hotkey uses, in Carbon's bitmask.
nonisolated struct HotkeyModifiers: OptionSet, Hashable, Sendable {
    let rawValue: UInt32

    static let control = HotkeyModifiers(rawValue: UInt32(controlKey))
    static let option = HotkeyModifiers(rawValue: UInt32(optionKey))
    static let shift = HotkeyModifiers(rawValue: UInt32(shiftKey))
    static let command = HotkeyModifiers(rawValue: UInt32(cmdKey))
}

/// One system-wide shortcut and what it does.
nonisolated struct GlobalHotkey: Equatable, Hashable, Sendable {
    enum Action: UInt32, CaseIterable, Hashable, Sendable {
        case playPause = 1
        case next = 2
        case previous = 3
    }

    let action: Action
    let keyCode: UInt32
    let modifiers: HotkeyModifiers

    var title: LocalizedStringKey {
        switch action {
        case .playPause: "menu.play_pause"
        case .next: "menu.next_track"
        case .previous: "menu.previous_track"
        }
    }

    private var modifierGlyphs: String {
        var glyphs = ""
        if modifiers.contains(.control) { glyphs += "⌃" }
        if modifiers.contains(.option) { glyphs += "⌥" }
        if modifiers.contains(.shift) { glyphs += "⇧" }
        if modifiers.contains(.command) { glyphs += "⌘" }
        return glyphs
    }

    private var keyGlyphs: String {
        switch keyCode {
        case UInt32(kVK_Space): String(localized: "preferences.shortcut.space")
        case UInt32(kVK_RightArrow): "→"
        case UInt32(kVK_LeftArrow): "←"
        default: ""
        }
    }

    /// The shortcut as a keycap shows it, "⌃⌥⇧Space".
    var glyphs: String {
        modifierGlyphs + keyGlyphs
    }

    /// ⌃⌥⇧ with the Space bar, and the arrows, as Rustify's shortcuts use on Windows. Uncommon
    /// enough not to collide with the system's or another app's.
    static let playPause = GlobalHotkey(
        action: .playPause,
        keyCode: UInt32(kVK_Space),
        modifiers: [.control, .option, .shift],
    )

    static let next = GlobalHotkey(
        action: .next,
        keyCode: UInt32(kVK_RightArrow),
        modifiers: [.control, .option, .shift],
    )

    static let previous = GlobalHotkey(
        action: .previous,
        keyCode: UInt32(kVK_LeftArrow),
        modifiers: [.control, .option, .shift],
    )

    static let all: [GlobalHotkey] = [.playPause, .next, .previous]
}

/// Owns the Carbon registrations and turns their events into `Action`s. Main-actor only, since
/// the action runs `PlaybackViewModel.shared`.
@MainActor
final class GlobalHotkeys {
    /// 'SWFT' as a Carbon signature.
    private static let signature: OSType = 0x5357_4654

    var onAction: ((GlobalHotkey.Action) -> Void)?

    private var handlerRef: EventHandlerRef?
    private var registered: [EventHotKeyRef] = []

    /// Registers the three defaults. A combination another app already took is logged and the
    /// others continue; the app never traps on a refused shortcut. Skipped while hosting tests.
    func register() {
        guard !SwiftifyApp.hostsUnitTests else { return }
        guard handlerRef == nil, registered.isEmpty else { return }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed),
        )
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData in
                swiftifyHotKeyEvent(event, userData)
            },
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &handlerRef,
        )
        guard status == noErr else {
            handlerRef = nil
            debugLog("GlobalHotkeys", "Could not install the hotkey event handler (\(status))")
            return
        }

        for hotkey in GlobalHotkey.all {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: Self.signature, id: hotkey.action.rawValue)
            let result = RegisterEventHotKey(
                hotkey.keyCode,
                hotkey.modifiers.rawValue,
                id,
                GetApplicationEventTarget(),
                0,
                &ref,
            )
            if result == noErr, let ref {
                registered.append(ref)
            } else {
                debugLog("GlobalHotkeys", "Could not register the \(hotkey.action) hotkey (\(result))")
            }
        }
    }

    /// Releases every shortcut and the event handler.
    func unregister() {
        for ref in registered {
            UnregisterEventHotKey(ref)
        }
        registered.removeAll()
        if let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
    }

    fileprivate func perform(id: UInt32) {
        guard let action = GlobalHotkey.Action(rawValue: id) else { return }
        onAction?(action)
    }
}

/// Carbon's event callback. The registration passes `GlobalHotkeys` through `userData`, and the
/// event arrives on the main run loop; the hop to the main actor keeps Swift 6's isolation honest.
private func swiftifyHotKeyEvent(
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?,
) -> OSStatus {
    guard let event, let userData else { return OSStatus(eventNotHandledErr) }
    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotKeyID,
    )
    guard status == noErr else { return OSStatus(eventNotHandledErr) }
    let owner = Unmanaged<GlobalHotkeys>.fromOpaque(userData).takeUnretainedValue()
    let id = hotKeyID.id
    Task { @MainActor in
        owner.perform(id: id)
    }
    return noErr
}

import AppKit
import Foundation

private final class TestWindow: NSWindow {
    var simulatedKey = true
    var simulatedFirstResponder: NSResponder?
    override var isKeyWindow: Bool { simulatedKey }
    override var firstResponder: NSResponder? { simulatedFirstResponder ?? super.firstResponder }
}

@main
struct SpacebarPlaybackTests {
    @MainActor static func keyEvent(
        window: NSWindow,
        characters: String,
        modifiers: NSEvent.ModifierFlags = [],
        isARepeat: Bool = false,
        keyCode: UInt16 = 49
    ) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: isARepeat,
            keyCode: keyCode
        )!
    }

    @MainActor static func main() {
        _ = NSApplication.shared

        let editableText = NSTextView()
        editableText.isEditable = true
        let readOnlyText = NSTextView()
        readOnlyText.isEditable = false
        let textField = NSTextField()
        let slider = NSSlider()
        let plainView = NSView()

        precondition(SpacebarPlayback.isTextInput(editableText))
        precondition(!SpacebarPlayback.isTextInput(readOnlyText))
        precondition(SpacebarPlayback.isTextInput(textField))
        precondition(!SpacebarPlayback.isTextInput(slider))
        precondition(!SpacebarPlayback.isTextInput(plainView))
        precondition(!SpacebarPlayback.isTextInput(nil))

        let host = TestWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let other = TestWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 200),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )

        // Decision matrix for SpacebarPlayback.shouldIntercept
        precondition(SpacebarPlayback.shouldIntercept(
            charactersIgnoringModifiers: " ", modifierFlags: [],
            eventWindow: host, hostWindow: host, isKeyWindow: true,
            hasAttachedSheet: false, hasModalWindow: false, firstResponder: host
        ))
        precondition(SpacebarPlayback.shouldIntercept(
            charactersIgnoringModifiers: " ", modifierFlags: [.capsLock],
            eventWindow: host, hostWindow: host, isKeyWindow: true,
            hasAttachedSheet: false, hasModalWindow: false, firstResponder: slider
        ))
        precondition(SpacebarPlayback.shouldIntercept(
            charactersIgnoringModifiers: " ", modifierFlags: [],
            eventWindow: host, hostWindow: host, isKeyWindow: true,
            hasAttachedSheet: false, hasModalWindow: false, firstResponder: readOnlyText
        ))
        for modifier in [NSEvent.ModifierFlags.command, .control, .option, .shift] {
            precondition(!SpacebarPlayback.shouldIntercept(
                charactersIgnoringModifiers: " ", modifierFlags: modifier,
                eventWindow: host, hostWindow: host, isKeyWindow: true,
                hasAttachedSheet: false, hasModalWindow: false, firstResponder: host
            ))
        }
        for key in ["a", "\r", "", nil] as [String?] {
            precondition(!SpacebarPlayback.shouldIntercept(
                charactersIgnoringModifiers: key, modifierFlags: [],
                eventWindow: host, hostWindow: host, isKeyWindow: true,
                hasAttachedSheet: false, hasModalWindow: false, firstResponder: host
            ))
        }
        precondition(!SpacebarPlayback.shouldIntercept(
            charactersIgnoringModifiers: " ", modifierFlags: [],
            eventWindow: other, hostWindow: host, isKeyWindow: true,
            hasAttachedSheet: false, hasModalWindow: false, firstResponder: host
        ))
        precondition(!SpacebarPlayback.shouldIntercept(
            charactersIgnoringModifiers: " ", modifierFlags: [],
            eventWindow: host, hostWindow: host, isKeyWindow: false,
            hasAttachedSheet: false, hasModalWindow: false, firstResponder: host
        ))
        precondition(!SpacebarPlayback.shouldIntercept(
            charactersIgnoringModifiers: " ", modifierFlags: [],
            eventWindow: host, hostWindow: host, isKeyWindow: true,
            hasAttachedSheet: true, hasModalWindow: false, firstResponder: host
        ))
        precondition(!SpacebarPlayback.shouldIntercept(
            charactersIgnoringModifiers: " ", modifierFlags: [],
            eventWindow: host, hostWindow: host, isKeyWindow: true,
            hasAttachedSheet: false, hasModalWindow: true, firstResponder: host
        ))
        precondition(!SpacebarPlayback.shouldIntercept(
            charactersIgnoringModifiers: " ", modifierFlags: [],
            eventWindow: host, hostWindow: host, isKeyWindow: true,
            hasAttachedSheet: false, hasModalWindow: false, firstResponder: editableText
        ))
        precondition(!SpacebarPlayback.shouldIntercept(
            charactersIgnoringModifiers: " ", modifierFlags: [],
            eventWindow: host, hostWindow: host, isKeyWindow: true,
            hasAttachedSheet: false, hasModalWindow: false, firstResponder: textField
        ))

        // Coordinator event handling (consumption + repeat suppression + pass-through)
        var toggles = 0
        let coordinator = SpacebarMonitor.Coordinator { toggles += 1 }
        coordinator.window = host
        host.simulatedKey = true
        host.simulatedFirstResponder = slider

        let spaceDown = keyEvent(window: host, characters: " ")
        precondition(coordinator.handle(spaceDown) == nil && toggles == 1)

        let spaceRepeat = keyEvent(window: host, characters: " ", isARepeat: true)
        precondition(coordinator.handle(spaceRepeat) == nil && toggles == 1)

        let cmdSpace = keyEvent(window: host, characters: " ", modifiers: [.command])
        precondition(coordinator.handle(cmdSpace) === cmdSpace && toggles == 1)

        let letter = keyEvent(window: host, characters: "a", keyCode: 0)
        precondition(coordinator.handle(letter) === letter && toggles == 1)

        host.simulatedFirstResponder = editableText
        let typingSpace = keyEvent(window: host, characters: " ")
        precondition(coordinator.handle(typingSpace) === typingSpace && toggles == 1)

        // Playback toggle action matrix
        precondition(Session.toggleAction(
            ready: false, starting: false, queueBusy: false,
            nowID: "t1", paused: false, canStartQueue: false, hasFallbackTracks: true
        ) == nil)
        precondition(Session.toggleAction(
            ready: true, starting: true, queueBusy: false,
            nowID: "t1", paused: false, canStartQueue: false, hasFallbackTracks: true
        ) == nil)
        precondition(Session.toggleAction(
            ready: true, starting: false, queueBusy: true,
            nowID: "t1", paused: false, canStartQueue: false, hasFallbackTracks: false
        ) == .pause)
        precondition(Session.toggleAction(
            ready: true, starting: false, queueBusy: true,
            nowID: "t1", paused: true, canStartQueue: false, hasFallbackTracks: false
        ) == .resume)
        precondition(Session.toggleAction(
            ready: true, starting: false, queueBusy: false,
            nowID: "", paused: true, canStartQueue: true, hasFallbackTracks: true
        ) == .playQueue)
        precondition(Session.toggleAction(
            ready: true, starting: false, queueBusy: false,
            nowID: "", paused: true, canStartQueue: false, hasFallbackTracks: true
        ) == .playFallback)
        precondition(Session.toggleAction(
            ready: true, starting: false, queueBusy: true,
            nowID: "", paused: true, canStartQueue: true, hasFallbackTracks: true
        ) == nil)
        precondition(Session.toggleAction(
            ready: true, starting: false, queueBusy: true,
            nowID: "", paused: true, canStartQueue: false, hasFallbackTracks: true
        ) == nil)
        precondition(Session.toggleAction(
            ready: true, starting: false, queueBusy: false,
            nowID: "", paused: true, canStartQueue: false, hasFallbackTracks: false
        ) == nil)

        print("Spacebar playback shortcut checks passed")
    }
}

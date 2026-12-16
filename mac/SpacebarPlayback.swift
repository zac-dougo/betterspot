import AppKit
import SwiftUI

enum SpacebarPlayback {
    static func isTextInput(_ responder: NSResponder?) -> Bool {
        if let textView = responder as? NSTextView {
            return textView.isEditable
        }
        return responder is NSText || responder is NSTextField
    }

    static func shouldIntercept(
        charactersIgnoringModifiers: String?,
        modifierFlags: NSEvent.ModifierFlags,
        eventWindow: NSWindow?,
        hostWindow: NSWindow?,
        isKeyWindow: Bool,
        hasAttachedSheet: Bool,
        hasModalWindow: Bool,
        firstResponder: NSResponder?
    ) -> Bool {
        guard charactersIgnoringModifiers == " " else { return false }
        guard modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return false }
        guard let hostWindow, eventWindow === hostWindow, isKeyWindow else { return false }
        guard !hasAttachedSheet, !hasModalWindow else { return false }
        return !isTextInput(firstResponder)
    }

    static func shouldIntercept(event: NSEvent, hostWindow: NSWindow?) -> Bool {
        shouldIntercept(
            charactersIgnoringModifiers: event.charactersIgnoringModifiers,
            modifierFlags: event.modifierFlags,
            eventWindow: event.window,
            hostWindow: hostWindow,
            isKeyWindow: hostWindow?.isKeyWindow ?? false,
            hasAttachedSheet: hostWindow?.attachedSheet != nil,
            hasModalWindow: NSApp?.modalWindow != nil,
            firstResponder: hostWindow?.firstResponder
        )
    }

    @MainActor
    static func endTextEditing() {
        guard let window = NSApp?.keyWindow,
              window.attachedSheet == nil,
              isTextInput(window.firstResponder) else { return }
        window.makeFirstResponder(nil)
    }
}

struct SpacebarMonitor: NSViewRepresentable {
    let onSpace: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onSpace: onSpace) }

    func makeNSView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.onWindowChange = { [weak coordinator = context.coordinator] window in
            coordinator?.window = window
        }
        context.coordinator.start()
        return view
    }

    func updateNSView(_ view: ObserverView, context: Context) {
        context.coordinator.onSpace = onSpace
        context.coordinator.window = view.window
    }

    static func dismantleNSView(_ view: ObserverView, coordinator: Coordinator) {
        view.onWindowChange = nil
        coordinator.stop()
    }

    final class ObserverView: NSView {
        var onWindowChange: ((NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindowChange?(window)
        }
    }

    final class Coordinator {
        var onSpace: () -> Void
        weak var window: NSWindow?
        private var monitor: Any?

        init(onSpace: @escaping () -> Void) {
            self.onSpace = onSpace
        }

        func start() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self else { return event }
                return self.handle(event)
            }
        }

        func stop() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        deinit {
            stop()
        }

        func handle(_ event: NSEvent) -> NSEvent? {
            guard SpacebarPlayback.shouldIntercept(event: event, hostWindow: window) else {
                return event
            }
            if !event.isARepeat {
                onSpace()
            }
            return nil
        }
    }
}

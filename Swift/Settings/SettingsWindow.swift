import AppKit

/// Adds ⌘B for the sidebar and Esc to close. A shortcut being recorded and open menus
/// take Esc before it gets here; sheets are windows of their own.
final class SettingsWindow: NSWindow {
    var onToggleSidebar: (() -> Void)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "b", attachedSheet == nil {
            onToggleSidebar?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    /// While text is being edited the first Esc only ends editing.
    override func sendEvent(_ event: NSEvent) {
        guard event.type == .keyDown, event.keyCode == 53, attachedSheet == nil,
              event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
              (firstResponder as? NSTextView)?.hasMarkedText() != true
        else { return super.sendEvent(event) }
        guard let editor = firstResponder as? NSText else { return performClose(nil) }
        super.sendEvent(event)
        if firstResponder === editor { makeFirstResponder(nil) }
    }

    /// Ends the responder chain for the Esc passed to a text view above, which would otherwise beep.
    override func cancelOperation(_ sender: Any?) {}
}
